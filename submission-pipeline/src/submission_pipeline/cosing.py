import json
import re
from functools import lru_cache
from typing import Any
from urllib.parse import urlsplit

import httpx

from . import db

COSING_ROOT = "https://ec.europa.eu/growth/tools-databases/cosing"
CONFIG_URL = f"{COSING_ROOT}/assets/env-json-config.json"
SEARCH_URL = "https://webgate.ec.europa.eu/es/search-api/rest/search"


@lru_cache(maxsize=1)
def search_config() -> dict[str, str]:
    response = httpx.get(CONFIG_URL, timeout=30)
    response.raise_for_status()
    config = response.json()
    if config.get("euSearchApiUrl") != SEARCH_URL or not config.get("euSearchApiKey"):
        raise ValueError("CosIng search configuration changed")
    return config


def record_status(metadata: dict[str, Any]) -> str:
    statuses = metadata.get("status")
    if statuses is None:
        statuses = []
    if not isinstance(statuses, list):
        statuses = [statuses]
    if any(not isinstance(value, str) for value in statuses):
        return "inactive"
    values = [value.strip().lower() for value in statuses if value.strip()]
    if not values:
        return "blank"
    if all(value == "active" for value in values):
        return "active"
    return "inactive"


def preferred(records: list[dict[str, Any]]) -> list[dict[str, Any]]:
    active = [row for row in records if record_status(row) == "active"]
    return active or records


def parse_exact_match(payload: dict[str, Any], name: str) -> dict[str, str] | None:
    if not isinstance(payload.get("results"), list):
        raise ValueError("CosIng search response has no results array")
    matches = {}
    for row in payload["results"]:
        metadata = row.get("metadata", {})
        if not isinstance(metadata.get("itemType"), list):
            raise ValueError("CosIng ingredient metadata changed")
        if metadata.get("itemType") != ["ingredient"] or record_status(metadata) == "inactive":
            continue
        names = metadata.get("inciName", [])
        refs = metadata.get("substanceId", [])
        if (
            not isinstance(names, list)
            or not isinstance(refs, list)
            or len(names) != 1
            or len(refs) != 1
        ):
            raise ValueError("CosIng ingredient identity fields changed")
        if names[0].strip().casefold() != name.strip().casefold():
            continue
        ref = str(refs[0])
        if not re.fullmatch(r"[0-9]+", ref):
            raise ValueError("CosIng ingredient has invalid reference")
        matches[ref] = {"inci_name": names[0], "ref_no": ref, "url": f"{COSING_ROOT}/details/{ref}"}
    if len(matches) > 1:
        return None
    return next(iter(matches.values()), None)


def search_records(must: list[dict[str, Any]], size: int = 100) -> list[dict[str, Any]]:
    config = search_config()
    response = httpx.post(
        config["euSearchApiUrl"],
        params={"apiKey": config["euSearchApiKey"], "text": "*", "pageSize": size, "pageNumber": 1},
        files={"query": ("query.json", json.dumps({"bool": {"must": must}}), "application/json")},
        timeout=30,
    )
    response.raise_for_status()
    payload = response.json()
    if not isinstance(payload.get("results"), list):
        raise ValueError("CosIng search response has no results array")
    return [row.get("metadata", {}) for row in payload["results"]]


def strip_parenthetical(name: str) -> str:
    return " ".join(re.sub(r"\s*\([A-Za-z][A-Za-z\s.'-]*\)\s*", " ", name).split())


def metadata_values(metadata: dict[str, Any], key: str) -> list[str]:
    value = metadata.get(key)
    if value is None:
        return []
    if not isinstance(value, list) or any(not isinstance(item, str) for item in value):
        raise ValueError(f"invalid CosIng {key}")
    return [item.strip() for item in value if item.strip()]


def lookup_exact(name: str) -> dict[str, str] | None:
    for query_name in dict.fromkeys([name.strip(), strip_parenthetical(name)]):
        if not query_name:
            continue
        escaped = re.sub(r'([+\-=!(){}\[\]^"~*?:\\/|&<>])', r"\\\1", query_name)
        records = search_records(
            [{"text": {"query": escaped, "fields": ["inciName.exact"], "defaultOperator": "AND"}}]
        )
        matches = [
            row
            for row in records
            if record_status(row) != "inactive"
            and len(metadata_values(row, "inciName")) == 1
            and metadata_values(row, "inciName")[0].casefold() == query_name.casefold()
        ]
        ingredients = preferred([row for row in matches if row.get("itemType") == ["ingredient"]])
        substances = preferred([row for row in matches if "substance" in metadata_values(row, "itemType")])
        choices = ingredients or substances
        unique = {
            metadata_values(row, "substanceId")[0]: row
            for row in choices
            if len(metadata_values(row, "substanceId")) == 1
        }
        if len(unique) > 1:
            return None
        if not unique:
            continue
        ref = next(iter(unique))
        if not re.fullmatch(r"[0-9]+", ref):
            raise ValueError("invalid CosIng reference")
        if ingredients:
            result = parse_exact_match(
                {"results": [{"metadata": row} for row in ingredients]}, query_name
            )
            if result is None:
                return None
            canonical = result["inci_name"]
        else:
            record = lookup_reference(ref)
            ref, canonical = record["substanceId"], record["inciName"]
            result = {"inci_name": canonical, "ref_no": ref, "url": f"{COSING_ROOT}/details/{ref}"}
        if canonical.strip().casefold() != name.strip().casefold():
            result["query_name"] = name.strip()
        return result
    return None


def cached_lookup(name: str) -> dict[str, str] | None:
    cached = db.cached_cosing(name)
    if cached is not None:
        result = cached.get("result")
        if result is None:
            return None
        url = urlsplit(result["url"])
        if (
            url.scheme != "https"
            or url.netloc != "ec.europa.eu"
            or result["url"] != f"{COSING_ROOT}/details/{result['ref_no']}"
            or not re.fullmatch(r"[0-9]+", result["ref_no"])
        ):
            raise ValueError("cached CosIng source is not official")
        if (
            result.get("query_name", result["inci_name"]).strip().casefold()
            != name.strip().casefold()
        ):
            raise ValueError("cached CosIng name is not exact")
        return result
    result = lookup_exact(name)
    db.cache_cosing(name, result)
    return result


def lookup_reference(ref: str) -> dict[str, Any]:
    if not re.fullmatch(r"[0-9]+", ref):
        raise ValueError("invalid CosIng reference")
    records = search_records([{"term": {"substanceId": ref}}], 10)
    eligible = [
        row
        for row in records
        if row.get("substanceId") == [ref] and record_status(row) != "inactive"
    ]
    ingredients = preferred([row for row in eligible if row.get("itemType") == ["ingredient"]])
    if not ingredients:
        substances = preferred([row for row in eligible if "substance" in metadata_values(row, "itemType")])
        if len(substances) != 1:
            raise ValueError("active CosIng ingredient not found uniquely")
        substance = substances[0]
        linked = list(
            dict.fromkeys(
                value.strip()
                for value in metadata_values(substance, "identifiedIngredient")
                if isinstance(value, str) and re.fullmatch(r"[0-9]+", value.strip())
            )
        )
        if len(linked) != 1 or linked[0] == ref:
            raise ValueError("active CosIng ingredient not found uniquely")
        linked_records = preferred(
            [
                row
                for row in search_records([{"term": {"substanceId": linked[0]}}], 10)
                if row.get("substanceId") == [linked[0]]
                and row.get("itemType") == ["ingredient"]
                and record_status(row) != "inactive"
            ]
        )
        if len(linked_records) != 1:
            raise ValueError("active CosIng ingredient not found uniquely")
        record = ingredient_record(linked[0], linked_records[0])
        record["resolvedFromSubstanceRef"] = ref
        aliases = [
            value
            for key in (
                "inciName",
                "innName",
                "phEurName",
                "inciUsaName",
                "nameOfCommonIngredientsGlossary",
            )
            for value in metadata_values(substance, key)
            if isinstance(value, str) and value.strip()
        ]
        record["otherNames"] = list(dict.fromkeys(record["otherNames"] + aliases))
        return record
    if len(ingredients) != 1:
        raise ValueError("active CosIng ingredient not found uniquely")
    return ingredient_record(ref, ingredients[0])


def ingredient_record(ref: str, metadata: dict[str, Any]) -> dict[str, Any]:
    def values(key: str) -> list[str]:
        return metadata_values(metadata, key)

    names = values("inciName")
    if len(names) != 1:
        raise ValueError("invalid CosIng INCI name")
    substances, annex_entries = ingredient_annex_entries(metadata)
    cas_numbers = values("casNo") or list(dict.fromkeys(
        cas for substance in substances for cas in metadata_values(substance, "casNo")
    ))
    return {
        "substanceId": ref,
        "inciName": names[0],
        "casNo": " / ".join(cas_numbers) or None,
        "annexEntries": annex_entries,
        "ecNo": " / ".join(values("ecNo")) or None,
        "functionName": list(dict.fromkeys(values("functionName"))),
        "otherNames": list(
            dict.fromkeys(
                name
                for key in ("inciUsaName", "innName", "phEurName", "chemicalName")
                for name in values(key)
            )
        ),
    }


def ingredient_annex_entries(
    metadata: dict[str, Any],
) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    restriction = metadata.get("cosmeticRestriction", "")
    if isinstance(restriction, list):
        restriction = "\n".join(restriction)
    if not isinstance(restriction, str):
        raise ValueError("invalid CosIng cosmeticRestriction")
    references = list(dict.fromkeys(re.findall(r"\b(II|III|IV|V|VI)/([0-9]+[a-z]?)\b", restriction)))
    linked = list(dict.fromkeys(metadata_values(metadata, "identifiedIngredient")))
    if any(not re.fullmatch(r"[0-9]+", ref) for ref in linked):
        raise ValueError("invalid CosIng annex reference")
    records = search_records(
        [{"terms": {"substanceId": linked}}], max(100, len(linked))
    ) if linked else []
    substances = [
        row for row in records
        if "substance" in metadata_values(row, "itemType")
        and any(ref in linked for ref in metadata_values(row, "substanceId"))
        and record_status(row) != "inactive"
    ]

    def clean_values(row: dict[str, Any], key: str) -> list[str]:
        return [value for value in metadata_values(row, key) if value.casefold() != "<empty>"]

    entries = []
    for annex, reference in references:
        matches = [
            row for row in substances
            if annex in clean_values(row, "annexNo") and reference in clean_values(row, "refNo")
        ]

        def detail(keys: tuple[str, ...]) -> str | None:
            return "\n".join(dict.fromkeys(
                value for row in matches for key in keys for value in clean_values(row, key)
            )) or None

        entries.append({
            "annex": annex,
            "referenceNo": reference,
            "maxConcentration": detail(("maximumConcentration",)),
            "productTypes": detail(("productTypeBodyParts",)),
            "conditions": detail(("wordingOfConditions", "other", "otherRestrictions")),
        })
    return substances, entries
