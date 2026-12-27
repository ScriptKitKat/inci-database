from functools import lru_cache

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    supabase_url: str
    supabase_service_role_key: str
    anthropic_api_key: str | None = None
    web_verification_enabled: bool = True
    photo_verification_enabled: bool = False
    model: str = "claude-sonnet-4-6"
    claim_limit: int = Field(default=25, ge=1, le=100)
    max_attempts: int = Field(default=3, ge=1)
    stale_claim_minutes: int = Field(default=30, ge=1)
    purge_days: int = Field(default=14, ge=1)
    suggestion_confidence: float = Field(default=0.8, ge=0, le=1)
    log_level: str = "INFO"
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")


@lru_cache(maxsize=1)
def settings() -> Settings:
    return Settings()
