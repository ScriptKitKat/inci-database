import json

import pytest

from submission_pipeline.llm.json_output import extract_json


@pytest.mark.parametrize(
    "text",
    [
        '{"nested": {"value": 1}}',
        '```json\n{"nested": {"value": 1}}\n```',
        'Here is the result: {"nested": {"value": 1}} trailing text',
    ],
)
def test_extract_json_object(text):
    assert extract_json(text) == {"nested": {"value": 1}}


@pytest.mark.parametrize("text", [None, "", "not json", "[]", "{invalid}", "{} {}"])
def test_extract_json_failure(text):
    with pytest.raises(json.JSONDecodeError):
        extract_json(text)
