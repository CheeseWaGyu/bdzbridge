#!/usr/bin/with-contenv bashio
# shellcheck shell=bash
# bdzbridge アドオン起動: オプションを BDZBRIDGE_* 環境変数に移してサーバーを exec する。
# - DB は /data に固定 (アドオン再インストールでも番組表キャッシュと選択済みレコーダーが残る)
# - api_token: オプションで固定するのが本筋。空なら初回だけ生成して /data/api_token (0600) に
#   保存し、再起動後も同じ値を使う。値はログに出さない。
# - read_token: 読み取り専用トークン (GET/HEADのみ)。扱いは api_token と同じで、生成時は
#   /data/read_token (0600) に保存する。api_token とは必ず別の値にする (生成時は衝突したら
#   作り直す。オプションで同じ値を指定した場合はサーバーが起動を拒否する)。
# - proposal_token: 提案専用。空なら生成して /data/proposal_token (0600) に保存する。
# - playback_token: 再生専用 (録画の再生開始・一時停止・停止のみ)。空なら生成して
#   /data/playback_token (0600) に保存する。
set -e

export BDZBRIDGE_BIND_HOST="$(bashio::config 'bind_host')"
export BDZBRIDGE_INGRESS_PROXY_IPS="$(bashio::config 'ingress_proxy_ips')"
export BDZBRIDGE_BIND_PORT="8000"
export BDZBRIDGE_DB_PATH="/data/bdzbridge.sqlite3"
export BDZBRIDGE_STATIC_DIR="/srv/web/dist"
export BDZBRIDGE_API_DOCS="$(bashio::config 'api_docs')"

API_TOKEN="$(bashio::config 'api_token')"
# "change-me" はサーバー側で無効値として弾かれ、生成トークンがログに出てしまう経路なので、
# 未設定と同じく生成・永続化に寄せる。
if [ -z "${API_TOKEN}" ] || [ "${API_TOKEN}" = "change-me" ]; then
  TOKEN_FILE="/data/api_token"
  if [ ! -f "${TOKEN_FILE}" ]; then
    ( umask 077; python3 -c "import secrets; print(secrets.token_urlsafe(32))" > "${TOKEN_FILE}" )
    bashio::log.warning "api_token is not set; generated one and stored it in /data/api_token (the value is not printed)"
  fi
  API_TOKEN="$(cat "${TOKEN_FILE}")"
fi
export BDZBRIDGE_API_TOKEN="${API_TOKEN}"

READ_TOKEN="$(bashio::config 'read_token')"
if [ -z "${READ_TOKEN}" ] || [ "${READ_TOKEN}" = "change-me" ]; then
  READ_TOKEN_FILE="/data/read_token"
  # 永続化済みの値が api_token と一致していたら (api_token 側を変更した場合など) 作り直す。
  # 読み取り専用のつもりの値がフル権限と同一、という状態を残さないため。
  if [ -f "${READ_TOKEN_FILE}" ] && [ "$(cat "${READ_TOKEN_FILE}")" = "${API_TOKEN}" ]; then
    rm -f "${READ_TOKEN_FILE}"
    bashio::log.warning "stored read_token matched api_token; regenerating it"
  fi
  if [ ! -f "${READ_TOKEN_FILE}" ]; then
    while :; do
      ( umask 077; python3 -c "import secrets; print(secrets.token_urlsafe(32))" > "${READ_TOKEN_FILE}" )
      [ "$(cat "${READ_TOKEN_FILE}")" != "${API_TOKEN}" ] && break
    done
    bashio::log.warning "read_token is not set; generated one and stored it in /data/read_token (the value is not printed)"
  fi
  READ_TOKEN="$(cat "${READ_TOKEN_FILE}")"
fi
export BDZBRIDGE_READ_TOKEN="${READ_TOKEN}"

# playback_token のオプション値は proposal_token の衝突回避にも使うので先に読む。
PLAYBACK_TOKEN="$(bashio::config 'playback_token')"

# proposal_token: 提案専用 (予約提案の作成と状態確認のみ。実行はIngress承認画面だけ)。
# read_token と同じく、空なら生成して /data/proposal_token (0600) に保存し、
# api_token / read_token / playback_token のどれとも一致させない。
PROPOSAL_TOKEN="$(bashio::config 'proposal_token')"
if [ -z "${PROPOSAL_TOKEN}" ] || [ "${PROPOSAL_TOKEN}" = "change-me" ]; then
  PROPOSAL_TOKEN_FILE="/data/proposal_token"
  if [ -f "${PROPOSAL_TOKEN_FILE}" ] && { [ "$(cat "${PROPOSAL_TOKEN_FILE}")" = "${API_TOKEN}" ] || [ "$(cat "${PROPOSAL_TOKEN_FILE}")" = "${READ_TOKEN}" ] || [ "$(cat "${PROPOSAL_TOKEN_FILE}")" = "${PLAYBACK_TOKEN}" ]; }; then
    rm -f "${PROPOSAL_TOKEN_FILE}"
    bashio::log.warning "stored proposal_token matched another token; regenerating it"
  fi
  if [ ! -f "${PROPOSAL_TOKEN_FILE}" ]; then
    while :; do
      ( umask 077; python3 -c "import secrets; print(secrets.token_urlsafe(32))" > "${PROPOSAL_TOKEN_FILE}" )
      [ "$(cat "${PROPOSAL_TOKEN_FILE}")" != "${API_TOKEN}" ] && [ "$(cat "${PROPOSAL_TOKEN_FILE}")" != "${READ_TOKEN}" ] && [ "$(cat "${PROPOSAL_TOKEN_FILE}")" != "${PLAYBACK_TOKEN}" ] && break
    done
    bashio::log.warning "proposal_token is not set; generated one and stored it in /data/proposal_token (the value is not printed)"
  fi
  PROPOSAL_TOKEN="$(cat "${PROPOSAL_TOKEN_FILE}")"
fi
export BDZBRIDGE_PROPOSAL_TOKEN="${PROPOSAL_TOKEN}"

# playback_token: 再生専用 (GET/HEAD + 録画の再生開始・一時停止・停止のみ)。
# proposal_token と同じく、空なら生成して /data/playback_token (0600) に保存し、
# 他の3トークンのどれとも一致させない。
if [ -z "${PLAYBACK_TOKEN}" ] || [ "${PLAYBACK_TOKEN}" = "change-me" ]; then
  PLAYBACK_TOKEN_FILE="/data/playback_token"
  if [ -f "${PLAYBACK_TOKEN_FILE}" ] && { [ "$(cat "${PLAYBACK_TOKEN_FILE}")" = "${API_TOKEN}" ] || [ "$(cat "${PLAYBACK_TOKEN_FILE}")" = "${READ_TOKEN}" ] || [ "$(cat "${PLAYBACK_TOKEN_FILE}")" = "${PROPOSAL_TOKEN}" ]; }; then
    rm -f "${PLAYBACK_TOKEN_FILE}"
    bashio::log.warning "stored playback_token matched another token; regenerating it"
  fi
  if [ ! -f "${PLAYBACK_TOKEN_FILE}" ]; then
    while :; do
      ( umask 077; python3 -c "import secrets; print(secrets.token_urlsafe(32))" > "${PLAYBACK_TOKEN_FILE}" )
      [ "$(cat "${PLAYBACK_TOKEN_FILE}")" != "${API_TOKEN}" ] && [ "$(cat "${PLAYBACK_TOKEN_FILE}")" != "${READ_TOKEN}" ] && [ "$(cat "${PLAYBACK_TOKEN_FILE}")" != "${PROPOSAL_TOKEN}" ] && break
    done
    bashio::log.warning "playback_token is not set; generated one and stored it in /data/playback_token (the value is not printed)"
  fi
  PLAYBACK_TOKEN="$(cat "${PLAYBACK_TOKEN_FILE}")"
fi
export BDZBRIDGE_PLAYBACK_TOKEN="${PLAYBACK_TOKEN}"

export BDZBRIDGE_RECORDER_HOST="$(bashio::config 'recorder_host')"
RECORDER_MAC="$(bashio::config 'recorder_mac')"
if [ -n "${RECORDER_MAC}" ]; then
  export BDZBRIDGE_RECORDER_MAC="${RECORDER_MAC}"
fi
export BDZBRIDGE_EPG_REFRESH_HOURS="$(bashio::config 'epg_refresh_hours')"
export BDZBRIDGE_DEFAULT_QUALITY="$(bashio::config 'default_quality')"
export BDZBRIDGE_NOTIFY_FREE_GB="$(bashio::config 'notify_free_gb')"

bashio::log.info "Starting bdzbridge (recorder: ${BDZBRIDGE_RECORDER_HOST:-auto}, bind: ${BDZBRIDGE_BIND_HOST}:${BDZBRIDGE_BIND_PORT}, db: ${BDZBRIDGE_DB_PATH})"
cd /srv/server
exec python3 -m bdzbridge
