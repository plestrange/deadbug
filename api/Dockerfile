# The API for Cloud Run. Build for Cloud Run's machines from any Mac:
#   docker buildx build --platform linux/amd64 -t IMAGE .
FROM python:3.12-slim

# The base image can lag Debian's security fixes by weeks (glibc and OpenSSL, for example),
# so take them at build time. deploy.sh sets UPGRADED_ON to the day, so a cached layer is
# reused for a day at most, on CI or the Mac. uv installs everything, so the base image's
# pip is never used: remove it.
ARG UPGRADED_ON
RUN echo "OS packages upgraded on ${UPGRADED_ON:-?}" \
    && apt-get update \
    && apt-get upgrade -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/* \
    && pip uninstall -y --no-cache-dir pip

WORKDIR /app
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never \
    UV_NO_CACHE=1 \
    PATH="/app/.venv/bin:$PATH" \
    PYTHONUNBUFFERED=1

# Dependencies first, so code changes don't reinstall them.
COPY pyproject.toml uv.lock ./
# uv is mounted only while these run (deploy.sh runs migrations with the runner's own uv),
# so it isn't in the image. Keep both pins and .github/workflows/api.yml's in step.
RUN --mount=from=ghcr.io/astral-sh/uv:0.12.18,source=/uv,target=/bin/uv \
    uv sync --frozen --no-dev --no-install-project

COPY README.md alembic.ini ./
COPY migrations ./migrations
COPY src ./src
RUN --mount=from=ghcr.io/astral-sh/uv:0.12.18,source=/uv,target=/bin/uv \
    uv sync --frozen --no-dev

RUN useradd --system --uid 10001 api
USER api

# Cloud Run says which port to listen on in $PORT.
CMD ["sh", "-c", "exec uvicorn deadbug_api.main:app --host 0.0.0.0 --port ${PORT:-8080} --proxy-headers --forwarded-allow-ips='*'"]
