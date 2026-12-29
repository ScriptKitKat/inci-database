from io import BytesIO

import httpx
import pytest
from PIL import Image
from typer.testing import CliRunner

from submission_pipeline import db, image_backfill, obf
from submission_pipeline.cli import app

P1 = "11111111-1111-4111-8111-111111111111"
P2 = "22222222-2222-4222-8222-222222222222"
P3 = "33333333-3333-4333-8333-333333333333"


def png_bytes() -> bytes:
    output = BytesIO()
    Image.new("RGBA", (40, 40), (255, 0, 0, 128)).save(output, format="PNG")
    return output.getvalue()


def product(pid, name, brand="CeraVe", barcode=None):
    return {"id": pid, "name": name, "barcode": barcode, "brands": {"name": brand}}


class FakeObf(obf.OpenBeautyFacts):
    def __init__(self, handler):
        super().__init__(httpx.Client(transport=httpx.MockTransport(handler)))


@pytest.fixture(autouse=True)
def no_throttle(monkeypatch):
    monkeypatch.setattr(obf.time, "sleep", lambda seconds: None)


def test_barcode_lookup_uses_product_endpoint_and_user_agent():
    requests = []

    def handler(request):
        requests.append(request)
        return httpx.Response(200, json={"status": 1, "product": {
            "code": "3337875597197", "product_name": "Hydrating Cleanser", "brands": "CeraVe",
            "image_front_url": "https://images.openbeautyfacts.org/front.jpg",
        }})

    client = FakeObf(handler)
    match = client.find_image("CeraVe", "Hydrating Cleanser", "3337875597197")
    assert match is not None and match.source == "barcode"
    assert requests[0].url.path == "/api/v2/product/3337875597197.json"
    assert requests[0].headers["User-Agent"] == "GlowlyImageBackfill/1.0"


def test_missing_barcode_falls_back_to_name_search():
    requests = []

    def handler(request):
        requests.append(request)
        if request.url.path.startswith("/api/v2/product/"):
            return httpx.Response(404, json={"status": 0})
        return httpx.Response(200, json={"products": [{
            "code": "1", "product_name": "Hydrating Cleanser", "brands": "CeraVe",
            "image_front_url": "https://images.openbeautyfacts.org/front.jpg",
        }]})

    match = FakeObf(handler).find_image("CeraVe", "Hydrating Cleanser", "3337875597197")
    assert match is not None and match.source == "search"
    search = requests[-1]
    assert search.url.path == "/cgi/search.pl"
    assert search.url.params["search_terms"] == "CeraVe Hydrating Cleanser"
    assert search.url.params["page_size"] == "10"
    assert search.url.params["json"] == "1"


def test_product_without_barcode_searches_by_name_only():
    requests = []

    def handler(request):
        requests.append(request)
        return httpx.Response(200, json={"products": []})

    assert FakeObf(handler).find_image("CeraVe", "Hydrating Cleanser", None) is None
    assert [request.url.path for request in requests] == ["/cgi/search.pl"]


def test_strict_matching_accepts_strong_match_and_rejects_wrong_brand_or_variant():
    strong = {"code": "1", "product_name": "Hydrating Cleanser", "brands": "CeraVe, L'Oreal",
              "image_front_url": "https://images.openbeautyfacts.org/a.jpg"}
    wrong_brand = dict(strong, brands="La Roche-Posay")
    variant = dict(strong, product_name="Foaming Facial Cleanser for Normal to Oily Skin")
    no_image = {"code": "4", "product_name": "Hydrating Cleanser", "brands": "CeraVe"}
    assert obf.best_match("CeraVe", "Hydrating Cleanser", [strong], "search") is not None
    assert obf.best_match("CeraVe", "Hydrating Cleanser", [wrong_brand], "search") is None
    assert obf.best_match("CeraVe", "Hydrating Cleanser", [variant], "search") is None
    assert obf.best_match("CeraVe", "Hydrating Cleanser", [no_image], "search") is None


def test_ambiguous_candidates_are_rejected():
    first = {"code": "1", "product_name": "Hydrating Cleanser", "brands": "CeraVe",
             "image_front_url": "https://images.openbeautyfacts.org/a.jpg"}
    second = dict(first, code="2", product_name="Cleanser Hydrating")
    assert obf.best_match("CeraVe", "Hydrating Cleanser", [first, second], "search") is None


def test_image_preference_order():
    candidate = {
        "image_front_url": "https://images.openbeautyfacts.org/front.jpg",
        "image_url": "https://images.openbeautyfacts.org/main.jpg",
        "image_front_small_url": "https://images.openbeautyfacts.org/small.jpg",
    }
    assert obf.image_url(candidate) == "https://images.openbeautyfacts.org/front.jpg"
    candidate["image_front_url"] = ""
    assert obf.image_url(candidate) == "https://images.openbeautyfacts.org/main.jpg"
    candidate["image_url"] = None
    assert obf.image_url(candidate) == "https://images.openbeautyfacts.org/small.jpg"


def test_to_jpeg_converts_png_to_jpeg_under_limit():
    data = image_backfill.to_jpeg(png_bytes())
    assert data.startswith(b"\xff\xd8")
    assert len(data) <= image_backfill.MAX_IMAGE_BYTES
    with pytest.raises(ValueError):
        image_backfill.to_jpeg(b"not an image")


class Store:
    def __init__(self, products, front=()):
        self.products = products
        self.front = set(front)
        self.uploads = []
        self.inserts = []

    def install(self, monkeypatch):
        monkeypatch.setattr(db, "products_missing_front_image", lambda: [
            p for p in self.products if p["id"] not in self.front
        ])
        monkeypatch.setattr(db, "has_front_image", lambda pid: pid in self.front)
        monkeypatch.setattr(db, "upload_front_image", lambda pid, image: self.uploads.append((pid, image)))

        def insert(pid):
            if pid in self.front:
                return False
            self.front.add(pid)
            self.inserts.append(pid)
            return True

        monkeypatch.setattr(db, "insert_front_image", insert)


def search_handler(fail_ids=()):
    def handler(request):
        if request.url.host == "images.openbeautyfacts.org":
            return httpx.Response(200, content=png_bytes())
        terms = request.url.params.get("search_terms", "")
        if "Broken" in terms:
            raise httpx.ConnectError("offline", request=request)
        if "Missing" in terms:
            return httpx.Response(503)
        if "Unknown" in terms:
            return httpx.Response(200, json={"products": []})
        name = terms.replace("CeraVe ", "")
        return httpx.Response(200, json={"products": [{
            "code": "1", "product_name": name, "brands": "CeraVe",
            "image_front_url": "https://images.openbeautyfacts.org/front.jpg",
        }]})
    return handler


def test_dry_run_writes_preview_without_uploads_or_inserts(monkeypatch, tmp_path):
    store = Store([product(P1, "Hydrating Cleanser"), product(P2, "Unknown Serum")])
    store.install(monkeypatch)
    preview = tmp_path / "preview.html"
    monkeypatch.setattr("submission_pipeline.cli.OpenBeautyFacts", lambda: FakeObf(search_handler()))
    result = CliRunner().invoke(app, ["backfill-images", "--dry-run", "--preview-html", str(preview)])
    assert result.exit_code == 0, result.output
    assert store.uploads == [] and store.inserts == []
    page = preview.read_text()
    assert P1 in page and P2 in page
    assert "data:image/jpeg;base64," in page
    assert "Hydrating Cleanser" in page
    assert "Unmatched products (1)" in page
    assert "'uploaded': 0" in result.output


def test_live_run_uploads_jpeg_and_inserts_row_skipping_existing(monkeypatch):
    store = Store(
        [product(P1, "Hydrating Cleanser"), product(P2, "Moisturising Cream")],
        front=[P2],
    )
    store.install(monkeypatch)
    counters = image_backfill.run(FakeObf(search_handler()), False, None, None, None, set())
    assert counters["uploaded"] == 1
    assert store.inserts == [P1]
    assert len(store.uploads) == 1
    pid, image = store.uploads[0]
    assert pid == P1 and image.startswith(b"\xff\xd8")


def test_live_run_rechecks_front_image_before_writing(monkeypatch):
    store = Store([product(P1, "Hydrating Cleanser")])
    store.install(monkeypatch)
    monkeypatch.setattr(db, "has_front_image", lambda pid: True)
    counters = image_backfill.run(FakeObf(search_handler()), False, None, None, None, set())
    assert counters["skipped"] == 1
    assert store.uploads == [] and store.inserts == []


def test_one_failed_lookup_does_not_abort_batch(monkeypatch):
    store = Store([
        product(P1, "Broken Lotion"),
        product(P2, "Missing Cream"),
        product(P3, "Hydrating Cleanser"),
    ])
    store.install(monkeypatch)
    counters = image_backfill.run(FakeObf(search_handler()), False, None, None, None, set())
    assert counters["failed"] == 2
    assert counters["uploaded"] == 1
    assert store.inserts == [P3]


def test_limit_skip_and_only_ids(monkeypatch):
    store = Store([
        product(P1, "Hydrating Cleanser"),
        product(P2, "Moisturising Cream"),
        product(P3, "Foaming Cleanser"),
    ])
    store.install(monkeypatch)
    counters = image_backfill.run(FakeObf(search_handler()), True, None, 1, None, set())
    assert counters["checked"] == 1
    counters = image_backfill.run(FakeObf(search_handler()), False, None, None, {P2, P3}, {P3})
    assert counters["uploaded"] == 1
    assert store.inserts == [P2]


def test_storage_upload_targets_product_path_and_tolerates_existing_object(monkeypatch):
    calls = []

    class Bucket:
        def upload(self, path, data, options):
            calls.append((path, options))
            error = Exception("Duplicate")
            error.status = 409
            raise error

    class Storage:
        def from_(self, bucket):
            assert bucket == "product-images"
            return Bucket()

    class Client:
        storage = Storage()

    monkeypatch.setattr(db, "client", lambda: Client())
    db.upload_front_image(P1, b"\xff\xd8")
    assert calls == [(f"{P1}/0.jpg", {"content-type": "image/jpeg", "upsert": "false"})]
