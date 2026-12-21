import pytest

from submission_pipeline import cosing, db


def payload(name="GLYCERIN", status="Active", ref="34040"):
    return {"results": [{"metadata": {
        "inciName": [name], "substanceId": [ref], "itemType": ["ingredient"], "status": [status],
    }}]}


def test_exact_name_only():
    result = cosing.parse_exact_match(payload(), "Glycerin")
    assert result == {"inci_name": "GLYCERIN", "ref_no": "34040", "url": f"{cosing.COSING_ROOT}/details/34040"}
    assert cosing.parse_exact_match(payload("HYDROLYZED GLYCERIN"), "Glycerin") is None
    assert cosing.parse_exact_match(payload("SODIUM HYALURONATE"), "Sodium-Hyaluronate") is None
    assert cosing.parse_exact_match(payload(status="Not active"), "Glycerin") is None


def test_ambiguous_official_records_require_manual_review():
    value = payload()
    value["results"].extend(payload(ref="99999")["results"])
    assert cosing.parse_exact_match(value, "Glycerin") is None


@pytest.mark.parametrize("value", [{}, {"results": [{}]}, payload(ref="bad")])
def test_changed_response_does_not_silently_verify(value):
    with pytest.raises(ValueError):
        cosing.parse_exact_match(value, "Glycerin")


@pytest.mark.parametrize("result", [None, {"inci_name": "GLYCERIN", "ref_no": "34040", "url": f"{cosing.COSING_ROOT}/details/34040"}])
def test_lookup_cache_includes_negative_results(monkeypatch, result):
    cache = {}
    calls = []
    monkeypatch.setattr(db, "cached_cosing", lambda name: cache.get(name))
    monkeypatch.setattr(db, "cache_cosing", lambda name, value: cache.update({name: {"result": value}}))
    monkeypatch.setattr(cosing, "lookup_exact", lambda name: calls.append(name) or result)
    assert cosing.cached_lookup("Glycerin") == result
    assert cosing.cached_lookup("Glycerin") == result
    assert calls == ["Glycerin"]


def test_network_failure_is_not_cached(monkeypatch):
    monkeypatch.setattr(db, "cached_cosing", lambda name: None)
    monkeypatch.setattr(db, "cache_cosing", lambda *args: pytest.fail("failure must not be cached"))

    def unavailable(name):
        raise RuntimeError("timeout")

    monkeypatch.setattr(cosing, "lookup_exact", unavailable)
    with pytest.raises(RuntimeError):
        cosing.cached_lookup("Glycerin")
