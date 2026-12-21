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


def test_proposal_receives_controlled_vocabulary(monkeypatch):
    vocabulary = {"tags": [{"type": "benefit", "label": "Hydrating"}], "functions": []}
    prompts = []
    proposal = [{"kind": "tag", "type": "benefit", "label": "Hydrating", "source_url": "https://example.test"}]
    monkeypatch.setattr(llm, "message_json", lambda prompt, **kwargs: prompts.append(prompt) or proposal)
    assert llm.propose_details({"inci_name": "Water"}, [], vocabulary) == proposal
    assert '"vocabulary"' in prompts[0]
    assert '"Hydrating"' in prompts[0]


def test_proposal_rejects_invented_vocabulary(monkeypatch):
    monkeypatch.setattr(llm, "message_json", lambda *args, **kwargs: [{"kind": "function", "code": "invented", "label": "Invented", "source_url": "https://example.test"}])
    with pytest.raises(ValueError, match="controlled vocabulary"):
        llm.propose_details({"inci_name": "Water"}, [], {"tags": [], "functions": []})
