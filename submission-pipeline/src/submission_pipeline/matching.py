import logging
from typing import Any

from . import cosing, db, llm
from .config import settings
from .normalize import LabelToken

logger = logging.getLogger(__name__)


def suggest(token: LabelToken, position: int) -> dict[str, Any]:
    candidates = db.match_candidates(token.raw_text)
    result = {"position": position, "raw_text": token.raw_text}
    evidence = {"is_optional": token.is_optional}
    top = candidates[0] if candidates else None
    unambiguous = top is not None and (
        len(candidates) == 1 or candidates[1]["confidence"] < top["confidence"]
    )
    if unambiguous and top["match_source"] in {"exact", "alias"}:
        result.update(
            suggested_ingredient_id=top["ingredient_id"],
            suggestion_source=top["match_source"],
            confidence=top["confidence"],
        )
        evidence["source"] = {
            "name": "catalog",
            "ingredient_id": top["ingredient_id"],
            "url": f"{settings().supabase_url}/rest/v1/ingredients?id=eq.{top['ingredient_id']}",
        }
    else:
        if top:
            evidence["catalog_match_source"] = top["match_source"]
        match = None
        try:
            match = cosing.cached_lookup(token.raw_text)
            evidence["cosing"] = {"checked": True, "match": match}
        except Exception:
            logger.exception("CosIng lookup unavailable for %s", token.raw_text)
            evidence["cosing"] = {"checked": False}
        if match:
            try:
                record = cosing.lookup_reference(match["ref_no"])
                if record["inciName"].strip().casefold() != match["inci_name"].strip().casefold():
                    raise ValueError("CosIng identity changed")
                evidence["cosing_record"] = record
            except Exception:
                logger.exception("CosIng metadata unavailable for %s", token.raw_text)
        if match:
            evidence["source"] = {"name": "CosIng", "url": match["url"]}
        if evidence.get("cosing_record"):
            result["evidence"] = evidence
            return result
        pick = None
        try:
            pick = llm.pick_ingredient(token.raw_text, candidates)
        except Exception:
            logger.exception("LLM suggestion unavailable for %s", token.raw_text)
            evidence["llm_error"] = True
        if pick:
            result.update(
                suggested_ingredient_id=pick["ingredient_id"],
                suggestion_source="llm",
                confidence=pick["confidence"],
            )
            evidence["suggestion"] = {
                "name": "LLM catalog pick",
                "url": f"{settings().supabase_url}/rest/v1/ingredients?id=eq.{pick['ingredient_id']}",
            }
    result["evidence"] = evidence
    return result
