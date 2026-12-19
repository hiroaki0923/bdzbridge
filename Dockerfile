# The server and the PWA in one image: `docker compose up -d --build` (compose.yaml, docs/docker.md).
# Nothing secret goes into the image: the API token comes from server/.env, the guide cache from a mounted
# data directory.

FROM node:20-bookworm-slim AS web
WORKDIR /web
COPY web/package.json web/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY web/ ./
RUN npm test && npm run build

FROM python:3.13-slim-bookworm AS server
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /app
# the versions uv.lock pins, then the package itself without touching them
COPY server/pyproject.toml server/uv.lock ./server/
RUN pip install "uv>=0.5" \
 && cd server && uv export --frozen --no-dev --no-emit-project --no-hashes -o /tmp/requirements.txt \
 && pip install -r /tmp/requirements.txt && pip uninstall -y uv && rm /tmp/requirements.txt
COPY server/bdzbridge ./server/bdzbridge
RUN pip install --no-deps ./server && rm -rf ./server
COPY --from=web /web/dist ./web/dist

ENV BDZBRIDGE_STATIC_DIR=/app/web/dist \
    BDZBRIDGE_DB_PATH=/data/bdzbridge.sqlite3
USER 1000:1000
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
  CMD ["python", "-c", "import os, urllib.request; urllib.request.urlopen('http://127.0.0.1:%s/api/v1/health' % os.environ.get('BDZBRIDGE_BIND_PORT', '8000'), timeout=4)"]
CMD ["python", "-m", "bdzbridge"]
