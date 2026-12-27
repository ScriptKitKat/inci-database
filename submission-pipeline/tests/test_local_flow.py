import base64
import json
import os
import subprocess
import time
import uuid
from pathlib import Path
from urllib.parse import urlsplit

import httpx
import pytest
from postgrest.exceptions import APIError
from supabase import create_client

from submission_pipeline import config, cosing, db, llm
from submission_pipeline.stages import drafts, intake, purge, verify

pytestmark = pytest.mark.skipif(
    os.environ.get("GLOWLY_LOCAL_TESTS") != "1", reason="requires freshly reset local Supabase"
)
ROOT = Path(__file__).resolve().parents[2]
JPEG = base64.b64decode(
    "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAP//////////////////////////////////////////////"
    "////////////////////////////////////////2wBDAf//////////////////////////////"
    "////////////////////////////////////////////////////wAARCAABAAEDASIAAhEBAxEB"
    "/8QAFQABAQAAAAAAAAAAAAAAAAAAAAf/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIQAxAA"
    "AAH/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/9oACAEBAAEFAH//xAAUEQEAAAAAAAAAAAAAAAAAAAAA"
    "/9oACAEDAQE/AH//xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oACAECAQE/AH//xAAUEAEAAAAAAAAA"
    "AAAAAAAAAAAA/9oACAEBAAY/AH//xAAUEAEAAAAAAAAAAAAAAAAAAAAA/9oACAEBAAE/AH//2gAM"
    "AwEAAgADAAAAEP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQMBAT8Qf//EABQRAQAAAAAAAAAA"
    "AAAAAAAAAAD/2gAIAQIBAT8Qf//EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAT8Qf//Z"
)


def local_sql(sql):
    result = subprocess.run([
        "docker", "exec", "supabase_db_inci-database", "psql", "-U", "postgres", "-d", "postgres",
        "-v", "ON_ERROR_STOP=1", "-c", sql,
    ], check=True, capture_output=True, text=True)
    return result.stdout


def wait_for_local_api(status):
    deadline = time.monotonic() + 30
    headers = {"apikey": status["SERVICE_ROLE_KEY"], "Authorization": "Bearer " + status["SERVICE_ROLE_KEY"]}
    while True:
        try:
            for path in ["/auth/v1/health", "/rest/v1/"]:
                response = httpx.get(status["API_URL"] + path, headers=headers, timeout=2)
                response.raise_for_status()
            return
        except httpx.HTTPError:
            if time.monotonic() >= deadline:
                raise
            time.sleep(0.5)


@pytest.fixture
def local_clients(monkeypatch):
    send = httpx.Client.send

    def send_local(client, request, *args, **kwargs):
        if request.url.host not in {"127.0.0.1", "localhost"}:
            pytest.fail(f"local flow attempted external request to {request.url.host}")
        return send(client, request, *args, **kwargs)

    monkeypatch.setattr(httpx.Client, "send", send_local)
    monkeypatch.setenv("WEB_VERIFICATION_ENABLED", "false")
    monkeypatch.setenv("PHOTO_VERIFICATION_ENABLED", "false")
    monkeypatch.setenv("ANTHROPIC_API_KEY", "")
    glycerin = {
        "inciName": ["GLYCERIN"], "substanceId": ["34040"], "itemType": ["ingredient"],
        "status": ["Active"], "casNo": ["56-81-5"], "ecNo": ["200-289-5"],
        "functionName": ["HUMECTANT"],
    }

    def cosing_records(must, size=100):
        query = must[0]
        if query.get("term", {}).get("substanceId") == "34040":
            return [glycerin]
        if query.get("text", {}).get("query", "").strip().casefold() == "glycerin":
            return [glycerin]
        return []

    monkeypatch.setattr(cosing, "search_records", cosing_records)
    result = subprocess.run(
        ["supabase", "status", "-o", "json"], cwd=ROOT, check=True, capture_output=True, text=True
    )
    status = json.loads(result.stdout)
    url = status["API_URL"]
    assert urlsplit(url).hostname in {"127.0.0.1", "localhost"}
    assert urlsplit(status["DB_URL"]).hostname in {"127.0.0.1", "localhost"}
    monkeypatch.setenv("SUPABASE_URL", url)
    monkeypatch.setenv("SUPABASE_SERVICE_ROLE_KEY", status["SERVICE_ROLE_KEY"])
    wait_for_local_api(status)
    config.settings.cache_clear()
    db.client.cache_clear()
    service = db.client()
    email = f"glowly-{uuid.uuid4()}@example.test"
    password = f"Glowly-{uuid.uuid4()}"
    user = service.auth.admin.create_user({
        "email": email, "password": password, "email_confirm": True,
        "app_metadata": {"glowly_curator": True},
    }).user
    curator = create_client(url, status["ANON_KEY"])
    curator.auth.sign_in_with_password({"email": email, "password": password})
    yield service, curator, user.id, status
    service.auth.admin.delete_user(user.id)
    db.client.cache_clear()


def test_local_submission_verification_and_review(local_clients, monkeypatch):
    service, curator, user_id, status = local_clients
    brand = f"E2E {uuid.uuid4()}"
    request_id = str(uuid.uuid4())
    paths = [f"{user_id}/{request_id}/{kind}.jpg" for kind in ["front", "label"]]
    for path in paths:
        curator.storage.from_("product-submission-photos").upload(path, JPEG, {"content-type": "image/jpeg"})
    submission_id = curator.rpc("submit_submission", {
        "p_brand_name": brand, "p_product_name": "Test cream", "p_raw_ingredient_text": "May contain: Glycerin",
        "p_photos": [{"storage_path": path, "sort_order": i} for i, path in enumerate(paths)],
    }).execute().data
    product_id = None
    ingredient_id = None
    public_paths = [f"{submission_id}/{i}.jpg" for i in range(2)]
    try:
        assert intake.run()["ready"] == 1
        submission = service.table("submissions").select("*").eq("id", submission_id).single().execute().data
        assert submission["status"] == "ready"
        assert submission["check_status"] == "flagged"
        assert submission["checked_at"] is not None
        assert submission["flags_acknowledged_at"] is None
        assert any(flag["code"] == "too_few_tokens" and flag["severity"] == "high" for flag in submission["check_flags"])
        token = service.table("submission_tokens").select("*").eq("submission_id", submission_id).single().execute().data
        assert token["resolution"] == "new"
        assert token["evidence"]["cosing_record"]["substanceId"] == "34040"
        assert service.table("ingredients").select("id").ilike("inci_name", "Glycerin").execute().data == []
        copy_plan = curator.rpc("prepare_submission_photos", {"p_id": submission_id}).execute().data
        assert [item["destination_path"] for item in copy_plan] == public_paths
        with pytest.raises(APIError, match="Acknowledge submission flags before approval"):
            curator.rpc("approve_submission", {
                "p_id": submission_id, "p_tokens": [{"position": 0, "resolution": "new"}],
            }).execute()
        curator.rpc("acknowledge_submission_flags", {"p_id": submission_id}).execute()
        acknowledgement = service.table("submissions").select("flags_acknowledged_at,flags_acknowledged_by").eq("id", submission_id).single().execute().data
        assert acknowledgement["flags_acknowledged_at"] is not None
        assert acknowledgement["flags_acknowledged_by"] == user_id
        product_id = curator.rpc("approve_submission", {
            "p_id": submission_id, "p_tokens": [{"position": 0, "resolution": "new"}],
        }).execute().data
        ingredient = service.table("ingredients").select("*").eq("inci_name", "Glycerin").single().execute().data
        ingredient_id = ingredient["id"]
        assert ingredient["verified_at"] is None
        assert ingredient["origin_submission_id"] == submission_id
        assert service.table("product_ingredients").select("is_optional").eq("ingredient_id", ingredient_id).single().execute().data["is_optional"] is True
        assert service.table("ingredient_profiles").select("*").eq("ingredient_id", ingredient_id).execute().data == []
        assert len(service.table("product_images").select("*").eq("product_id", product_id).execute().data) == 2
        assert verify.run()["verified"] == 1
        ingredient = service.table("ingredients").select("*").eq("id", ingredient_id).single().execute().data
        assert ingredient["inci_name"] == "Glycerin"
        assert ingredient["cosing_ref_no"] == "34040"
        assert ingredient["verified_at"] is not None
        assert ingredient["verified_by"] is None
        proposal = [{"kind": "profile", "rating": "unrated", "summary": "Humectant", "source_url": f"https://ec.europa.eu/growth/tools-databases/cosing/details/{ingredient['cosing_ref_no']}"}]
        monkeypatch.setattr(llm, "propose_details", lambda *args: proposal)
        assert drafts.run(ingredient_ids=[ingredient_id])["drafted"] == 1
        draft = service.table("ingredient_drafts").select("*").eq("ingredient_id", ingredient_id).single().execute().data
        assert draft["created_by"] is None
        assert draft["status"] == "pending"
        curator.rpc("publish_ingredient_draft", {"p_id": draft["id"]}).execute()
        profile = service.table("ingredient_profiles").select("*").eq("ingredient_id", ingredient_id).single().execute().data
        assert profile["rating"] == "unrated"
        assert profile["summary"] == "Humectant"
        assert profile["reviewed_by"] == user_id
        public_image = httpx.get(status["API_URL"] + "/storage/v1/object/public/product-images/" + public_paths[0])
        public_image.raise_for_status()
        assert public_image.content == JPEG
    finally:
        service.storage.from_("product-submission-photos").remove(paths)
        if public_paths:
            service.storage.from_("product-images").remove(public_paths)
        if product_id:
            local_sql(f"DELETE FROM products WHERE id='{uuid.UUID(product_id)}';")
        if ingredient_id:
            local_sql(f"DELETE FROM ingredients WHERE id='{uuid.UUID(ingredient_id)}';")
        local_sql(f"DELETE FROM submissions WHERE id='{uuid.UUID(submission_id)}';")
        local_sql(f"DELETE FROM brands WHERE name='{brand}';")


def test_local_clean_submission_auto_approves_catalog_and_cosing_matches(local_clients):
    service, curator, user_id, status = local_clients
    assert config.settings().web_verification_enabled is False
    assert config.settings().photo_verification_enabled is False
    assert config.settings().anthropic_api_key == ""
    suffix = uuid.uuid4().hex
    brand = f"Auto {suffix}"
    names = [f"Local Base {suffix}", f"Local Emollient {suffix}"]
    alias = f"Local Softener {suffix}"
    ingredient_ids = []
    submission_id = None
    try:
        for name in names:
            ingredient_ids.append(curator.rpc("create_ingredient", {"p_inci_name": name}).execute().data)
        curator.rpc("add_ingredient_alias", {"p_ingredient_id": ingredient_ids[1], "p_alias": alias}).execute()
        submission_id = curator.rpc("submit_submission", {
            "p_brand_name": brand, "p_product_name": "Auto cream",
            "p_raw_ingredient_text": f"{names[0]}, {alias}, Glycerin",
        }).execute().data
        assert intake.run() == {"ready": 1, "failed": 0, "duplicate_suggestions": 0}
        submission = service.table("submissions").select("*").eq("id", submission_id).single().execute().data
        assert submission["status"] == "approved"
        assert submission["check_status"] == "clean"
        assert submission["check_flags"] == []
        assert submission["checked_at"] is not None
        assert submission["flags_acknowledged_at"] is None
        assert submission["reviewed_by"] is None
        tokens = service.table("submission_tokens").select("*").eq("submission_id", submission_id).order("position").execute().data
        assert [token["resolution"] for token in tokens] == ["matched"] * 3
        assert [token["suggestion_source"] for token in tokens[:2]] == ["exact", "alias"]
        assert [token["ingredient_id"] for token in tokens[:2]] == ingredient_ids
        ingredient_ids.append(tokens[2]["ingredient_id"])
        ingredient = service.table("ingredients").select("*").eq("id", ingredient_ids[2]).single().execute().data
        assert ingredient["inci_name"] == "GLYCERIN"
        assert ingredient["cosing_ref_no"] == "34040"
        assert ingredient["cas_no"] == "56-81-5"
        assert ingredient["verified_at"] is not None
        assert ingredient["verified_by"] is None
        assert ingredient["origin_submission_id"] == submission_id
        sources = service.table("ingredient_sources").select("sources(url)").eq("ingredient_id", ingredient["id"]).eq("supports", "existence").execute().data
        assert {source["sources"]["url"] for source in sources} == {f"{cosing.COSING_ROOT}/details/34040"}
        formula = service.table("product_formulas").select("*").eq("submission_id", submission_id).single().execute().data
        assert formula["product_id"] == submission["product_id"]
        assert formula["is_current"] is True
        items = service.table("product_ingredients").select("ingredient_id,position").eq("formula_id", formula["id"]).order("position").execute().data
        assert [item["ingredient_id"] for item in items] == ingredient_ids
        audit = service.table("audit_log").select("after,actor").eq("entity_id", submission_id).eq("action", "auto_approved").execute().data
        assert len(audit) == 1
        assert audit[0]["after"]["product_id"] == submission["product_id"]
        assert audit[0]["actor"] is None
    finally:
        if submission_id:
            submission = service.table("submissions").select("product_id").eq("id", submission_id).single().execute().data
            if submission["product_id"]:
                local_sql(f"DELETE FROM products WHERE id='{uuid.UUID(submission['product_id'])}';")
            for ingredient in service.table("ingredients").select("id").eq("origin_submission_id", submission_id).execute().data:
                if ingredient["id"] not in ingredient_ids:
                    ingredient_ids.append(ingredient["id"])
            local_sql(f"DELETE FROM submissions WHERE id='{uuid.UUID(submission_id)}';")
        for ingredient_id in ingredient_ids:
            local_sql(f"DELETE FROM ingredients WHERE id='{uuid.UUID(ingredient_id)}';")
        local_sql(f"DELETE FROM brands WHERE name='{brand}';")


def test_local_purge_removes_storage_before_rows(local_clients):
    service, curator, user_id, status = local_clients
    request_id = str(uuid.uuid4())
    paths = [f"{user_id}/{request_id}/{kind}.jpg" for kind in ["front", "label"]]
    for path in paths:
        curator.storage.from_("product-submission-photos").upload(path, JPEG, {"content-type": "image/jpeg"})
    submission_id = curator.rpc("submit_submission", {
        "p_brand_name": f"Purge {uuid.uuid4()}", "p_product_name": "Rejected", "p_raw_ingredient_text": "Water",
        "p_photos": [{"storage_path": path, "sort_order": i} for i, path in enumerate(paths)],
    }).execute().data
    try:
        curator.rpc("decide_submission", {"p_id": submission_id, "p_status": "rejected", "p_reason": "bad label"}).execute()
        local_sql(f"UPDATE submissions SET reviewed_at=now()-interval '15 days' WHERE id='{uuid.UUID(submission_id)}';")
        assert purge.run() == {"purged": 1, "failed": 0}
        assert service.table("submissions").select("id").eq("id", submission_id).execute().data == []
        for path in paths:
            assert service.storage.from_("product-submission-photos").list(path.rsplit('/', 1)[0]) == []
    finally:
        service.storage.from_("product-submission-photos").remove(paths)
        local_sql(f"DELETE FROM submissions WHERE id='{uuid.UUID(submission_id)}';")
