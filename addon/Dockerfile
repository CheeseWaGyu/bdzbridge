# bdzbridge add-on image.
# Stage 1 builds the PWA (web/) with vite; stage 2 is the HA base image with the
# FastAPI server. The app/ tree is a synced copy of server/ + web/ — regenerate it
# with deploy/sync_addon.sh, never edit app/ by hand.
#
# BUILD_FROM must be declared before the first FROM: an ARG declared between stages
# is out of scope for a later FROM and BuildKit resolves it to blank.

ARG BUILD_FROM=ghcr.io/home-assistant/base:latest

FROM node:20-alpine AS webbuild
WORKDIR /web
COPY app/web/package.json app/web/package-lock.json ./
RUN npm ci
COPY app/web/ ./
RUN npm run build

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

# server の依存。バージョンは検証済みの組み合わせに固定する (pyproject の下限指定とは別に、
# アドオンのビルド再現性のためにここで pin する。上げる時は実機テストとセットで)
RUN pip install --no-cache-dir \
        "fastapi==0.166.0" \
        "uvicorn[standard]==0.56.0" \
        "httpx==0.29.0" \
        "pydantic==2.14.4" \
        "pydantic-settings==2.16.4"

WORKDIR /srv/server
COPY app/server/bdzbridge /srv/server/bdzbridge
COPY --from=webbuild /web/dist /srv/web/dist

COPY run.sh /run.sh
RUN chmod +x /run.sh

CMD ["/run.sh"]
