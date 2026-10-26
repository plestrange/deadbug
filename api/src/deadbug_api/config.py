from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Settings read from environment variables (prefix DEADBUG_) or api/.env."""

    model_config = SettingsConfigDict(env_prefix="DEADBUG_", env_file=".env", extra="ignore")

    database_url: str = "postgresql+psycopg://deadbug:deadbug@localhost:5432/deadbug"

    # Firebase project whose ID tokens are accepted (Authorization: Bearer <token>).
    # Unset turns Firebase sign-in off, e.g. for local development with the dev key.
    firebase_project_id: str | None = None

    # Development login: requests that send this key in the X-API-Key header act as
    # dev_user_id. Unset (as in production) means the key can't be used.
    dev_api_key: str | None = None
    dev_user_id: str = "dev-user"

    # Web pages allowed to call the API from a browser (CORS). The default allows the
    # Flutter web app on any localhost port during development.
    cors_origin_regex: str = r"http://(localhost|127\.0\.0\.1)(:\d+)?"

    # Where exercise images are copied to: a public Cloud Storage bucket when deployed.
    # Unset keeps them in media_dir, served by the API at /media.
    media_bucket: str | None = None
    media_dir: Path = Path("media")


settings = Settings()
