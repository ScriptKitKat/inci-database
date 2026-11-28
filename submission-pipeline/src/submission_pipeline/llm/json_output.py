import json
import re
from typing import Any


def extract_json(text: str | None) -> Any:
    match = re.search(r"\{.*\}", text or "", re.DOTALL)
    if not match:
        raise json.JSONDecodeError("No JSON object found", text or "", 0)
    return json.loads(match.group(0))
