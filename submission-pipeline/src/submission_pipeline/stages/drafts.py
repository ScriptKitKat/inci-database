import logging

from .. import db, llm

logger = logging.getLogger(__name__)


def run() -> dict[str, int]:
    counters = {"drafted": 0, "skipped": 0, "failed": 0}
    for ingredient in db.ingredient_queue(True):
        try:
            ingredient_id = ingredient["ingredient_id"]
            proposal = llm.propose_details(ingredient, db.ingredient_sources(ingredient_id))
            if proposal and db.create_draft(ingredient_id, proposal):
                counters["drafted"] += 1
            else:
                counters["skipped"] += 1
        except Exception:
            logger.exception("Ingredient %s draft failed", ingredient["ingredient_id"])
            counters["failed"] += 1
    return counters
