#!/usr/bin/with-contenv bashio
# shellcheck shell=bash
# bdzbridge アドオン起動: オプションを BDZBRIDGE_* 環境変数に移してサーバーを exec する。
# - DB は /data に固定 (アドオン再インストールでも番組表キャッシュと選択済みレコーダーが残る)
# - api_token が空ならサーバー自身が起動毎にトークンを生成してログに出力する (Settings.ensure_token)。
#   HA連携まで使うならオプションで固定すること。
set -e

export BDZBRIDGE_BIND_HOST="0.0.0.0"
export BDZBRIDGE_BIND_PORT="8000"
export BDZBRIDGE_DB_PATH="/data/bdzbridge.sqlite3"
export BDZBRIDGE_STATIC_DIR="/srv/web/dist"

API_TOKEN="$(bashio::config 'api_token')"
if [ -n "${API_TOKEN}" ]; then
  export BDZBRIDGE_API_TOKEN="${API_TOKEN}"
else
  bashio::log.warning "api_token is not set; the server will generate one for this run and print it in the log"
fi

export BDZBRIDGE_RECORDER_HOST="$(bashio::config 'recorder_host')"
RECORDER_MAC="$(bashio::config 'recorder_mac')"
if [ -n "${RECORDER_MAC}" ]; then
  export BDZBRIDGE_RECORDER_MAC="${RECORDER_MAC}"
fi
export BDZBRIDGE_EPG_REFRESH_HOURS="$(bashio::config 'epg_refresh_hours')"
export BDZBRIDGE_DEFAULT_QUALITY="$(bashio::config 'default_quality')"
export BDZBRIDGE_NOTIFY_FREE_GB="$(bashio::config 'notify_free_gb')"

bashio::log.info "Starting bdzbridge (recorder: ${BDZBRIDGE_RECORDER_HOST:-auto}, db: ${BDZBRIDGE_DB_PATH})"
cd /srv/server
exec python3 -m bdzbridge
