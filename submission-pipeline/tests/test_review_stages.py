from submission_pipeline import cosing, db, llm
from submission_pipeline.stages import drafts, purge, verify


def test_verification_keeps_non_cosing_names_manual(monkeypatch):
    monkeypatch.setattr(db, "ingredient_queue", lambda verified: [
        {"ingredient_id": "one", "inci_name": "Glycerin"},
        {"ingredient_id": "two", "inci_name": "Other"},
    ])
    monkeypatch.setattr(cosing, "cached_lookup", lambda name: {"inci_name": "GLYCERIN"} if name == "Glycerin" else None)
    verified = []
    monkeypatch.setattr(db, "verify_ingredient", lambda *args: verified.append(args))
    assert verify.run() == {"verified": 1, "manual": 1, "failed": 0}
    assert verified == [("one", {"inci_name": "GLYCERIN"})]


def test_drafts_are_only_proposed(monkeypatch):
    ingredient = {"ingredient_id": "one", "inci_name": "Glycerin"}
    monkeypatch.setattr(db, "ingredient_queue", lambda verified, limit=None: [ingredient] if verified else [])
    monkeypatch.setattr(db, "ingredient_sources", lambda ingredient_id: [])
    monkeypatch.setattr(db, "vocabulary", lambda: {"tags": [], "functions": []})
    verified = [{"id": "two", "inci_name": "Niacinamide"}]
    monkeypatch.setattr(db, "verified_ingredients", lambda: verified)
    proposal = [{"kind": "profile", "rating": "goodie", "summary": "Humectant"}]
    received = []
    monkeypatch.setattr(llm, "propose_details", lambda *args: received.append(args) or proposal)
    drafted = []
    monkeypatch.setattr(db, "create_draft", lambda *args: drafted.append(args) or "draft")
    assert drafts.run() == {"drafted": 1, "skipped": 0, "failed": 0}
    assert drafted == [("one", proposal)]
    assert received == [(ingredient, [], {"tags": [], "functions": []}, verified, None)]


def test_purge_deletes_storage_before_rows(monkeypatch):
    monkeypatch.setattr(db, "purge_candidates", lambda: [{"id": "one", "photos": [{"storage_path": "front.jpg"}, {"storage_path": "label.jpg"}]}])
    events = []
    monkeypatch.setattr(db, "delete_submission_photos", lambda paths: events.append(("storage", paths)))
    monkeypatch.setattr(db, "purge_submission", lambda submission_id: events.append(("rows", submission_id)) or True)
    assert purge.run() == {"purged": 1, "failed": 0}
    assert events == [("storage", ["front.jpg", "label.jpg"]), ("rows", "one")]


def test_storage_failure_keeps_rows(monkeypatch):
    monkeypatch.setattr(db, "purge_candidates", lambda: [{"id": "one", "photos": [{"storage_path": "front.jpg"}]}])

    def fail(paths):
        raise RuntimeError("Storage unavailable")

    monkeypatch.setattr(db, "delete_submission_photos", fail)
    deleted = []
    monkeypatch.setattr(db, "purge_submission", lambda submission_id: deleted.append(submission_id))
    assert purge.run() == {"purged": 0, "failed": 1}
    assert deleted == []
