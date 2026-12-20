import logging

from .. import db

logger = logging.getLogger(__name__)


def run() -> dict[str, int]:
    counters = {"purged": 0, "failed": 0}
    for row in db.purge_candidates():
        try:
            db.delete_submission_photos([photo["storage_path"] for photo in row["photos"]])
            counters["purged"] += int(db.purge_submission(row["id"]))
        except Exception:
            logger.exception("Submission %s purge failed", row["id"])
            counters["failed"] += 1
    return counters
