from submission_pipeline import db


def test_worker_claim_and_finish_use_fencing_token(monkeypatch):
    calls = []
    monkeypatch.setattr(db, "rpc", lambda name, params: calls.append((name, params)) or [])
    db.claim_jobs()
    db.finish_job({"id": "submission", "job": {"locked_at": "claim-time"}}, [{"position": 0, "raw_text": "Water"}], None)
    assert calls[0] == ("claim_submission_jobs", {"p_limit": 25, "p_stale_minutes": 30, "p_max_attempts": 3})
    assert calls[1][0] == "finish_submission_job"
    assert calls[1][1]["p_locked_at"] == "claim-time"
    assert "resolution" not in calls[1][1]["p_tokens"][0]


def test_default_retention_is_fourteen_days(monkeypatch):
    calls = []
    monkeypatch.setattr(db, "rpc", lambda name, params: calls.append((name, params)) or [])
    db.purge_candidates()
    db.purge_submission("submission")
    assert calls == [
        ("list_submission_purge_candidates", {"purge_days": 14}),
        ("purge_submission", {"p_id": "submission", "purge_days": 14}),
    ]


def test_retention_can_be_configured(monkeypatch):
    monkeypatch.setenv("PURGE_DAYS", "21")
    calls = []
    monkeypatch.setattr(db, "rpc", lambda name, params: calls.append(params) or [])
    db.purge_candidates()
    assert calls == [{"purge_days": 21}]
