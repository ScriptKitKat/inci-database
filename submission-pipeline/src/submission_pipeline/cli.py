"""Submission pipeline CLI.

`run` executes one full worker tick (the GitHub Actions cron entrypoint);
`submit` creates a submission row for testing or manual entry;
`tags import`, `tags llm` and `tags review` manage deterministic and LLM ingredient tags.
"""

from __future__ import annotations

import logging
from pathlib import Path
from typing import TYPE_CHECKING

import typer

from .config import settings

if TYPE_CHECKING:
    from .ingredient_tags import ReviewRun, TagRun

app = typer.Typer(help="User-submission product verification pipeline.")
tags_app = typer.Typer(help="Import, draft, and review ingredient tags.")
app.add_typer(tags_app, name="tags")

STAGE_ORDER = ("poll", "intake", "submit_batch", "apply", "describe", "enrich", "purge")


def _configure_logging() -> None:
    logging.basicConfig(
        level=settings().log_level,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )


def _stages() -> dict[str, object]:
    from .stages import apply as apply_stage
    from .stages import enrich, intake, purge, verify

    return {
        "poll": verify.poll,
        "intake": intake.run,
        "submit_batch": verify.submit,
        "apply": apply_stage.run,
        "describe": apply_stage.describe,
        "enrich": enrich.run,
        "purge": purge.run,
    }


@app.command()
def run(
    stage: str = typer.Option(
        None, "--stage", help="Run a single stage: " + " | ".join(STAGE_ORDER)
    ),
) -> None:
    """Run one worker tick: poll -> intake -> submit_batch -> apply -> describe -> enrich -> purge."""
    _configure_logging()
    stages = _stages()
    if stage is not None:
        if stage not in stages:
            raise typer.BadParameter(f"unknown stage: {stage}")
        selected = [stage]
    else:
        selected = list(STAGE_ORDER)
    for name in selected:
        counters = stages[name]()  # type: ignore[operator]
        typer.echo(f"{name}: {counters}")


@app.command()
def submit(
    brand: str = typer.Option(..., "--brand", help="Brand name as printed on the product."),
    name: str = typer.Option(..., "--name", help="Product name."),
    ingredients: str = typer.Option(
        ..., "--ingredients", help="Raw ingredient list text (pasted from the label)."
    ),
) -> None:
    """Create a submission (status=received); the worker picks it up next tick."""
    from . import db

    _configure_logging()
    row = db.create_submission(brand, name, ingredients)
    typer.echo(row["id"])


def _echo_tag_run(run: TagRun, dry_run: bool, *, publish: bool = False) -> None:
    if publish:
        verb = "would publish" if dry_run else "publish"
    else:
        verb = "would draft" if dry_run else "draft"
    for proposal in run.proposals:
        typer.echo(f"{verb}: {proposal.inci_name}: {proposal.tag} ({proposal.source['name']})")
    typer.echo(f"tags: {run.counters}")


def _echo_review_run(run: ReviewRun, report: Path) -> None:
    for entry in run.entries:
        typer.echo(f"{entry.decision}: {entry.ingredient}: {entry.tag} ({entry.rationale})")
    typer.echo(f"review: {run.counters}")
    typer.echo(f"report: {report}")


LIMIT_OPTION = typer.Option(100, "--limit", min=0, help="Top N ingredients by published use.")
DRY_RUN_OPTION = typer.Option(False, "--dry-run", help="Print the planned changes and write nothing.")
IMPORT_PUBLISH_OPTION = typer.Option(
    False, "--publish", help="Publish draft import tags for the selected candidates."
)
REVIEW_PUBLISH_OPTION = typer.Option(
    False, "--publish", help="Publish approved LLM drafts and record rejections."
)
BATCH_SIZE_OPTION = typer.Option(
    20, "--batch-size", min=1, help="Number of ingredients or tags to send per LLM request."
)
REPORT_OPTION = typer.Option(
    Path("tag_review_report.json"),
    "--report",
    help="Path to write the JSON or CSV review report.",
)


@tags_app.command("import")
def import_tags(
    limit: int = LIMIT_OPTION,
    dry_run: bool = DRY_RUN_OPTION,
    publish: bool = IMPORT_PUBLISH_OPTION,
) -> None:
    """Draft (and with --publish, publish) tags from EU Annex III and curated INCI name lists."""
    from . import ingredient_tags

    _configure_logging()
    _echo_tag_run(
        ingredient_tags.run_import(limit, dry_run=dry_run, publish=publish),
        dry_run,
        publish=publish,
    )


@tags_app.command("llm")
def llm_tags(
    limit: int = LIMIT_OPTION,
    dry_run: bool = DRY_RUN_OPTION,
    batch_size: int = BATCH_SIZE_OPTION,
) -> None:
    """Draft tags proposed by the LLM in batches from each ingredient's evidence."""
    from . import ingredient_tags

    _configure_logging()
    _echo_tag_run(
        ingredient_tags.run_llm(limit, dry_run=dry_run, batch_size=batch_size),
        dry_run,
    )


@tags_app.command("review")
def review_tags(
    dry_run: bool = DRY_RUN_OPTION,
    publish: bool = REVIEW_PUBLISH_OPTION,
    report: Path = REPORT_OPTION,
    batch_size: int = BATCH_SIZE_OPTION,
) -> None:
    """Review draft LLM tags in batches with the LLM and optionally publish them."""
    from . import ingredient_tags

    if dry_run == publish:
        raise typer.BadParameter("specify exactly one of --dry-run or --publish")
    _configure_logging()
    _echo_review_run(
        ingredient_tags.run_review(publish=publish, report_path=report, batch_size=batch_size),
        report,
    )


if __name__ == "__main__":
    app()
