import logging

import typer

from .config import settings
from .stages import drafts, intake, purge, verify

app = typer.Typer(help="Prepare product submissions and ingredient drafts for human review.")
STAGES = {"intake": intake.run, "verify": verify.run, "drafts": drafts.run, "purge": purge.run}


@app.callback()
def configure_logging() -> None:
    logging.basicConfig(level=settings().log_level)


@app.command()
def run(stage: str | None = typer.Option(None, "--stage")) -> None:
    if stage is not None and stage not in STAGES:
        raise typer.BadParameter("stage must be one of " + ", ".join(STAGES))
    failed = 0
    for name in [stage] if stage else STAGES:
        counters = STAGES[name]()
        failed += counters.get("failed", 0)
        typer.echo(f"{name}: {counters}")
    if failed:
        raise typer.Exit(1)


if __name__ == "__main__":
    app()
