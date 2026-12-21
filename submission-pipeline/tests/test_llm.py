import pytest

from submission_pipeline import llm


@pytest.mark.parametrize("response", [
    {"ingredient_id": "invented", "confidence": 1},
    {"ingredient_id": "one", "confidence": 0.2},
    {"ingredient_id": "one", "confidence": 1.1},
    {"ingredient_id": "one", "confidence": True},
    None,
])
def test_llm_cannot_choose_invented_or_low_confidence_ids(monkeypatch, response):
    monkeypatch.setattr(llm, "message_json", lambda *args: response)
    assert llm.pick_ingredient("Text", [{"ingredient_id": "one"}]) is None


def test_llm_pick_stays_a_suggestion(monkeypatch):
    monkeypatch.setattr(llm, "message_json", lambda *args: {"ingredient_id": "one", "confidence": 0.9})
    assert llm.pick_ingredient("Text", [{"ingredient_id": "one"}]) == {"ingredient_id": "one", "confidence": 0.9}


@pytest.mark.parametrize("proposal", [
    [], [{"kind": "summary", "summary": "Missing source"}],
    [{"kind": "summary", "summary": "Fake URL", "source_url": "javascript:alert(1)"}],
    [{"kind": "summary", "source_url": "https://example.test"}],
    [{"kind": "unknown", "source_url": "https://example.test"}],
])
def test_every_draft_item_requires_a_source_and_content(proposal):
    with pytest.raises(ValueError):
        llm.validate_proposal(proposal)


def test_summary_can_be_proposed_without_rating():
    proposal = [{"kind": "summary", "summary": "Humectant", "source_url": "https://example.test"}]
    assert llm.validate_proposal(proposal) == proposal
