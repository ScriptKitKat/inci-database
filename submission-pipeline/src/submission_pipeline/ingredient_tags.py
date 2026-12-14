from __future__ import annotations

import json
import logging
from dataclasses import dataclass, field
from functools import cache
from importlib.resources import files
from typing import Any

from anthropic import APIError as AnthropicError
from httpx import HTTPError
from pydantic import BaseModel, ConfigDict, Field, ValidationError

from . import db
from .config import settings
from .llm import batch as llm_batch
from .llm.json_output import extract_json
from .llm.prompts import render

log = logging.getLogger(__name__)

FRAGRANCE_ALLERGEN = "fragrance_allergen"
PORE_CLOGGING = "pore_clogging"
COMEDOGENICITY_STUDY_MARKER = "comedogen"
COSING_SOURCE = {"name": "CosIng", "url": "https://ec.europa.eu/growth/tools-databases/cosing/"}


@dataclass(frozen=True)
class AnnexIII:
    citation: dict[str, str]
    allergens: list[dict[str, Any]]

    @property
    def names(self) -> list[str]:
        return [name for entry in self.allergens for name in entry["names"]]

    def entry(self, name: str) -> dict[str, Any]:
        return next(entry for entry in self.allergens if name in entry["names"])

    def import_source(self, entry: dict[str, Any]) -> dict[str, str]:
        return {
            "name": self.citation["name"],
            "url": self.citation["url"],
            "reference": f"Annex III: {entry['label']}",
        }

    def context_source(self) -> dict[str, str]:
        return {"name": self.citation["short_name"], "url": self.citation["url"]}


@cache
def annex_iii() -> AnnexIII:
    data = json.loads(
        files("submission_pipeline").joinpath("data/eu_fragrance_allergens.json").read_text()
    )
    return AnnexIII(citation=data["citation"], allergens=data["allergens"])


@dataclass(frozen=True)
class NameLists:
    citation: dict[str, str]
    lists: dict[str, list[str]]

    @property
    def names(self) -> list[str]:
        return list(dict.fromkeys(name for names in self.lists.values() for name in names))

    def tags_for(self, name: str) -> list[str]:
        return [tag for tag, names in self.lists.items() if name in names]

    def import_source(self, tag: str, name: str) -> dict[str, str]:
        return {
            "name": self.citation["name"],
            "url": self.citation["url"],
            "reference": f"Curated {tag} list: {name}",
        }


@cache
def name_lists() -> NameLists:
    data = json.loads(
        files("submission_pipeline").joinpath("data/tag_name_lists.json").read_text()
    )
    return NameLists(citation=data["citation"], lists=data["lists"])


def match_names() -> list[str]:
    return list(dict.fromkeys(annex_iii().names + name_lists().names))


@dataclass(frozen=True)
class Proposal:
    ingredient_id: str
    inci_name: str
    tag: str
    source: dict[str, str]

    def row(self) -> dict[str, Any]:
        return {"ingredient_id": self.ingredient_id, "tag": self.tag, "source": self.source}


@dataclass
class TagRun:
    proposals: list[Proposal] = field(default_factory=list)
    counters: dict[str, int] = field(default_factory=dict)


class TagResult(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)

    tags: list[str] = Field(max_length=50)
    sources: dict[str, str]
    confidence: float = Field(ge=0, le=1)


class TagValidationError(ValueError):
    def __init__(self, detail: str) -> None:
        super().__init__(f"invalid_tag_result: {detail}")


def catalog_lines(catalog: list[dict[str, Any]]) -> str:
    return "\n".join(f"- {row['slug']}: {row['description']}" for row in catalog)


def render_tag_prompt(catalog: list[dict[str, Any]], context: dict[str, Any]) -> str:
    return render(
        "tag_ingredient",
        tags=catalog_lines(catalog),
        context=json.dumps(context, ensure_ascii=False),
    )


def parse_tag_result(text: str | None, allowed_tags: list[str]) -> dict[str, str]:
    try:
        result = TagResult.model_validate(extract_json(text))
    except json.JSONDecodeError as error:
        raise TagValidationError(str(error)) from error
    except ValidationError as error:
        detail = "; ".join(
            f"{'.'.join(map(str, item['loc']))}: {item['msg']} ({item['type']})"
            for item in error.errors(include_url=False, include_input=False)
        )
        raise TagValidationError(detail) from error
    if len(result.tags) != len(set(result.tags)):
        raise TagValidationError("duplicate tags")
    unknown = sorted(set(result.tags) - set(allowed_tags))
    if unknown:
        raise TagValidationError(f"tags not in catalog: {', '.join(unknown)}")
    unlisted = sorted(set(result.sources) - set(result.tags))
    if unlisted:
        raise TagValidationError(f"sources for unlisted tags: {', '.join(unlisted)}")
    unsourced = [tag for tag in result.tags if not result.sources.get(tag, "").strip()]
    if unsourced:
        raise TagValidationError(f"tags without a source: {', '.join(unsourced)}")
    return {
        tag: result.sources[tag].strip()
        for tag in result.tags
        if tag != PORE_CLOGGING
        or COMEDOGENICITY_STUDY_MARKER in result.sources[tag].lower()
    }


def candidates(limit: int) -> list[dict[str, Any]]:
    return db.fetch_tag_candidates(limit, match_names())


def name_matches(name: str) -> list[tuple[str, dict[str, str]]]:
    annex = annex_iii()
    lists = name_lists()
    allergen = (
        [(FRAGRANCE_ALLERGEN, annex.import_source(annex.entry(name)))]
        if name in annex.names
        else []
    )
    return allergen + [(tag, lists.import_source(tag, name)) for tag in lists.tags_for(name)]


def import_proposals(rows: list[dict[str, Any]]) -> list[Proposal]:
    proposals: dict[tuple[str, str], Proposal] = {}
    for row in rows:
        for name in row["matched_names"]:
            for tag, source in name_matches(name):
                proposals.setdefault(
                    (row["ingredient_id"], tag),
                    Proposal(row["ingredient_id"], row["inci_name"], tag, source),
                )
    return list(proposals.values())


def tag_context(row: dict[str, Any]) -> dict[str, Any]:
    annex = annex_iii()
    entry = next(
        (annex.entry(name) for name in row["matched_names"] if name in annex.names), None
    )
    sources = [annex.context_source()] if entry else []
    if row["cosing_information"]:
        sources.append(COSING_SOURCE)
    return {
        "inci_name": row["inci_name"],
        "aliases": row["aliases"],
        "functions": row["functions"],
        "cosing_information": row["cosing_information"],
        "annex_iii_entry": entry,
        "sources": sources,
    }


def resolve_source(text: str, context: dict[str, Any]) -> dict[str, str]:
    return next(
        (
            dict(source)
            for source in context["sources"]
            if source["name"].casefold() == text.casefold()
        ),
        {"name": text},
    )


def build_params(prompt: str) -> dict[str, Any]:
    s = settings()
    return {
        "model": s.tag_model,
        "max_tokens": s.tag_max_tokens,
        "temperature": 0.0,
        "messages": [{"role": "user", "content": prompt}],
    }


def write(origin: str, run: TagRun, *, dry_run: bool) -> TagRun:
    run.counters["proposed"] = len(run.proposals)
    run.counters["written"] = (
        0
        if dry_run or not run.proposals
        else db.propose_ingredient_tags(origin, [proposal.row() for proposal in run.proposals])
    )
    return run


def run_import(limit: int, *, dry_run: bool) -> TagRun:
    rows = candidates(limit)
    run = TagRun(proposals=import_proposals(rows), counters={"candidates": len(rows)})
    return write("import", run, dry_run=dry_run)


def run_llm(limit: int, *, dry_run: bool) -> TagRun:
    catalog = db.fetch_active_tag_catalog()
    allowed = [row["slug"] for row in catalog]
    rows = candidates(limit)
    run = TagRun(counters={"candidates": len(rows), "rejected": 0, "failed": 0})
    for row in rows:
        context = tag_context(row)
        try:
            text = llm_batch.sync_message(build_params(render_tag_prompt(catalog, context)))
        except (AnthropicError, HTTPError) as error:
            log.warning("tagging %s failed: %s", row["inci_name"], error)
            run.counters["failed"] += 1
            continue
        try:
            tags = parse_tag_result(text, allowed)
        except TagValidationError as error:
            log.warning("tagging %s rejected: %s", row["inci_name"], error)
            run.counters["rejected"] += 1
            continue
        run.proposals.extend(
            Proposal(row["ingredient_id"], row["inci_name"], tag, resolve_source(source, context))
            for tag, source in tags.items()
        )
    return write("llm", run, dry_run=dry_run)
