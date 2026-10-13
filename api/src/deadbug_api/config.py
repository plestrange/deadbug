from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Settings read from environment variables (prefix DEADBUG_) or api/.env."""

    model_config = SettingsConfigDict(env_prefix="DEADBUG_", env_file=".env", extra="ignore")

    database_url: str = "postgresql+psycopg://deadbug:deadbug@localhost:5432/deadbug"

    # Temporary development login until Firebase Auth is set up: requests that send this
    # key in the X-API-Key header act as dev_user_id. Unset means nobody can sign in.
    dev_api_key: str | None = None
    dev_user_id: str = "dev-user"


settings = Settings()
