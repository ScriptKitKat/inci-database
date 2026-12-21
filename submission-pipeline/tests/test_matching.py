import pytest

from submission_pipeline import cosing, db, llm, matching
from submission_pipeline.normalize import LabelToken


@pytest.mark.parametrize("source", ["exact", "alias"])
def test_catalog_exact_precedes_external_suggestions(monkeypatch, source):
    monkeypatch.setattr(db, "match_candidates", lambda text: [
        {"ingredient_id": "ingredient", "match_source": source, "confidence": 1},
    ])
    monkeypatch.setattr(cosing, "cached_lookup", lambda text: pytest.fail("unexpected CosIng lookup"))
    monkeypatch.setattr(llm, "pick_ingredient", lambda *args: pytest.fail("unexpected LLM lookup"))
    result = matching.suggest(LabelToken("Water", True), 3)
    assert result["suggestion_source"] == source
    assert result["suggested_ingredient_id"] == "ingredient"
    assert result["evidence"]["is_optional"] is True
    assert "ingredient_id" not in result
    assert "resolution" not in result


def test_fuzzy_is_only_an_llm_hypothesis(monkeypatch):
    monkeypatch.setattr(db, "match_candidates", lambda text: [
        {"ingredient_id": "ingredient", "match_source": "fuzzy", "confidence": 0.9},
    ])
    monkeypatch.setattr(cosing, "cached_lookup", lambda text: None)
    monkeypatch.setattr(llm, "pick_ingredient", lambda *args: {"ingredient_id": "ingredient", "confidence": 0.85})
    result = matching.suggest(LabelToken("Waterr"), 0)
    assert result["suggestion_source"] == "llm"
    assert result["evidence"]["cosing"] == {"checked": True, "match": None}


def test_external_outages_do_not_block_review(monkeypatch):
    monkeypatch.setattr(db, "match_candidates", lambda text: [])

    def unavailable(*args):
        raise RuntimeError("unavailable")

    monkeypatch.setattr(cosing, "cached_lookup", unavailable)
    monkeypatch.setattr(llm, "pick_ingredient", unavailable)
    result = matching.suggest(LabelToken("Unknown"), 0)
    assert result["evidence"]["cosing"] == {"checked": False}
    assert "suggested_ingredient_id" not in result


def test_ambiguous_alias_needs_review(monkeypatch):
    monkeypatch.setattr(db, "match_candidates", lambda text: [
        {"ingredient_id": "one", "match_source": "alias", "confidence": 0.99},
        {"ingredient_id": "two", "match_source": "alias", "confidence": 0.99},
    ])
    monkeypatch.setattr(cosing, "cached_lookup", lambda text: None)
    monkeypatch.setattr(llm, "pick_ingredient", lambda *args: None)
    assert "suggested_ingredient_id" not in matching.suggest(LabelToken("Ambiguous"), 0)
