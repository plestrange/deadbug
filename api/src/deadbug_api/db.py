from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

from deadbug_api.config import settings

# Errors go to the log, so they leave out the values sent: a loop's points show where you live.
engine = create_engine(settings.database_url, pool_pre_ping=True, hide_parameters=True)
SessionLocal = sessionmaker(bind=engine, expire_on_commit=False)
