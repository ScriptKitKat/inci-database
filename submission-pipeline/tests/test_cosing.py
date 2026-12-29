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


def test_reference_lookup_collects_blank_field_enrichment(monkeypatch):
    value = payload()
    value["results"][0]["metadata"].update({
        "casNo": ["56-81-5"], "ecNo": ["200-289-5"],
        "functionName": ["HUMECTANT", "HUMECTANT"],
        "inciUsaName": ["Glycerin"], "innName": ["glycerol"],
        "phEurName": ["glycerolum"], "chemicalName": ["glycerol"],
    })
    calls = []

    class Response:
        def raise_for_status(self):
            return None

        def json(self):
            return value

    monkeypatch.setattr(cosing, "search_config", lambda: {"euSearchApiUrl": cosing.SEARCH_URL, "euSearchApiKey": "test-key"})
    monkeypatch.setattr(cosing.httpx, "post", lambda *args, **kwargs: calls.append(kwargs) or Response())
    record = cosing.lookup_reference("34040")
    assert record == {
        "substanceId": "34040", "inciName": "GLYCERIN", "casNo": "56-81-5", "ecNo": "200-289-5",
        "functionName": ["HUMECTANT"], "otherNames": ["Glycerin", "glycerol", "glycerolum"],
        "annexEntries": [],
    }
    assert '"substanceId": "34040"' in calls[0]["files"]["query"][1]
    value["results"] = []
    with pytest.raises(ValueError, match="not found uniquely"):
        cosing.lookup_reference("34040")


def test_reference_lookup_rejects_malformed_fields(monkeypatch):
    value = payload()
    value["results"][0]["metadata"]["casNo"] = "56-81-5"

    class Response:
        def raise_for_status(self):
            return None

        def json(self):
            return value

    monkeypatch.setattr(cosing, "search_config", lambda: {"euSearchApiUrl": cosing.SEARCH_URL, "euSearchApiKey": "test-key"})
    monkeypatch.setattr(cosing.httpx, "post", lambda *args, **kwargs: Response())
    with pytest.raises(ValueError, match="invalid CosIng casNo"):
        cosing.lookup_reference("34040")


def test_annex_entries_are_fetched_together_and_joined(monkeypatch):
    ingredient = {
        "itemType": ["ingredient"], "substanceId": ["566"], "inciName": ["METHYLISOTHIAZOLINONE"],
        "cosmeticRestriction": "V/57\r\nV/39\r\nV/57", "identifiedIngredient": ["28785", "31073"],
        "casNo": ["2682-20-4"],
    }
    calls = []
    substances = [
        {"itemType": ["substance"], "substanceId": ["28785"], "annexNo": ["V"], "refNo": ["57"],
         "maximumConcentration": ["0,0015 % Rinse-off products"], "productTypeBodyParts": ["Rinse-off"],
         "wordingOfConditions": ["Avoid contact with eyes"], "other": ["Avoid contact with eyes", "Labelling"],
         "otherRestrictions": ["<empty>", " "]},
        {"itemType": ["substance"], "substanceId": ["31073"], "annexNo": ["V"], "refNo": ["39"],
         "maximumConcentration": ["0.0015%"]},
    ]

    def search(query, size=100):
        calls.append(query)
        return [ingredient] if len(calls) == 1 else substances

    monkeypatch.setattr(cosing, "search_records", search)
    record = cosing.lookup_reference("566")
    assert calls == [[{"term": {"substanceId": "566"}}], [{"terms": {"substanceId": ["28785", "31073"]}}]]
    assert record["annexEntries"] == [
        {"annex": "V", "referenceNo": "57", "maxConcentration": "0,0015 % Rinse-off products",
         "productTypes": "Rinse-off", "conditions": "Avoid contact with eyes\nLabelling"},
        {"annex": "V", "referenceNo": "39", "maxConcentration": "0.0015%", "productTypes": None, "conditions": None},
    ]


def test_substance_cas_fills_empty_ingredient_cas(monkeypatch):
    substance = {"itemType": ["substance"], "substanceId": ["29656"], "annexNo": ["II"], "refNo": ["371"], "casNo": ["70-30-4"]}
    monkeypatch.setattr(cosing, "search_records", lambda *args: [substance])
    record = cosing.ingredient_record("123", {"inciName": ["HEXACHLOROPHENE"], "cosmeticRestriction": "II/371", "identifiedIngredient": ["29656"]})
    assert record["casNo"] == "70-30-4"
    assert record["annexEntries"][0]["annex"] == "II"


def test_empty_restrictions_do_not_fetch_substances(monkeypatch):
    monkeypatch.setattr(cosing, "search_records", lambda *args: pytest.fail("unexpected network call"))
    assert cosing.ingredient_record("34040", {"inciName": ["GLYCERIN"], "cosmeticRestriction": ""})["annexEntries"] == []
