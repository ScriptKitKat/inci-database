from typer.testing import CliRunner

from submission_pipeline import cli


def test_workflow_entrypoint_runs_all_stages_in_order(monkeypatch):
    stages = []
    monkeypatch.setattr(cli, "STAGES", {
        name: lambda name=name: stages.append(name) or {"failed": 0}
        for name in ["intake", "verify", "drafts", "purge"]
    })
    result = CliRunner().invoke(cli.app, ["run"])
    assert result.exit_code == 0
    assert stages == ["intake", "verify", "drafts", "purge"]


def test_stage_failure_sets_workflow_exit_status(monkeypatch):
    monkeypatch.setattr(cli, "STAGES", {"intake": lambda: {"failed": 1}})
    assert CliRunner().invoke(cli.app, ["run", "--stage", "intake"]).exit_code == 1
