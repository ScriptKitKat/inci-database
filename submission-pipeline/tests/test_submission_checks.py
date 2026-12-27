from unittest.mock import Mock

import httpx
import pytest

from submission_pipeline import config, cosing, db, llm, matching
from submission_pipeline.normalize import LabelToken
from submission_pipeline.stages import check, intake


@pytest.fixture(autouse=True)
def check_settings(worker_settings, monkeypatch):
    monkeypatch.setenv("WEB_VERIFICATION_ENABLED", "true")
    monkeypatch.setenv("PHOTO_VERIFICATION_ENABLED", "false")
    config.settings.cache_clear()


ROW = {"id": "submission", "brand_name": "Brand", "product_name": "Cream"}
TOKENS = [{"position": 0, "raw_text": "Water"}]


def web_result(**changes):
    return {
        "source_url": "https://brand.test/cream",
        "source_type": "official",
        "product_matches": True,
        "overlap": 0.9,
        "message": "Ingredient list differs",
        **changes,
    }


def test_web_enabled_by_default_and_research_injected():
    research = Mock(return_value=web_result(overlap=0.2))
    flags = check.run(ROW, TOKENS, research)
    assert config.settings().web_verification_enabled
    assert flags == [
        {
            "code": "web_mismatch",
            "severity": "high",
            "message": "Ingredient list differs (https://brand.test/cream)",
            "token_positions": [],
        }
    ]
    assert research.call_args.kwargs == {"research": True}
    assert '"brand": "Brand"' in research.call_args.args[0]


@pytest.mark.parametrize(
    "result",
    [
        None,
        {},
        web_result(),
        web_result(source_url="javascript:bad"),
        web_result(source_type="blog"),
        web_result(overlap=True),
        web_result(overlap=-1),
        web_result(overlap=2),
    ],
)
def test_missing_matching_or_invalid_web_evidence_skips(result):
    assert check.run(ROW, TOKENS, Mock(return_value=result)) == []


def test_product_mismatch_flags_even_high_overlap():
    assert (
        check.run(ROW, TOKENS, Mock(return_value=web_result(product_matches=False)))[0]["code"]
        == "web_mismatch"
    )


def test_web_outage_does_not_crash():
    assert check.run(ROW, TOKENS, Mock(side_effect=RuntimeError("timeout"))) == []


def test_disabled_web_never_calls_client(monkeypatch):
    monkeypatch.setenv("WEB_VERIFICATION_ENABLED", "false")
    config.settings.cache_clear()
    research = Mock(side_effect=AssertionError("network forbidden"))
    assert check.run(ROW, TOKENS, research) == []
    research.assert_not_called()


def metadata(name="GLYCERIN", ref="34040", kind="ingredient", status=None, **extra):
    return {"inciName": [name], "substanceId": [ref], "itemType": [kind], "status": status, **extra}


def test_cosing_prefers_active_over_blank_and_rejects_inactive(monkeypatch):
    monkeypatch.setattr(
        cosing,
        "search_records",
        lambda *args: [
            metadata(ref="1"),
            metadata(ref="2", status=["Active"]),
            metadata(ref="3", status=["Inactive"]),
        ],
    )
    assert cosing.lookup_exact("Glycerin")["ref_no"] == "2"


def test_cosing_blank_status_parenthetical_and_reference_metadata(monkeypatch):
    calls = []

    def search(must, size=100):
        calls.append(must)
        if "term" in must[0]:
            return [metadata(casNo=["56-81-5"], functionName=["HUMECTANT"])]
        return [] if "\\(" in must[0]["text"]["query"] else [metadata()]

    monkeypatch.setattr(cosing, "search_records", search)
    match = cosing.lookup_exact("Glycerin (Glycerol)")
    assert match["query_name"] == "Glycerin (Glycerol)"
    assert match["inci_name"] == "GLYCERIN"
    assert len(calls) == 2
    assert cosing.lookup_reference(match["ref_no"])["casNo"] == "56-81-5"


def test_substance_resolves_only_one_linked_ingredient(monkeypatch):
    substance = metadata(
        name="GLYCEROL", ref="11", kind="substance", identifiedIngredient=["34040"]
    )

    def search(must, size=100):
        ref = must[0].get("term", {}).get("substanceId")
        return [metadata()] if ref == "34040" else [substance]

    monkeypatch.setattr(cosing, "search_records", search)
    match = cosing.lookup_exact("Glycerol")
    assert match["inci_name"] == "GLYCERIN"
    assert match["ref_no"] == "34040"
    record = cosing.lookup_reference("11")
    assert record["resolvedFromSubstanceRef"] == "11"
    assert "GLYCEROL" in record["otherNames"]
    substance["identifiedIngredient"] = ["34040", "99"]
    with pytest.raises(ValueError, match="not found uniquely"):
        cosing.lookup_exact("Glycerol")


def test_ambiguous_name_never_auto_verifies(monkeypatch):
    monkeypatch.setattr(cosing, "search_records", lambda *args: [metadata(), metadata(ref="99")])
    assert cosing.lookup_exact("Glycerin") is None


def test_unique_cosing_record_is_kept_without_llm(monkeypatch):
    monkeypatch.setattr(db, "match_candidates", lambda text: [])
    monkeypatch.setattr(
        cosing,
        "cached_lookup",
        lambda text: {
            "ref_no": "34040",
            "inci_name": "GLYCERIN",
            "url": "https://ec.europa.eu/example",
        },
    )
    record = {"substanceId": "34040", "inciName": "GLYCERIN", "functionName": [], "otherNames": []}
    monkeypatch.setattr(cosing, "lookup_reference", lambda ref: record)
    monkeypatch.setattr(llm, "pick_ingredient", Mock(side_effect=AssertionError("LLM forbidden")))
    assert matching.suggest(LabelToken("Glycerin"), 0)["evidence"]["cosing_record"] == record


def test_fuzzy_candidate_retains_check_evidence(monkeypatch):
    monkeypatch.setattr(
        db,
        "match_candidates",
        lambda text: [{"ingredient_id": "id", "match_source": "fuzzy", "confidence": 0.8}],
    )
    monkeypatch.setattr(cosing, "cached_lookup", lambda text: None)
    monkeypatch.setattr(llm, "pick_ingredient", lambda *args: None)
    assert matching.suggest(LabelToken("Waterr"), 0)["evidence"]["catalog_match_source"] == "fuzzy"


def test_intake_checks_before_finish_and_passes_web_flags(monkeypatch):
    row = {**ROW, "raw_ingredient_text": "Water,Glycerin,Salt", "job": {"locked_at": "lease"}}
    events = []
    flags = [{"code": "web_mismatch"}]
    monkeypatch.setattr(db, "claim_jobs", lambda: [row])
    monkeypatch.setattr(
        matching, "suggest", lambda token, index: {"position": index, "raw_text": token.raw_text}
    )
    monkeypatch.setattr(db, "duplicate_formula", lambda *args: None)
    monkeypatch.setattr(check, "run", lambda *args: events.append("check") or flags)
    monkeypatch.setattr(db, "finish_job", lambda *args: events.append(args))
    assert intake.run()["ready"] == 1
    assert events[0] == "check"
    assert events[1][-1] == flags


@pytest.mark.parametrize(
    "photos,flags,expected_copies",
    [
        ([], [], 0),
        ([{"storage_path": "front.jpg", "sort_order": 0}], [], 1),
        ([{"storage_path": "front.jpg", "sort_order": 0}], [{"code": "web_mismatch"}], 0),
    ],
)
def test_finish_handles_absent_photos_and_copies_before_atomic_rpc(
    monkeypatch, photos, flags, expected_copies
):
    client = Mock()
    client.table.return_value.select.return_value.eq.return_value.execute.return_value.data = photos
    monkeypatch.setattr(db, "client", lambda: client)
    events = []
    response = httpx.Response(409, request=httpx.Request("POST", "http://local.test"))
    monkeypatch.setattr(db.httpx, "post", lambda *args, **kwargs: events.append("copy") or response)
    monkeypatch.setattr(db, "rpc", lambda name, params: events.append((name, params)))
    db.finish_job({**ROW, "job": {"locked_at": "lease"}}, TOKENS, None, flags)
    assert events.count("copy") == expected_copies
    assert events[-1][0] == "complete_submission_verification"
    assert events[-1][1]["p_flags"] == flags


@pytest.mark.parametrize("urls", [[], ["https://photos.test/label"]])
def test_optional_photos_skip_absent_and_compare_present(monkeypatch, urls):
    monkeypatch.setenv("PHOTO_VERIFICATION_ENABLED", "true")
    monkeypatch.setenv("WEB_VERIFICATION_ENABLED", "false")
    config.settings.cache_clear()
    photo = Mock(
        return_value={"product_matches": False, "overlap": 0.1, "message": "Label differs"}
    )
    flags = check.run(ROW, TOKENS, photo_client=photo, photo_urls=lambda submission_id: urls)
    if urls:
        assert flags == [
            {
                "code": "photo_mismatch",
                "severity": "high",
                "message": "Label differs",
                "token_positions": [],
            }
        ]
        assert photo.call_args.kwargs == {"image_urls": urls}
    else:
        assert flags == []
        photo.assert_not_called()


def test_photo_failures_skip_cleanly(monkeypatch):
    monkeypatch.setenv("PHOTO_VERIFICATION_ENABLED", "true")
    monkeypatch.setenv("WEB_VERIFICATION_ENABLED", "false")
    config.settings.cache_clear()
    assert (
        check.run(
            ROW,
            TOKENS,
            photo_client=Mock(side_effect=RuntimeError("timeout")),
            photo_urls=lambda submission_id: ["https://photos.test/label"],
        )
        == []
    )


def test_multimodal_llm_uses_injected_client(monkeypatch):
    monkeypatch.setenv("ANTHROPIC_API_KEY", "test-key")
    config.settings.cache_clear()
    client = Mock()
    block = Mock(type="text", text='{"product_matches":true}')
    client.messages.create.return_value = Mock(stop_reason="end_turn", content=[block])
    monkeypatch.setattr(llm, "client", lambda: client)
    assert llm.message_json("Compare", image_urls=["https://photos.test/label"]) == {
        "product_matches": True
    }
    assert client.messages.create.call_args.kwargs["messages"][0]["content"] == [
        {"type": "text", "text": "Compare"},
        {"type": "image", "source": {"type": "url", "url": "https://photos.test/label"}},
    ]


@pytest.mark.parametrize("photos", [[], [{"storage_path": "label.jpg"}]])
def test_photo_provider_skips_missing_photos_and_signs_existing(monkeypatch, photos):
    client = Mock()
    client.table.return_value.select.return_value.eq.return_value.execute.return_value.data = photos
    bucket = client.storage.from_.return_value
    bucket.create_signed_urls.return_value = [
        {"signedUrl": "https://photos.test/label", "error": None},
        {"signedUrl": None, "error": "missing"},
    ]
    monkeypatch.setattr(db, "client", lambda: client)
    assert db.submission_photo_urls("submission") == (
        ["https://photos.test/label"] if photos else []
    )
    if photos:
        bucket.create_signed_urls.assert_called_once_with(["label.jpg"], 300)
    else:
        client.storage.from_.assert_not_called()


@pytest.mark.parametrize(
    "name,expected",
    [
        ("Glycerin (Glycerol)", "Glycerin"),
        ("PEG (40)", "PEG (40)"),
        ("Polymer (A/B)", "Polymer (A/B)"),
        ("Aqua (Water, Eau)", "Aqua (Water, Eau)"),
    ],
)
def test_parenthetical_fallback_only_strips_name_aliases(name, expected):
    assert cosing.strip_parenthetical(name) == expected


def test_malformed_cosing_status_is_not_treated_as_blank():
    assert cosing.record_status({"status": False}) == "inactive"
