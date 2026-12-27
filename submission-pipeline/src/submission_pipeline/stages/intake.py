import logging

from .. import db, matching
from . import check
from ..normalize import tokenize_label

logger = logging.getLogger(__name__)


def run() -> dict[str, int]:
    counters = {"ready": 0, "failed": 0, "duplicate_suggestions": 0}
    for row in db.claim_jobs():
        try:
            tokens = tokenize_label(row["raw_ingredient_text"])
            if not tokens:
                raise ValueError("label contains no ingredient tokens")
            suggestions = [matching.suggest(token, index) for index, token in enumerate(tokens)]
            duplicate = db.duplicate_formula(row, [token.raw_text for token in tokens])
            flags = check.run(row, suggestions)
            db.finish_job(row, suggestions, duplicate, flags)
            counters["ready"] += 1
            counters["duplicate_suggestions"] += int(duplicate is not None)
        except Exception as error:
            logger.exception("Submission %s intake failed", row["id"])
            db.fail_job(row, str(error))
            counters["failed"] += 1
    return counters
