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

    # Whether someone signing in for the first time gets an account. Off, only people who
    # already have one can use the API: the web app's address is public, and anyone with a
    # Google account could otherwise sign in and store data. Turn it on briefly to let
    # someone new in. The development key's user is always created.
    signups_open: bool = False

    # Web pages allowed to call the API from a browser (CORS). The default allows the
    # Flutter web app on any localhost port during development.
    cors_origin_regex: str = r"http://(localhost|127\.0\.0\.1)(:\d+)?"


settings = Settings()
