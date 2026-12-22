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


TARGET = "10000000-0000-0000-0000-000000000001"
OTHER = "10000000-0000-0000-0000-000000000002"
VERIFIED = [{"id": TARGET, "inci_name": "Retinol"}, {"id": OTHER, "inci_name": "Niacinamide"}]
VOCABULARY = {
    "tags": [{"type": "benefit", "label": "Hydrating"}],
    "functions": [{"code": "humectant", "label": "Humectant"}],
}


def validate(items):
    return llm.validate_proposal(items, VOCABULARY, TARGET, VERIFIED)


@pytest.mark.parametrize("proposal", [
    [],
    [{"kind": "summary", "summary": "Retired kind"}],
    [{"kind": "alias", "alias": "Retinol", "source_url": "javascript:alert(1)"}],
    [{"kind": "alias", "alias": "Retinol", "source_url": "https://user:pass@example.test"}],
    [{"kind": "alias"}],
    [{"kind": "identity", "cas_no": " "}],
    [{"kind": "unknown"}],
    [{"kind": "function", "code": "invented", "label": "Invented"}],
    [{"kind": "tag", "type": "texture", "label": "Silky"}],
    [{"kind": "note", "note_kind": "tip", "body": "Retired kind"}],
    [{"kind": "note", "note_kind": "usage_tip", "body": "Apply", "sort_order": True}],
    [{"kind": "warning", "warning_kind": "sun", "severity": "info", "message": "Retired kind"}],
    [{"kind": "warning", "warning_kind": "body_area", "scope": "scalp", "severity": "info", "message": "x"}],
    [{"kind": "regulation", "authority": "EU", "status": "allowed", "checked_at": "2026-02-30"}],
    [{"kind": "interaction", "other_ingredient_id": TARGET, "interaction_kind": "avoid", "message": "Self"}],
    [{"kind": "interaction", "other_ingredient_id": "10000000-0000-0000-0000-000000000003",
      "interaction_kind": "avoid", "message": "Unverified"}],
])
def test_invalid_draft_items_are_rejected(proposal):
    with pytest.raises(ValueError):
        validate(proposal)


def test_source_url_is_optional_and_trimmed():
    assert validate([{"kind": "alias", "alias": " Vitamin A ", "source_url": " "}]) == [
        {"kind": "alias", "alias": "Vitamin A"}
    ]
    assert validate([{"kind": "alias", "alias": "Retinol", "source_url": " https://example.test/a "}]) == [
        {"kind": "alias", "alias": "Retinol", "source_url": "https://example.test/a"}
    ]


def test_every_publishable_kind_keeps_only_database_keys():
    proposal = validate([
        {"kind": "identity", "cas_no": "68-26-8", "ec_no": ""},
        {"kind": "profile", "rating": "goodie", "summary": "Renews skin"},
        {"kind": "function", "code": "humectant", "label": "Humectant"},
        {"kind": "tag", "type": "flag", "label": "May clog pores for some people"},
        {"kind": "note", "note_kind": "typical_concentration", "body": "0.1-1%", "sort_order": 1},
        {"kind": "warning", "warning_kind": "irritation", "severity": "caution",
         "message": "Can irritate at high strength"},
        {"kind": "warning", "warning_kind": "sun_sensitivity", "scope": "pm", "severity": "info",
         "message": "Use at night"},
        {"kind": "regulation", "authority": "EU", "status": "restricted", "checked_at": "2026-12-01"},
        {"kind": "interaction", "other_ingredient_id": OTHER.upper(), "interaction_kind": "works_well",
         "message": "Pairs well", "extra": "dropped"},
    ])
    assert proposal[0] == {"kind": "identity", "cas_no": "68-26-8"}
    assert proposal[4]["sort_order"] == 1
    assert "scope" not in proposal[5] and proposal[6]["scope"] == "pm"
    assert proposal[8] == {
        "kind": "interaction", "other_ingredient_id": OTHER, "interaction_kind": "works_well",
        "message": "Pairs well",
    }


def test_proposal_prompt_carries_context_and_claim_rules(monkeypatch):
    prompts = []
    proposal = [{"kind": "tag", "type": "benefit", "label": "Hydrating"}]
    monkeypatch.setattr(llm, "message_json", lambda prompt, **kwargs: prompts.append(prompt) or proposal)
    ingredient = {"ingredient_id": TARGET, "inci_name": "Retinol"}
    assert llm.propose_details(ingredient, [], VOCABULARY, VERIFIED) == proposal
    assert '"Hydrating"' in prompts[0]
    assert OTHER in prompts[0] and f'"id": "{TARGET}"' not in prompts[0]
    assert "can irritate at high strength" in prompts[0]
    assert "0-5 comedogenic scale" in prompts[0]
    assert "may clog pores for some people" in prompts[0]


def test_proposal_rejects_invented_vocabulary(monkeypatch):
    monkeypatch.setattr(llm, "message_json", lambda *args, **kwargs: [{"kind": "function", "code": "invented", "label": "Invented"}])
    with pytest.raises(ValueError, match="controlled vocabulary"):
        llm.propose_details({"ingredient_id": TARGET, "inci_name": "Water"}, [], VOCABULARY, VERIFIED)


def test_section_filter_keeps_only_requested_draft_sections():
    items = [
        {"kind": "profile", "rating": "goodie", "summary": "Summary"},
        {"kind": "note", "note_kind": "quick_fact", "body": "Fact"},
        {"kind": "note", "note_kind": "usage_tip", "body": "Tip"},
        {"kind": "alias", "alias": "Alias"},
    ]
    proposal = llm.validate_proposal(
        items, VOCABULARY, TARGET, VERIFIED, ["summary", "quick_facts"]
    )
    assert [item["kind"] for item in proposal] == ["profile", "note"]
    assert proposal[1]["note_kind"] == "quick_fact"
