from __future__ import annotations

import json
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, ValidationError, field_validator

from .llm.json_output import extract_json

ShortText = Annotated[str, Field(min_length=1, max_length=500)]


class IngredientEnrichment(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)

    rating: Literal["ew_ew", "neutral", "goodie", "wowza"] | None
    functions: list[ShortText] | None = Field(max_length=100)
    quick_facts: list[ShortText] | None = Field(max_length=10)
    summary: str | None = Field(min_length=1, max_length=2000)
    details: str | None = Field(min_length=1, max_length=10000)
    confidence: float = Field(ge=0, le=1)
    rationale: str = Field(min_length=1, max_length=500)

    @field_validator("summary", "details", "rationale")
    @classmethod
    def nonblank(cls, value: str | None) -> str | None:
        if value is not None and not value.strip():
            raise ValueError("blank text")
        return value

    @field_validator("functions", "quick_facts")
    @classmethod
    def unique_nonblank(cls, value: list[str] | None) -> list[str] | None:
        if value is not None and (
            len(value) != len(set(value)) or any(not v.strip() for v in value)
        ):
            raise ValueError("blank or duplicate values")
        return value


class EnrichmentValidationError(ValueError):
    def __init__(self, detail: str) -> None:
        super().__init__(f"invalid_enrichment_result: {detail}")


def parse_enrichment(text: str, allowed_functions: list[str]) -> IngredientEnrichment:
    try:
        result = IngredientEnrichment.model_validate(extract_json(text))
    except json.JSONDecodeError as error:
        raise EnrichmentValidationError(str(error)) from error
    except ValidationError as error:
        detail = "; ".join(
            f"{'.'.join(map(str, item['loc']))}: {item['msg']} ({item['type']})"
            for item in error.errors(include_url=False, include_input=False)
        )
        raise EnrichmentValidationError(detail) from error
    unknown_functions = sorted(set(result.functions or []) - set(allowed_functions))
    if unknown_functions:
        raise EnrichmentValidationError(f"functions not in catalog: {', '.join(unknown_functions)}")
    return result


def review_reason(result: IngredientEnrichment, threshold: float) -> str | None:
    if result.confidence < threshold:
        return "enrichment_confidence_below_threshold"
    return None
