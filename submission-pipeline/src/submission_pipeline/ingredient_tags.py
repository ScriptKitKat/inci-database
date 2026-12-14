from __future__ import annotations

import csv
import json
import logging
from dataclasses import dataclass, field
from functools import cache
from importlib.resources import files
from pathlib import Path
from typing import Any

from anthropic import APIError as AnthropicError
from httpx import HTTPError
from postgrest.exceptions import APIError as DatabaseError
from pydantic import BaseModel, ConfigDict, Field, ValidationError

from . import db
from .config import settings
from .llm import batch as llm_batch
from .llm.json_output import extract_json, extract_json_array
from .llm.prompts import render

log = logging.getLogger(__name__)

FRAGRANCE_ALLERGEN = "fragrance_allergen"
PORE_CLOGGING = "pore_clogging"
COMEDOGENICITY_STUDY_MARKER = "comedogen"
REVIEW_ORIGINS = ("llm",)
DEFAULT_BATCH_SIZE = 20
MAX_BATCH_TOKENS = 8192
REVIEW_RATIONALE_MAX_LEN = 200
PORE_CLOGGING_RATIONALE = "pore_clogging requires a cited comedogenicity study"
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


class ReviewResult(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)

    approve: bool
    rationale: str = Field(min_length=1, max_length=REVIEW_RATIONALE_MAX_LEN)


@dataclass(frozen=True)
class ReviewEntry:
    tag_id: str
    ingredient: str
    tag: str
    origin: str
    source: dict[str, Any] | None
    decision: str
    rationale: str

    def report_row(self) -> dict[str, Any]:
        return {
            "ingredient": self.ingredient,
            "tag": self.tag,
            "origin": self.origin,
            "source": self.source,
            "decision": self.decision,
            "rationale": self.rationale,
        }


@dataclass
class ReviewRun:
    entries: list[ReviewEntry] = field(default_factory=list)
    counters: dict[str, int] = field(default_factory=dict)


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


def render_tag_batch_prompt(
    catalog: list[dict[str, Any]], items: list[tuple[str, dict[str, Any]]]
) -> str:
    payload = [
        {"ingredient_id": ingredient_id, **context}
        for ingredient_id, context in items
    ]
    batch_context = (
        "Batch mode: tag each ingredient below independently and return one strict JSON array "
        'of objects with keys {"ingredient_id":"","tags":[],"sources":{},"confidence":0.0}, '
        "one object per input ingredient_id.\n"
        + json.dumps(payload, ensure_ascii=False)
    )
    return render("tag_ingredient", tags=catalog_lines(catalog), context=batch_context)


def render_review_prompt(context: dict[str, Any]) -> str:
    return render("review_tag", context=json.dumps(context, ensure_ascii=False))


def render_review_batch_prompt(items: list[tuple[str, dict[str, Any]]]) -> str:
    payload = [{"tag_id": tag_id, **context} for tag_id, context in items]
    batch_context = (
        "Batch mode: review each draft tag below independently and return one strict JSON array "
        'of objects with keys {"tag_id":"","approve":false,"rationale":""}, '
        "one object per input tag_id.\n"
        + json.dumps(payload, ensure_ascii=False)
    )
    return render("review_tag", context=batch_context)


def _format_validation_error(error: ValidationError) -> str:
    return "; ".join(
        f"{'.'.join(map(str, item['loc']))}: {item['msg']} ({item['type']})"
        for item in error.errors(include_url=False, include_input=False)
    )


def _validate_review_payload(payload: Any) -> ReviewResult:
    try:
        result = ReviewResult.model_validate(payload)
    except ValidationError as error:
        raise TagValidationError(_format_validation_error(error)) from error
    rationale = result.rationale.strip()
    if not rationale:
        raise TagValidationError("rationale: must not be blank")
    return ReviewResult(approve=result.approve, rationale=rationale)


def parse_review_result(text: str | None) -> ReviewResult:
    try:
        payload = extract_json(text)
    except json.JSONDecodeError as error:
        raise TagValidationError(str(error)) from error
    return _validate_review_payload(payload)


def _parse_batch_items(
    text: str | None,
    id_key: str,
    expected_ids: list[str],
    validate: Any,
) -> tuple[dict[str, Any], dict[str, str]]:
    try:
        raw_items = extract_json_array(text)
    except json.JSONDecodeError as error:
        detail = f"invalid_tag_result: {error}"
        return {}, {item_id: detail for item_id in expected_ids}
    expected = set(expected_ids)
    by_id: dict[str, list[dict[str, Any]]] = {}
    for raw in raw_items:
        if not isinstance(raw, dict):
            continue
        item_id = raw.get(id_key)
        if isinstance(item_id, str) and item_id in expected:
            by_id.setdefault(item_id, []).append(raw)
    valid: dict[str, Any] = {}
    errors: dict[str, str] = {}
    for item_id in expected_ids:
        matches = by_id.get(item_id)
        if not matches:
            errors[item_id] = f"invalid_tag_result: missing {id_key} {item_id}"
            continue
        if len(matches) > 1:
            errors[item_id] = f"invalid_tag_result: duplicate {id_key} {item_id}"
            continue
        payload = {key: value for key, value in matches[0].items() if key != id_key}
        try:
            valid[item_id] = validate(payload)
        except TagValidationError as error:
            errors[item_id] = str(error)
    return valid, errors


def parse_review_batch_result(
    text: str | None, expected_ids: list[str]
) -> tuple[dict[str, ReviewResult], dict[str, str]]:
    return _parse_batch_items(text, "tag_id", expected_ids, _validate_review_payload)


def has_comedogenicity_study(source: dict[str, Any] | None) -> bool:
    if not isinstance(source, dict):
        return False
    text = " ".join(str(source.get(key) or "") for key in ("name", "reference"))
    return COMEDOGENICITY_STUDY_MARKER in text.lower()


def review_context(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "ingredient": {
            "inci_name": row["inci_name"],
            "aliases": row["aliases"],
            "functions": row["functions"],
            "cosing_information": row["cosing_information"],
        },
        "tag": {
            "slug": row["tag"],
            "description": row["tag_description"],
        },
        "source": row["source"],
    }


def _validate_tag_payload(payload: Any, allowed_tags: list[str]) -> dict[str, str]:
    try:
        result = TagResult.model_validate(payload)
    except ValidationError as error:
        raise TagValidationError(_format_validation_error(error)) from error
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


def parse_tag_result(text: str | None, allowed_tags: list[str]) -> dict[str, str]:
    try:
        payload = extract_json(text)
    except json.JSONDecodeError as error:
        raise TagValidationError(str(error)) from error
    return _validate_tag_payload(payload, allowed_tags)


def parse_tag_batch_result(
    text: str | None, allowed_tags: list[str], expected_ids: list[str]
) -> tuple[dict[str, dict[str, str]], dict[str, str]]:
    return _parse_batch_items(
        text, "ingredient_id", expected_ids, lambda payload: _validate_tag_payload(payload, allowed_tags)
    )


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


def build_params(prompt: str, batch_size: int = 1) -> dict[str, Any]:
    s = settings()
    return {
        "model": s.tag_model,
        "max_tokens": min(s.tag_max_tokens * max(batch_size, 1), MAX_BATCH_TOKENS),
        "temperature": 0.0,
        "messages": [{"role": "user", "content": prompt}],
    }


def _batches(rows: list[dict[str, Any]], batch_size: int) -> list[list[dict[str, Any]]]:
    if batch_size < 1:
        raise ValueError("batch_size must be at least 1")
    return [rows[index : index + batch_size] for index in range(0, len(rows), batch_size)]


def write(origin: str, run: TagRun, *, dry_run: bool) -> TagRun:
    run.counters["proposed"] = len(run.proposals)
    run.counters["written"] = (
        0
        if dry_run or not run.proposals
        else db.propose_ingredient_tags(origin, [proposal.row() for proposal in run.proposals])
    )
    return run


def run_import(limit: int, *, dry_run: bool, publish: bool = False) -> TagRun:
    rows = candidates(limit)
    run = TagRun(proposals=import_proposals(rows), counters={"candidates": len(rows)})
    write("import", run, dry_run=dry_run)
    if publish:
        run.counters["published"] = (
            0
            if dry_run or not run.proposals
            else db.publish_import_ingredient_tags(
                [
                    {"ingredient_id": proposal.ingredient_id, "tag": proposal.tag}
                    for proposal in run.proposals
                ]
            )
        )
    return run


def run_llm(limit: int, *, dry_run: bool, batch_size: int = DEFAULT_BATCH_SIZE) -> TagRun:
    catalog = db.fetch_active_tag_catalog()
    allowed = [row["slug"] for row in catalog]
    rows = candidates(limit)
    run = TagRun(counters={"candidates": len(rows), "rejected": 0, "failed": 0})
    for batch in _batches(rows, batch_size):
        contexts = {row["ingredient_id"]: tag_context(row) for row in batch}
        items = [(row["ingredient_id"], contexts[row["ingredient_id"]]) for row in batch]
        try:
            text = llm_batch.sync_message(
                build_params(render_tag_batch_prompt(catalog, items), len(batch))
            )
        except (AnthropicError, HTTPError) as error:
            log.warning("tagging batch of %d ingredients failed: %s", len(batch), error)
            run.counters["failed"] += len(batch)
            continue
        valid, errors = parse_tag_batch_result(
            text, allowed, [row["ingredient_id"] for row in batch]
        )
        for row in batch:
            ingredient_id = row["ingredient_id"]
            if ingredient_id not in valid:
                log.warning(
                    "tagging %s rejected: %s",
                    row["inci_name"],
                    errors.get(ingredient_id, "invalid_tag_result"),
                )
                run.counters["rejected"] += 1
                continue
            context = contexts[ingredient_id]
            run.proposals.extend(
                Proposal(ingredient_id, row["inci_name"], tag, resolve_source(source, context))
                for tag, source in valid[ingredient_id].items()
            )
    return write("llm", run, dry_run=dry_run)


def write_review_report(path: Path, entries: list[ReviewEntry]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    rows = [entry.report_row() for entry in entries]
    if path.suffix.lower() == ".csv":
        fieldnames = ["ingredient", "tag", "origin", "source", "decision", "rationale"]
        with path.open("w", encoding="utf-8", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=fieldnames)
            writer.writeheader()
            for row in rows:
                writer.writerow(
                    row | {"source": json.dumps(row["source"], ensure_ascii=False)}
                )
        return
    path.write_text(json.dumps(rows, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def _review_entry(row: dict[str, Any], decision: str, rationale: str) -> ReviewEntry:
    return ReviewEntry(
        row["tag_id"],
        row["inci_name"],
        row["tag"],
        row["origin"],
        row["source"],
        decision,
        rationale[:REVIEW_RATIONALE_MAX_LEN],
    )


def run_review(
    *, publish: bool, report_path: Path | None = None, batch_size: int = DEFAULT_BATCH_SIZE
) -> ReviewRun:
    rows = db.fetch_draft_tags_for_review()
    run = ReviewRun(
        counters={
            "drafts": 0,
            "skipped": 0,
            "approved": 0,
            "rejected": 0,
            "published": 0,
            "recorded_rejections": 0,
            "publish_failed": 0,
            "invalid": 0,
            "failed": 0,
        }
    )
    eligible: list[dict[str, Any]] = []
    for row in rows:
        if row.get("origin") not in REVIEW_ORIGINS or row.get("review_status", "draft") != "draft":
            run.counters["skipped"] += 1
            continue
        eligible.append(row)
    run.counters["drafts"] = len(eligible)
    for batch in _batches(eligible, batch_size):
        items = [(row["tag_id"], review_context(row)) for row in batch]
        try:
            text = llm_batch.sync_message(
                build_params(render_review_batch_prompt(items), len(batch))
            )
        except (AnthropicError, HTTPError) as error:
            log.warning("reviewing batch of %d tags failed: %s", len(batch), error)
            for row in batch:
                run.counters["failed"] += 1
                run.entries.append(_review_entry(row, "failed", str(error)))
            continue
        valid, errors = parse_review_batch_result(text, [row["tag_id"] for row in batch])
        for row in batch:
            tag_id = row["tag_id"]
            if tag_id not in valid:
                detail = errors.get(tag_id, "invalid_tag_result")
                log.warning("reviewing %s/%s invalid: %s", row["inci_name"], row["tag"], detail)
                run.counters["invalid"] += 1
                run.entries.append(_review_entry(row, "invalid", detail))
                continue
            verdict = valid[tag_id]
            if (
                row["tag"] == PORE_CLOGGING
                and verdict.approve
                and not has_comedogenicity_study(row.get("source"))
            ):
                verdict = ReviewResult(approve=False, rationale=PORE_CLOGGING_RATIONALE)
            if verdict.approve:
                run.counters["approved"] += 1
                decision = "approved"
                write_call = db.ai_publish_ingredient_tag
                success_counter = "published"
            else:
                run.counters["rejected"] += 1
                decision = "rejected"
                write_call = db.ai_reject_ingredient_tag
                success_counter = "recorded_rejections"
            rationale = verdict.rationale
            if publish:
                try:
                    write_call(tag_id, verdict.rationale)
                except DatabaseError as error:
                    detail = error.message or str(error)
                    log.warning(
                        "recording review for %s/%s failed: %s",
                        row["inci_name"],
                        row["tag"],
                        detail,
                    )
                    run.counters["publish_failed"] += 1
                    decision = "publish_failed"
                    rationale = detail
                else:
                    run.counters[success_counter] += 1
            run.entries.append(_review_entry(row, decision, rationale))
    if report_path is not None:
        write_review_report(report_path, run.entries)
    return run
