import re
from dataclasses import dataclass


@dataclass(frozen=True)
class LabelToken:
    raw_text: str
    is_optional: bool = False


def _split_section(text: str, optional: bool) -> list[LabelToken]:
    tokens = []
    start = 0
    depth = 0
    for index, char in enumerate(text):
        if char in "([":
            depth += 1
        elif char in ")]":
            depth = max(0, depth - 1)
        numeric_comma = (
            char == ","
            and index > 0
            and index + 1 < len(text)
            and text[index - 1].isdigit()
            and text[index + 1].isdigit()
        )
        if depth == 0 and char in ",;\n•·" and not numeric_comma:
            raw = text[start:index].strip()
            if raw:
                tokens.append(LabelToken(raw, optional))
            start = index + 1
    raw = text[start:].strip()
    if raw:
        tokens.append(LabelToken(raw, optional))
    return tokens


def tokenize_label(text: str) -> list[LabelToken]:
    text = re.sub(r"^\s*(?:ingredients?|inci)\s*:\s*", "", text, flags=re.I)
    marker = re.search(r"\bmay\s+contain\b\s*(?:\(\+/-\))?\s*:?\s*", text, re.I)
    if marker:
        return _split_section(text[:marker.start()], False) + _split_section(
            text[marker.end():], True
        )
    return _split_section(text, False)
