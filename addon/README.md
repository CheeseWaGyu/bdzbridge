# RecBridge (bdzbridge) — Home Assistant add-on

Sony BDZ レコーダー（検証済み: BDZ-EW510）の番組表・録画予約ブリッジを
Home Assistant 上で動かすアドオンです。サーバー本体は `server/` の bdzbridge で、
このフォルダはそのHAアドオンラッパーです（`app/` は `deploy/sync_addon.sh` による
同期コピーなので、手で編集しないでください）。

## 前提

- レコーダーとHAホストが **同一LANセグメント** にいること。
  EW510は同一セグメントからのSOAPしか受け付けません。そのためこのアドオンは
  `host_network: true` で動きます。
- ポート **8000** をホスト上で使います（LAN内のみで使う想定。APIはBearerトークン必須）。

## オプション

- `api_token`: APIトークン。HA連携まで使う場合は必ず固定値を設定してください。
  空だと起動のたびに生成され、アドオンのログに出力されます。
- `recorder_host`: レコーダーのIP（既定 192.168.0.11）。空にすると探索で探します。
- `recorder_mac`: WoL用MAC。通常はレコーダーから自動学習するので空で構いません。
- `epg_refresh_hours` / `default_quality` / `notify_free_gb` / `log_level`:
  サーバーの同名設定に対応します。

## 使い方

起動後、ブラウザで `http://<HAホスト>:8000/` を開くとPWA（番組表・予約）が使えます。
APIは `http://<HAホスト>:8000/api/v1/...` に `Authorization: Bearer <api_token>` を付けて呼びます。

データ（SQLite）は `/data/bdzbridge.sqlite3` に保存されます。

## 既知の機種差（BDZ-EW510）

- BS/CSの番組表はレコーダーが返さないため、地デジのみ表示されます。
- 電源ONは WoL ではなく `POST /api/v1/recorder/power` を使ってください
  （EW510は待機中もUPnPポートが応答するため、wake判定が誤検知します）。
