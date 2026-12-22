import logging
from enum import Enum
from typing import Annotated
from uuid import UUID

import typer

from . import llm
from .config import settings
from .stages import drafts, intake, purge, verify

app = typer.Typer(help="Prepare product submissions and on-demand ingredient drafts.")
PIPELINE_STAGES = ("intake", "verify", "purge")
STAGES = {"intake": intake.run, "verify": verify.run, "purge": purge.run}


class Mode(str, Enum):
    pipeline = "pipeline"
    drafts = "drafts"


@app.callback()
def configure_logging() -> None:
    logging.basicConfig(level=settings().log_level)


@app.command()
def run(
    mode: Annotated[Mode, typer.Option("--mode")] = Mode.pipeline,
    stage: Annotated[str | None, typer.Option("--stage")] = None,
    ingredient_ids: Annotated[str | None, typer.Option("--ingredient-ids")] = None,
    draft_limit: Annotated[int | None, typer.Option("--draft-limit", min=1, max=100)] = None,
    draft_sections: Annotated[str | None, typer.Option("--draft-sections")] = None,
) -> None:
    if mode == Mode.pipeline:
        if ingredient_ids is not None or draft_limit is not None or draft_sections is not None:
            raise typer.BadParameter("draft options require --mode drafts")
        if stage is not None and stage not in PIPELINE_STAGES:
            raise typer.BadParameter("stage must be one of " + ", ".join(PIPELINE_STAGES))
        results = [(name, STAGES[name]()) for name in ([stage] if stage else PIPELINE_STAGES)]
    else:
        if stage is not None:
            raise typer.BadParameter("--stage is only supported in pipeline mode")
        ids = None
        if ingredient_ids is not None:
            try:
                ids = list(dict.fromkeys(str(UUID(part.strip())) for part in ingredient_ids.split(",")))
            except ValueError as error:
                raise typer.BadParameter("ingredient IDs must be comma-separated UUIDs") from error
        sections = None
        if draft_sections is not None:
            sections = list(dict.fromkeys(part.strip() for part in draft_sections.split(",") if part.strip()))
            unknown = [section for section in sections if section not in llm.DRAFT_SECTIONS]
            if not sections or unknown:
                raise typer.BadParameter("draft sections must be a comma-separated list of " + ", ".join(llm.DRAFT_SECTIONS))
        results = [("drafts", drafts.run(ingredient_ids=ids, limit=draft_limit, sections=sections))]
    for name, counters in results:
        typer.echo(f"{name}: {counters}")
    if any(counters.get("failed", 0) for _, counters in results):
        raise typer.Exit(1)


if __name__ == "__main__":
    app()
