from pathlib import Path
from uuid import uuid4

import pytest
from typer.testing import CliRunner

from submission_pipeline import cli, db, llm
from submission_pipeline.stages import drafts


@pytest.mark.parametrize("args", [["run"], ["run", "--mode", "pipeline"]])
def test_pipeline_never_drafts(monkeypatch, args):
    stages = []
    monkeypatch.setattr(cli, "STAGES", {
        name: lambda name=name: stages.append(name) or {"failed": 0}
        for name in cli.PIPELINE_STAGES
    })
    monkeypatch.setattr(drafts, "run", lambda **kwargs: pytest.fail("pipeline drafted"))
    result = CliRunner().invoke(cli.app, args)
    assert result.exit_code == 0, result.output
    assert stages == ["intake", "verify", "purge"]


def test_cron_uses_explicit_pipeline_mode():
    workflow = Path(__file__).parents[2] / ".github/workflows/submission-pipeline.yml"
    text = workflow.read_text()
    assert "args=(run --mode pipeline)" in text
    assert '[ "$EVENT_NAME" = "workflow_dispatch" ]' in text
    assert "${{ inputs.ingredient_ids }}" in text


@pytest.mark.parametrize("args", [
    ["--mode", "unknown"], ["--stage", "drafts"], ["--ingredient-ids", str(uuid4())],
    ["--draft-limit", "5"], ["--mode", "drafts", "--ingredient-ids", "bad"],
    ["--mode", "drafts", "--draft-limit", "0"],
    ["--mode", "drafts", "--stage", "intake"],
])
def test_invalid_selection_is_rejected(args):
    assert CliRunner().invoke(cli.app, ["run", *args]).exit_code == 2


def test_explicit_ids_are_forwarded_exactly(monkeypatch):
    ids = [str(uuid4()), str(uuid4())]
    received = []
    monkeypatch.setattr(drafts, "run", lambda **kwargs: received.append(kwargs) or {"failed": 0})
    result = CliRunner().invoke(cli.app, ["run", "--mode", "drafts", "--ingredient-ids", ",".join(ids)])
    assert result.exit_code == 0, result.output
    assert received == [{"ingredient_ids": ids, "limit": None, "sections": None}]


def test_limit_reaches_queue_and_only_selected_ids_are_drafted(monkeypatch):
    selected = [{"ingredient_id": "one", "inci_name": "Glycerin"}]
    requests = []
    monkeypatch.setattr(db, "ingredient_queue", lambda verified, limit: requests.append(limit) or selected)
    monkeypatch.setattr(db, "draft_candidates", lambda ids: selected)
    monkeypatch.setattr(db, "vocabulary", lambda: {"tags": [], "functions": []})
    monkeypatch.setattr(db, "verified_ingredients", lambda: [])
    monkeypatch.setattr(db, "ingredient_sources", lambda ingredient_id: [])
    monkeypatch.setattr(llm, "propose_details", lambda *args: [{"kind": "alias", "alias": "Glycerol"}])
    created = []
    monkeypatch.setattr(db, "create_draft", lambda ingredient_id, proposal: created.append(ingredient_id) or "draft")
    assert drafts.run(limit=1)["drafted"] == 1
    assert requests == [1]
    assert drafts.run(ingredient_ids=["one", "unverified"])["skipped"] == 1
    assert created == ["one", "one"]


def test_stage_failure_sets_workflow_exit_status(monkeypatch):
    monkeypatch.setattr(cli, "STAGES", {"intake": lambda: {"failed": 1}})
    assert CliRunner().invoke(cli.app, ["run", "--stage", "intake"]).exit_code == 1
