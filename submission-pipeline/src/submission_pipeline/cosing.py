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


def parse_exact_match(payload: dict[str, Any], name: str) -> dict[str, str] | None:
    if not isinstance(payload.get("results"), list):
        raise ValueError("CosIng search response has no results array")
    matches = {}
    for row in payload["results"]:
        metadata = row.get("metadata", {})
        if not isinstance(metadata.get("itemType"), list) or not isinstance(metadata.get("status"), list):
            raise ValueError("CosIng ingredient metadata changed")
        if metadata.get("itemType") != ["ingredient"] or metadata.get("status") != ["Active"]:
            continue
        names = metadata.get("inciName", [])
        refs = metadata.get("substanceId", [])
        if not isinstance(names, list) or not isinstance(refs, list) or len(names) != 1 or len(refs) != 1:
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


def lookup_exact(name: str) -> dict[str, str] | None:
    config = search_config()
    query_name = re.sub(r'([+\-=!(){}\[\]^"~*?:\\/|&<>])', r"\\\1", name)
    query = {"bool": {"must": [
        {"text": {"query": query_name, "fields": ["inciName.exact"], "defaultOperator": "AND"}},
        {"term": {"itemType": "ingredient"}},
        {"term": {"status": "Active"}},
    ]}}
    response = httpx.post(
        config["euSearchApiUrl"],
        params={"apiKey": config["euSearchApiKey"], "text": "*", "pageSize": 100, "pageNumber": 1},
        files={"query": ("query.json", json.dumps(query), "application/json")},
        timeout=30,
    )
    response.raise_for_status()
    return parse_exact_match(response.json(), name)


def cached_lookup(name: str) -> dict[str, str] | None:
    cached = db.cached_cosing(name)
    if cached is not None:
        result = cached.get("result")
        if result is None:
            return None
        url = urlsplit(result["url"])
        if (url.scheme != "https" or url.netloc != "ec.europa.eu"
                or result["url"] != f"{COSING_ROOT}/details/{result['ref_no']}"
                or not re.fullmatch(r"[0-9]+", result["ref_no"])):
            raise ValueError("cached CosIng source is not official")
        if result["inci_name"].strip().casefold() != name.strip().casefold():
            raise ValueError("cached CosIng name is not exact")
        return result
    result = lookup_exact(name)
    db.cache_cosing(name, result)
    return result
