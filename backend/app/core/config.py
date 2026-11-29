from functools import lru_cache
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    app_name: str = "TravelMission API"
    app_version: str = "0.1.0"
    app_env: str = "development"
    debug: bool = True
    api_v1_prefix: str = "/api/v1"

    # Future Supabase & Cloudflare R2 integration
    supabase_url: str = ""
    supabase_anon_key: str = ""
    r2_bucket_name: str = "travel-mission-media"

    # Gemini AI photo mission verification (google-genai SDK)
    gemini_api_key: str = ""
    gemini_model: str = "gemini-2.5-flash-lite"

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )


@lru_cache
def get_settings() -> Settings:
    return Settings()
