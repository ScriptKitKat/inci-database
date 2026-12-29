import re
import unicodedata
from functools import lru_cache
from typing import Any

import httpx
from supabase import Client, create_client

from .config import settings


@lru_cache(maxsize=1)
def client() -> Client:
    config = settings()
    return create_client(config.supabase_url, config.supabase_service_role_key)


def rpc(name: str, params: dict[str, Any] | None = None) -> Any:
    return client().rpc(name, params or {}).execute().data


def claim_jobs() -> list[dict[str, Any]]:
    config = settings()
    return rpc("claim_submission_jobs", {
        "p_limit": config.claim_limit,
        "p_stale_minutes": config.stale_claim_minutes,
        "p_max_attempts": config.max_attempts,
    }) or []


def finish_job(
    row: dict[str, Any],
    tokens: list[dict[str, Any]],
    duplicate: str | None,
    flags: list[dict[str, Any]],
) -> None:
    photos = (
        client()
        .table("submission_photos")
        .select("storage_path,sort_order")
        .eq("submission_id", row["id"])
        .execute()
        .data
        or []
    )
    if not flags:
        for photo in photos:
            destination = f"{row['id']}/{photo['sort_order']}.jpg"
            config = settings()
            response = httpx.post(
                f"{config.supabase_url}/storage/v1/object/copy",
                headers={
                    "apikey": config.supabase_service_role_key,
                    "Authorization": f"Bearer {config.supabase_service_role_key}",
                },
                json={
                    "bucketId": "product-submission-photos",
                    "sourceKey": photo["storage_path"],
                    "destinationBucket": "product-images",
                    "destinationKey": destination,
                },
                timeout=30,
            )
            if response.status_code != 409:
                response.raise_for_status()
    rpc(
        "complete_submission_verification",
        {
            "p_id": row["id"],
            "p_locked_at": row["job"]["locked_at"],
            "p_tokens": tokens,
            "p_duplicate_product_id": duplicate,
            "p_flags": flags,
        },
    )


def submission_photo_urls(submission_id: str) -> list[str]:
    photos = client().table("submission_photos").select("storage_path").eq(
        "submission_id", submission_id
    ).execute().data or []
    if not photos:
        return []
    signed = client().storage.from_("product-submission-photos").create_signed_urls(
        [photo["storage_path"] for photo in photos], 300
    )
    return [photo["signedUrl"] for photo in signed if not photo.get("error") and photo.get("signedUrl")]


def fail_job(row: dict[str, Any], error: str) -> None:
    rpc("fail_submission_job", {
        "p_id": row["id"], "p_locked_at": row["job"]["locked_at"], "p_error": error,
    })


def match_candidates(text: str) -> list[dict[str, Any]]:
    return rpc("search_ingredient_catalog", {"p_query": text, "p_limit": 5}) or []


def duplicate_formula(row: dict[str, Any], tokens: list[str]) -> str | None:
    return rpc("find_duplicate_formula", {
        "p_brand_name": row["brand_name"], "p_product_name": row["product_name"],
        "p_tokens": tokens,
    })


def cached_cosing(name: str) -> dict[str, Any] | None:
    return rpc("cached_cosing_lookup", {"p_name": name})


def cache_cosing(name: str, result: dict[str, Any] | None) -> None:
    rpc("record_cosing_lookup", {"p_name": name, "p_result": result})


def ingredient_queue(verified: bool, limit: int | None = None) -> list[dict[str, Any]]:
    if not verified:
        return rpc("ingredient_verification_candidates", {"p_limit": settings().claim_limit}) or []
    return rpc("ingredient_work_queue", {
        "p_verified": True, "p_limit": limit if limit is not None else settings().claim_limit,
    }) or []


def verify_ingredient(ingredient_id: str, result: dict[str, Any]) -> None:
    from .cosing import lookup_reference

    record = lookup_reference(result["ref_no"])
    if record["inciName"].strip().casefold() != result["inci_name"].strip().casefold():
        raise ValueError("CosIng reference name changed")

    def normalized(name: str) -> str:
        value = unicodedata.normalize("NFKD", name)
        value = "".join(char for char in value if not unicodedata.combining(char))
        return " ".join(re.sub(r"[^a-z0-9 ]", "", value.lower()).split())

    collisions = set()
    offset = 0
    while True:
        active = client().table("ingredients").select("inci_name").is_(
            "merged_into_id", "null"
        ).neq("id", ingredient_id).order("id").range(offset, offset + 999).execute().data or []
        collisions.update(normalized(row["inci_name"]) for row in active)
        if len(active) < 1000:
            break
        offset += 1000
    record["otherNames"] = [name for name in record["otherNames"] if normalized(name) not in collisions]
    rpc("apply_cosing_verification", {"p_id": ingredient_id, "p_record": record})


def ingredient_sources(ingredient_id: str) -> list[dict[str, Any]]:
    return client().table("ingredient_sources").select("supports,sources(url,title)").eq(
        "ingredient_id", ingredient_id
    ).execute().data or []


def create_draft(ingredient_id: str, proposal: list[dict[str, Any]]) -> str | None:
    return rpc("create_ingredient_draft", {
        "p_ingredient_id": ingredient_id, "p_proposal": proposal,
    })


def purge_candidates() -> list[dict[str, Any]]:
    return rpc("list_submission_purge_candidates", {"purge_days": settings().purge_days}) or []


def delete_submission_photos(paths: list[str]) -> None:
    if paths:
        client().storage.from_("product-submission-photos").remove(paths)


def purge_submission(submission_id: str) -> bool:
    return bool(rpc("purge_submission", {
        "p_id": submission_id, "purge_days": settings().purge_days,
    }))


def draft_candidates(ingredient_ids: list[str]) -> list[dict[str, Any]]:
    by_id = {}
    for offset in range(0, len(ingredient_ids), 100):
        rows = client().table("ingredients").select("id,inci_name").in_(
            "id", ingredient_ids[offset:offset + 100]
        ).not_.is_("verified_at", "null").is_("merged_into_id", "null").execute().data or []
        by_id.update({row["id"]: row for row in rows})
    return [dict(by_id[key], ingredient_id=key) for key in ingredient_ids if key in by_id]


def verified_ingredients(limit: int = 500) -> list[dict[str, Any]]:
    return client().table("ingredients").select("id,inci_name").not_.is_(
        "verified_at", "null"
    ).is_("merged_into_id", "null").order("inci_name").limit(limit).execute().data or []


def vocabulary() -> dict[str, list[dict[str, Any]]]:
    return {
        "tags": client().table("tags").select("type,label").execute().data or [],
        "functions": client().table("functions").select("code,label,description").execute().data or [],
    }


def products_missing_front_image() -> list[dict[str, Any]]:
    products: list[dict[str, Any]] = []
    offset = 0
    while True:
        rows = client().table("products").select("id,name,barcode,brands(name)").order("id").range(
            offset, offset + 999
        ).execute().data or []
        products.extend(rows)
        if len(rows) < 1000:
            break
        offset += 1000
    with_front: set[str] = set()
    offset = 0
    while True:
        rows = client().table("product_images").select("product_id").eq("sort_order", 0).order(
            "product_id"
        ).range(offset, offset + 999).execute().data or []
        with_front.update(row["product_id"] for row in rows)
        if len(rows) < 1000:
            break
        offset += 1000
    return [product for product in products if product["id"] not in with_front]


def has_front_image(product_id: str) -> bool:
    rows = client().table("product_images").select("id").eq("product_id", product_id).eq(
        "sort_order", 0
    ).limit(1).execute().data or []
    return bool(rows)


def upload_front_image(product_id: str, image: bytes) -> None:
    try:
        client().storage.from_("product-images").upload(
            f"{product_id}/0.jpg", image, {"content-type": "image/jpeg", "upsert": "false"}
        )
    except Exception as error:
        status = getattr(error, "status", None) or getattr(error, "statusCode", None)
        if str(status) != "409":
            raise


def insert_front_image(product_id: str) -> bool:
    if has_front_image(product_id):
        return False
    client().table("product_images").insert({
        "product_id": product_id,
        "storage_path": f"{product_id}/0.jpg",
        "sort_order": 0,
    }).execute()
    return True
