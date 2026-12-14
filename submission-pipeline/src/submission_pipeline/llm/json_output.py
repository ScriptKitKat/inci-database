import json
import re
from typing import Any


def extract_json(text: str | None) -> Any:
    match = re.search(r"\{.*\}", text or "", re.DOTALL)
    if not match:
        raise json.JSONDecodeError("No JSON object found", text or "", 0)
    return json.loads(match.group(0))


def extract_json_array(text: str | None) -> list[Any]:
    match = re.search(r"\[.*\]", text or "", re.DOTALL)
    if not match:
        raise json.JSONDecodeError("No JSON array found", text or "", 0)
    parsed = json.loads(match.group(0))
    if not isinstance(parsed, list):
        raise json.JSONDecodeError("Expected JSON array", text or "", 0)
    return parsed
