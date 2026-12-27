from submission_pipeline import db, matching
from submission_pipeline.normalize import tokenize_label
from submission_pipeline.stages import intake


def test_preserves_label_spelling_and_optional_section():
    tokens = tokenize_label("Ingredients: Aqua (Water, Eau), 1,2-Hexanediol; Glycerin\nMay contain: CI 77491, CI 77492")
    assert [t.raw_text for t in tokens] == [
        "Aqua (Water, Eau)", "1,2-Hexanediol", "Glycerin", "CI 77491", "CI 77492",
    ]
    assert [t.is_optional for t in tokens] == [False, False, False, True, True]


def test_numeric_commas_and_names_remain_unchanged():
    assert [t.raw_text for t in tokenize_label("PEG-40 Hydrogenated Castor Oil, Sodium Hyaluronate")] == [
        "PEG-40 Hydrogenated Castor Oil", "Sodium Hyaluronate",
    ]


def test_finishes_ready_with_duplicate_suggestion(monkeypatch):
    row = {"id": "submission", "job": {"locked_at": "lease"}, "raw_ingredient_text": "Water,Glycerin"}
    monkeypatch.setattr(db, "claim_jobs", lambda: [row])
    monkeypatch.setattr(intake.check, "run", lambda *args: [])
    monkeypatch.setattr(matching, "suggest", lambda token, index: {"position": index, "raw_text": token.raw_text})
    monkeypatch.setattr(db, "duplicate_formula", lambda row, tokens: "product")
    finished = []
    monkeypatch.setattr(db, "finish_job", lambda *args: finished.append(args))
    assert intake.run() == {"ready": 1, "failed": 0, "duplicate_suggestions": 1}
    assert finished == [(row, [{"position": 0, "raw_text": "Water"}, {"position": 1, "raw_text": "Glycerin"}], "product", [])]


def test_failed_finish_releases_only_its_claim(monkeypatch):
    row = {"id": "submission", "job": {"locked_at": "lease"}, "raw_ingredient_text": "Water"}
    monkeypatch.setattr(db, "claim_jobs", lambda: [row])
    monkeypatch.setattr(intake.check, "run", lambda *args: [])
    monkeypatch.setattr(matching, "suggest", lambda token, index: {})
    monkeypatch.setattr(db, "duplicate_formula", lambda row, tokens: None)

    def fail(*args):
        raise RuntimeError("database unavailable")

    monkeypatch.setattr(db, "finish_job", fail)
    errors = []
    monkeypatch.setattr(db, "fail_job", lambda *args: errors.append(args))
    assert intake.run()["failed"] == 1
    assert errors == [(row, "database unavailable")]
