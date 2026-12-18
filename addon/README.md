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
  - PWAは **HAのIngress経由**（HAのサイドバーから開く。HA認証の後ろに入ります）でも使えます。
    web側は相対パスで組み立てており、Ingress配下でもAPI・アセットが届くようにしてあります
    （実機での最終確認はお願いします。PWAのインストール／サービスワーカー機能はIngress配下では
    制限される場合があります）。
  - Ingressを使う場合、`bind_host` は **`0.0.0.0` のまま** にしてください。Ingressのプロキシは
    アドオンへネットワーク接続するため、ループバックだけの待ち受けでは届きません。
  - `bind_host: 127.0.0.1` は「HAホスト上のプロセスからAPIだけを使う」場合専用です
    （Ingressは使えなくなります）。
  - 承認APIは `X-Ingress-Path` などのヘッダーだけでIngressを判定せず、接続元IPも検証します。
    既定ではHA OSのIngressプロキシIP (`172.30.32.1`, `172.30.32.2`) だけを信頼します。
    環境で異なる場合は `ingress_proxy_ips` に実際のプロキシIPをカンマ区切りで設定してください。
  - `0.0.0.0` で待ち受ける直接ポート8000はIngress認証の対象外です。`host_network` は「LAN内のみ」を
    保証しないため、HAホストのファイアウォールで8000への到達元を絞り、ルーターのポート転送で
    外部公開されていないことも確認してください。
- `api_token` を空にすると、初回起動時にランダムなトークンを生成して `/data/api_token`（0600）に
  保存し、再起動後も同じ値を使います。値はログに出力されません。
- `read_token` は読み取り専用トークンです。このトークンでは GET/HEAD のみ許可され、
  予約の作成・変更・削除などの書き込みはサーバー側で 403 になります（番組表検索や予約一覧の
  確認だけを外部ツールに渡す用途）。空にすると `api_token` と同じく初回起動時に生成して
  `/data/read_token`（0600）に保存します。**`api_token` と同じ値を設定するとサーバーは
  起動を拒否します**（読み取り専用のつもりがフル権限になる事故を防ぐため）。
- `proposal_token` は提案専用トークンです。予約の作成・変更の**提案**とその状態確認だけが
  でき、実行はできません。提案の承認・却下は、HAのサイドバー（Ingress）から開いたPWAの
  「承認」タブでのみ行えます（トークンでは承認できません）。空にすると生成して
  `/data/proposal_token`（0600）に保存します。**`api_token` / `read_token` と同じ値を
  設定するとサーバーは起動を拒否します**。提案は24時間で期限切れになります。
- APIドキュメント（`/docs`・`/openapi.json`）は既定で無効です（オプション `api_docs`）。
- `recorder_host` を設定している場合、APIからのレコーダー変更（PUT /recorder）はそのホスト以外を拒否します。

## オプション

- `api_token`: APIトークン（上記参照）。
- `read_token`: 読み取り専用トークン（上記参照）。
- `proposal_token`: 提案専用トークン（上記参照）。
- `recorder_host`: レコーダーのIP（既定 192.168.0.11）。空にすると探索で探します。
- `recorder_mac`: WoL用MAC。通常はレコーダーから自動学習するので空で構いません。
- `bind_host`: 待ち受けアドレス（既定 `0.0.0.0`。`127.0.0.1` はホスト内API専用でIngress不可）。
- `ingress_proxy_ips`: Ingressとして信頼する接続元IPのカンマ区切りリスト
  （既定 `172.30.32.1,172.30.32.2`）。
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
