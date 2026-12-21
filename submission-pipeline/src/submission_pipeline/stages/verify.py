import logging

from .. import cosing, db

logger = logging.getLogger(__name__)


def run() -> dict[str, int]:
    counters = {"verified": 0, "manual": 0, "failed": 0}
    for ingredient in db.ingredient_queue(False):
        try:
            result = cosing.cached_lookup(ingredient["inci_name"])
            if result is None:
                counters["manual"] += 1
            else:
                db.verify_ingredient(ingredient["ingredient_id"], result)
                counters["verified"] += 1
        except Exception:
            logger.exception("Ingredient %s verification failed", ingredient["ingredient_id"])
            counters["failed"] += 1
    return counters
