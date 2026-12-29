from submission_pipeline import db


class EmptyPhotosClient:
    def table(self, name):
        return self

    def select(self, columns):
        return self

    def eq(self, column, value):
        return self

    def execute(self):
        return self

    data = []


def test_worker_claim_and_finish_use_fencing_token(monkeypatch):
    calls = []
    monkeypatch.setattr(db, "rpc", lambda name, params: calls.append((name, params)) or [])
    monkeypatch.setattr(db, "client", lambda: EmptyPhotosClient())
    db.claim_jobs()
    db.finish_job({"id": "submission", "job": {"locked_at": "claim-time"}}, [{"position": 0, "raw_text": "Water"}], None, [])
    assert calls[0] == ("claim_submission_jobs", {"p_limit": 25, "p_stale_minutes": 30, "p_max_attempts": 3})
    assert calls[1][0] == "complete_submission_verification"
    assert calls[1][1]["p_flags"] == []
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


def test_cosing_verification_skips_aliases_colliding_with_active_names(monkeypatch):
    from types import SimpleNamespace
    from submission_pipeline import cosing

    record = {"substanceId": "12345", "inciName": "CI 77891", "otherNames": ["Titanium Dioxide", "Safe Alias"], "annexEntries": [{"annex": "IV", "referenceNo": "143", "maxConcentration": "25%"}]}
    monkeypatch.setattr(cosing, "lookup_reference", lambda ref: record.copy())

    class Catalog:
        def table(self, name):
            assert name == "ingredients"
            return self

        def select(self, columns):
            assert columns == "inci_name"
            return self

        def is_(self, column, value):
            assert (column, value) == ("merged_into_id", "null")
            return self

        def neq(self, column, value):
            assert (column, value) == ("id", "colorant")
            return self

        def order(self, column):
            assert column == "id"
            return self

        def range(self, start, end):
            assert (start, end) == (0, 999)
            return self

        def execute(self):
            return SimpleNamespace(data=[{"inci_name": "TITANIUM DIOXIDE"}])

    monkeypatch.setattr(db, "client", lambda: Catalog())
    calls = []
    monkeypatch.setattr(db, "rpc", lambda name, params: calls.append((name, params)))
    db.verify_ingredient("colorant", {"inci_name": "CI 77891", "ref_no": "12345"})
    assert calls == [("apply_cosing_verification", {"p_id": "colorant", "p_record": {**record, "otherNames": ["Safe Alias"]}})]


def test_submission_payload_preserves_cosing_annex_entries(monkeypatch):
    calls = []
    monkeypatch.setattr(db, "rpc", lambda name, params: calls.append((name, params)))
    monkeypatch.setattr(db, "client", lambda: EmptyPhotosClient())
    tokens = [{"position": 0, "raw_text": "Linalool", "evidence": {"cosing_record": {
        "casNo": "78-70-6", "annexEntries": [{"annex": "III", "referenceNo": "84", "conditions": "Label above thresholds"}],
    }}}]
    db.finish_job({"id": "submission", "job": {"locked_at": "claim-time"}}, tokens, None, [])
    assert calls[0][0] == "complete_submission_verification"
    assert calls[0][1]["p_tokens"] == tokens
