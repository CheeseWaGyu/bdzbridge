# bdzbridge add-on image.
# Stage 1 builds the PWA (web/) with vite; stage 2 is the HA base image with the
# FastAPI server. The app/ tree is a synced copy of server/ + web/ — regenerate it
# with deploy/sync_addon.sh, never edit app/ by hand.

FROM node:20-alpine AS webbuild
WORKDIR /web
COPY app/web/package.json app/web/package-lock.json ./
RUN npm ci
COPY app/web/ ./
RUN npm run build

ARG BUILD_FROM=ghcr.io/home-assistant/base:latest
FROM ${BUILD_FROM}

# HA のベースイメージは版により Alpine / Debian の両方があるため、両対応にする (muse-mail と同じ分岐)
RUN if command -v apk >/dev/null 2>&1; then \
        apk add --no-cache python3 py3-pip; \
    else \
        apt-get update \
        && apt-get install -y --no-install-recommends python3 python3-venv python3-pip \
        && rm -rf /var/lib/apt/lists/*; \
    fi \
    && python3 -m venv /opt/venv

ENV PATH="/opt/venv/bin:${PATH}" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1

# server の依存 (server/pyproject.toml と一致させる)
RUN pip install --no-cache-dir \
        "fastapi>=0.115" \
        "uvicorn[standard]>=0.30" \
        "httpx>=0.27" \
        "pydantic>=2.7" \
        "pydantic-settings>=2.3"

WORKDIR /srv/server
COPY app/server/bdzbridge /srv/server/bdzbridge
COPY --from=webbuild /web/dist /srv/web/dist

COPY run.sh /run.sh
RUN chmod +x /run.sh

CMD ["/run.sh"]
