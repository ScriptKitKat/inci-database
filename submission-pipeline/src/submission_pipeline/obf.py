import re
import time
import unicodedata
from dataclasses import dataclass
from typing import Any
from urllib.parse import quote

import httpx

OBF_ROOT = "https://world.openbeautyfacts.org"
USER_AGENT = "GlowlyImageBackfill/1.0"
FIELDS = "code,product_name,brands,image_front_url,image_front_small_url,image_url"
IMAGE_FIELDS = ("image_front_url", "image_url", "image_front_small_url")
REQUEST_INTERVAL_SECONDS = 1.0
TIMEOUT_SECONDS = 20
MIN_NAME_COVERAGE = 0.75
MIN_CANDIDATE_COVERAGE = 0.75
AMBIGUITY_MARGIN = 0.05
STOP_WORDS = {"the", "and", "with", "for", "of", "a", "an"}


class OpenBeautyFactsError(Exception):
    pass


@dataclass(frozen=True)
class ImageMatch:
    code: str
    product_name: str
    brands: str
    image_url: str
    score: float
    source: str


def normalize(text: str | None) -> str:
    value = unicodedata.normalize("NFKD", text or "")
    value = "".join(char for char in value if not unicodedata.combining(char))
    return " ".join(re.sub(r"[^a-z0-9]+", " ", value.lower()).split())


def tokens(text: str | None) -> set[str]:
    return {token for token in normalize(text).split() if token not in STOP_WORDS}


def image_url(candidate: dict[str, Any]) -> str | None:
    for field in IMAGE_FIELDS:
        value = candidate.get(field)
        if isinstance(value, str) and value.startswith("https://"):
            return value
    return None


def brand_matches(brand: str, candidate_brands: str | None) -> bool:
    wanted = tokens(brand)
    return bool(wanted) and wanted <= tokens(candidate_brands)


def name_score(product_name: str, brand: str, candidate_name: str | None) -> float | None:
    brand_tokens = tokens(brand)
    wanted = tokens(product_name) - brand_tokens or tokens(product_name)
    found = tokens(candidate_name) - brand_tokens
    if not wanted or not found:
        return None
    shared = len(wanted & found)
    coverage = shared / len(wanted)
    candidate_coverage = shared / len(found)
    if coverage < MIN_NAME_COVERAGE or candidate_coverage < MIN_CANDIDATE_COVERAGE:
        return None
    return round((coverage + candidate_coverage) / 2, 3)


def score_candidate(brand: str, product_name: str, candidate: dict[str, Any]) -> float | None:
    if not image_url(candidate) or not brand_matches(brand, candidate.get("brands")):
        return None
    return name_score(product_name, brand, candidate.get("product_name"))


def best_match(
    brand: str, product_name: str, candidates: list[dict[str, Any]], source: str
) -> ImageMatch | None:
    scored = sorted(
        (
            (score, candidate)
            for candidate in candidates
            if (score := score_candidate(brand, product_name, candidate)) is not None
        ),
        key=lambda item: item[0],
        reverse=True,
    )
    if not scored:
        return None
    score, candidate = scored[0]
    if len(scored) > 1:
        runner_score, runner = scored[1]
        if (
            score - runner_score < AMBIGUITY_MARGIN
            and normalize(runner.get("product_name")) != normalize(candidate.get("product_name"))
        ):
            return None
    return ImageMatch(
        code=str(candidate.get("code") or ""),
        product_name=str(candidate.get("product_name") or ""),
        brands=str(candidate.get("brands") or ""),
        image_url=image_url(candidate) or "",
        score=score,
        source=source,
    )


def barcode_digits(barcode: str | None) -> str | None:
    digits = re.sub(r"\D", "", barcode or "")
    return digits if 8 <= len(digits) <= 14 else None


class OpenBeautyFacts:
    def __init__(self, client: httpx.Client | None = None) -> None:
        self.client = client or httpx.Client(
            headers={"User-Agent": USER_AGENT}, timeout=TIMEOUT_SECONDS, follow_redirects=True
        )
        self.last_request = 0.0

    def close(self) -> None:
        self.client.close()

    def _get(self, url: str, params: dict[str, str] | None = None) -> httpx.Response:
        wait = REQUEST_INTERVAL_SECONDS - (time.monotonic() - self.last_request)
        if wait > 0:
            time.sleep(wait)
        try:
            return self.client.get(url, params=params, headers={"User-Agent": USER_AGENT})
        except httpx.HTTPError as error:
            raise OpenBeautyFactsError(str(error)) from error
        finally:
            self.last_request = time.monotonic()

    def _json(self, response: httpx.Response) -> dict[str, Any]:
        if response.status_code != 200:
            raise OpenBeautyFactsError(f"Open Beauty Facts returned {response.status_code}")
        try:
            data = response.json()
        except ValueError as error:
            raise OpenBeautyFactsError("Open Beauty Facts returned invalid JSON") from error
        return data if isinstance(data, dict) else {}

    def lookup_barcode(self, code: str) -> dict[str, Any] | None:
        response = self._get(f"{OBF_ROOT}/api/v2/product/{quote(code)}.json", {"fields": FIELDS})
        if response.status_code == 404:
            return None
        data = self._json(response)
        product = data.get("product")
        if data.get("status") in (0, "failure") or not isinstance(product, dict):
            return None
        return product

    def search(self, brand: str, product_name: str) -> list[dict[str, Any]]:
        response = self._get(
            f"{OBF_ROOT}/cgi/search.pl",
            {
                "search_terms": f"{brand} {product_name}".strip(),
                "search_simple": "1",
                "action": "process",
                "json": "1",
                "page_size": "10",
                "fields": FIELDS,
            },
        )
        products = self._json(response).get("products")
        return [product for product in products if isinstance(product, dict)] if isinstance(products, list) else []

    def find_image(self, brand: str, product_name: str, barcode: str | None) -> ImageMatch | None:
        code = barcode_digits(barcode)
        if code:
            product = self.lookup_barcode(code)
            if product is not None:
                return best_match(brand, product_name, [product], "barcode")
        return best_match(brand, product_name, self.search(brand, product_name), "search")

    def download_image(self, url: str, max_bytes: int) -> bytes:
        response = self._get(url)
        if response.status_code != 200:
            raise OpenBeautyFactsError(f"image download returned {response.status_code}")
        if len(response.content) > max_bytes:
            raise OpenBeautyFactsError("image download is too large")
        return response.content
