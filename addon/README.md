# RecBridge (bdzbridge) — Home Assistant add-on

Sony BDZ レコーダー（検証済み: BDZ-EW510）の番組表・録画予約ブリッジを
Home Assistant 上で動かすアドオンです。サーバー本体は `server/` の bdzbridge で、
このフォルダはそのHAアドオンラッパーです（`app/` は `deploy/sync_addon.sh` による
同期コピーなので、手で編集しないでください）。

## 前提

- レコーダーとHAホストが **同一LANセグメント** にいること。
  EW510は同一セグメントからのSOAPしか受け付けません。そのためこのアドオンは
  `host_network: true` で動きます。

## セキュリティ（必ず読んでください）

- 通信は **HTTP（平文）** です。BearerトークンはLAN上で盗み見られる前提で扱ってください。
  - `api_token` には **長いランダム値** を設定してください（例: `python3 -c "import secrets; print(secrets.token_urlsafe(32))"`）。
    テスト用の短い固定値（`ew510-test-token` など）は本番で使わないでください。
  - PWAの利用は **HAのIngress経由**（HAのサイドバーから開く。HA認証の後ろに入ります）を推奨します。
  - APIをHA内部からしか使わない場合は、オプション `bind_host` を `127.0.0.1` にすると
    ポート8000はホストのループバックだけに閉じます（IngressとHA内部からの呼び出しは引き続き使えます）。
  - `host_network` は「LAN内のみ」を保証しません。HAホストのファイアウォールで8000への到達元を
    絞ること、ルーターのポート転送で8000が外部公開されていないことを確認してください。
- `api_token` を空にすると、初回起動時にランダムなトークンを生成して `/data/api_token`（0600）に
  保存し、再起動後も同じ値を使います。値はログに出力されません。
- APIドキュメント（`/docs`・`/openapi.json`）は既定で無効です（オプション `api_docs`）。
- `recorder_host` を設定している場合、APIからのレコーダー変更（PUT /recorder）はそのホスト以外を拒否します。

## オプション

- `api_token`: APIトークン（上記参照）。
- `recorder_host`: レコーダーのIP（既定 192.168.0.11）。空にすると探索で探します。
- `recorder_mac`: WoL用MAC。通常はレコーダーから自動学習するので空で構いません。
- `bind_host`: 待ち受けアドレス（既定 `0.0.0.0`。閉じる場合は `127.0.0.1`）。
- `api_docs`: APIドキュメントの公開（既定 false）。
- `epg_refresh_hours` / `default_quality` / `notify_free_gb` / `log_level`:
  サーバーの同名設定に対応します。

## 使い方

HAのサイドバー（Ingress）から開くのが推奨です。直接開く場合は
`http://<HAホスト>:8000/` でPWA（番組表・予約）が使えます。
APIは `http://<HAホスト>:8000/api/v1/...` に `Authorization: Bearer <api_token>` を付けて呼びます。

データ（SQLite）は `/data/bdzbridge.sqlite3` に保存されます。

## 既知の機種差（BDZ-EW510）

- BS/CSの番組表はレコーダーが返さないため、地デジのみ表示されます。
- 電源ONは WoL ではなく `POST /api/v1/recorder/power` を使ってください
  （EW510は待機中もUPnPポートが応答するため、wake判定が誤検知します）。
