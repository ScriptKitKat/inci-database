import pytest

from submission_pipeline import config


@pytest.fixture(autouse=True)
def worker_settings(monkeypatch):
    monkeypatch.setenv("SUPABASE_URL", "http://127.0.0.1:54321")
    monkeypatch.setenv("SUPABASE_SERVICE_ROLE_KEY", "local-test-key")
    monkeypatch.delenv("ANTHROPIC_API_KEY", raising=False)
    config.settings.cache_clear()
    yield
    config.settings.cache_clear()
