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
from supabase import create_client

from submission_pipeline import config, db, llm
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
    public_paths = []
    try:
        assert intake.run()["ready"] == 1
        assert service.table("submissions").select("status").eq("id", submission_id).single().execute().data["status"] == "ready"
        assert service.table("ingredients").select("id").execute().data == []
        copy_plan = curator.rpc("prepare_submission_photos", {"p_id": submission_id}).execute().data
        for item in copy_plan:
            response = httpx.post(
                status["API_URL"] + "/storage/v1/object/copy",
                headers={"Authorization": "Bearer " + status["SERVICE_ROLE_KEY"], "apikey": status["SERVICE_ROLE_KEY"]},
                json={"bucketId": item["source_bucket"], "sourceKey": item["source_path"],
                      "destinationBucket": item["destination_bucket"], "destinationKey": item["destination_path"]},
            )
            response.raise_for_status()
            public_paths.append(item["destination_path"])
        product_id = curator.rpc("approve_submission", {
            "p_id": submission_id, "p_tokens": [{"position": 0, "resolution": "new"}],
        }).execute().data
        ingredient = service.table("ingredients").select("*").eq("inci_name", "Glycerin").single().execute().data
        ingredient_id = ingredient["id"]
        assert ingredient["verified_at"] is None
        assert service.table("product_ingredients").select("is_optional").eq("ingredient_id", ingredient_id).single().execute().data["is_optional"] is True
        assert service.table("ingredient_profiles").select("*").execute().data == []
        assert len(service.table("product_images").select("*").eq("product_id", product_id).execute().data) == 2
        assert verify.run()["verified"] == 1
        ingredient = service.table("ingredients").select("*").eq("id", ingredient_id).single().execute().data
        assert ingredient["inci_name"] == "GLYCERIN"
        assert ingredient["verified_at"] is not None
        assert ingredient["verified_by"] is None
        proposal = [{"kind": "profile", "rating": "unrated", "summary": "Humectant", "source_url": f"https://ec.europa.eu/growth/tools-databases/cosing/details/{ingredient['cosing_ref_no']}"}]
        monkeypatch.setattr(llm, "propose_details", lambda *args: proposal)
        assert drafts.run()["drafted"] == 1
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
