import logging

from .. import db, llm

logger = logging.getLogger(__name__)


def run(
    ingredient_ids: list[str] | None = None,
    limit: int | None = None,
    sections: list[str] | None = None,
) -> dict[str, int]:
    counters = {"drafted": 0, "skipped": 0, "failed": 0}
    candidates = (
        db.draft_candidates(ingredient_ids)
        if ingredient_ids is not None
        else db.ingredient_queue(True, limit)
    )
    if ingredient_ids is not None:
        counters["skipped"] = len(ingredient_ids) - len(candidates)
    vocabulary = db.vocabulary()
    verified = db.verified_ingredients()
    for ingredient in candidates:
        try:
            ingredient_id = ingredient["ingredient_id"]
            proposal = llm.propose_details(
                ingredient, db.ingredient_sources(ingredient_id), vocabulary, verified, sections,
            )
            if proposal and db.create_draft(ingredient_id, proposal):
                counters["drafted"] += 1
            else:
                counters["skipped"] += 1
        except Exception:
            logger.exception("Ingredient %s draft failed", ingredient["ingredient_id"])
            counters["failed"] += 1
    return counters
