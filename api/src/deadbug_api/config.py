from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Settings read from environment variables (prefix DEADBUG_) or api/.env."""

    model_config = SettingsConfigDict(env_prefix="DEADBUG_", env_file=".env", extra="ignore")

    database_url: str = "postgresql+psycopg://deadbug:deadbug@localhost:5432/deadbug"

    # Temporary development login until Firebase Auth is set up: requests that send this
    # key in the X-API-Key header act as dev_user_id. Unset means nobody can sign in.
    dev_api_key: str | None = None
    dev_user_id: str = "dev-user"

    # Web pages allowed to call the API from a browser (CORS). The default allows the
    # Flutter web app on any localhost port during development.
    cors_origin_regex: str = r"http://(localhost|127\.0\.0\.1)(:\d+)?"


settings = Settings()
