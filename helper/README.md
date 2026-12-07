# RecBridge ヘルパー（BRAVIA 用）

テレビ（Android TV の BRAVIA）に入れる小さなアプリです。テレビが放送から受け取っている 8 日分の番組表を、同じ家の中のスマートフォンやタブレットの RecBridge に HTTP/JSON で配ります。レコーダーのない家でも番組表から録画予約ができるようにするためのもので、予約そのものには関わりません（予約は RecBridge がテレビに直接送ります）。

保存して配るのは、チューナーが Android の番組表ストア（`TvProvider`）に書いた局・番組・局ロゴだけです。番組表ストアは絞り込んで読めないので、他のアプリの局や番組も読みますが、保存も配信もしません。画面の「テレビの入力を見る」は、テレビの入力ごとに、番組表ストアに書かれた局と番組の数を出します。この数も、その画面に出すだけです。視聴履歴、おすすめ、録画済みの番組は読みません。インターネットには何も送りません。

## 入れ方

ファイルは [Releases](https://github.com/hiroaki0923/bdzbridge/releases) の `helper-v*` にあります（`recbridge-helper.apk` と `SHA256SUMS`）。最新版はいつも同じアドレスです:

```
https://github.com/hiroaki0923/bdzbridge/releases/latest/download/recbridge-helper.apk
```

入れ方は 2 つあります。どちらも、入れたあとの設定（下の「テレビの画面で」）は同じです。

### A. テレビだけで（パソコンなし）

1. テレビの Google Play で「Downloader」（AFTVnews）を入れます。リモコンで URL を打ってファイルを落とし、そのまま入れられるアプリです
2. テレビの設定で、Downloader に「不明なアプリのインストール」を許可します（設定 → アプリ → セキュリティと制限、の中にあります。項目の名前は機種と版で少し違います）
3. Downloader を開き、上のアドレスを入れてダウンロードし、「インストール」を押します
4. 入ったら Downloader の許可は戻してかまいません

USB メモリーに `recbridge-helper.apk` を入れてテレビに挿し、Google Play にあるファイルマネージャーのアプリで開いても同じです。USB メモリーを挿しただけでは、テレビには何も入りません。

### B. パソコンから（ADB）

Mac か Windows のパソコンが、テレビと同じネットワークにある前提です。

1. パソコンに Android の Platform-Tools を入れます。Google の配布ページから zip を落として展開するだけです（Mac は `brew install --cask android-platform-tools` でも）
2. テレビで開発者向けオプションを出します: 設定 → デバイス設定 → 端末情報 → 「ビルド」を 7 回押す
3. 設定 → デバイス設定 → 開発者向けオプション → 「ネットワークデバッグ」をオン
4. パソコンで `adb connect <テレビの IP アドレス>`。テレビに「USB デバッグを許可しますか」と出るので許可します
5. `adb install -r recbridge-helper.apk`
6. 終わったらネットワークデバッグは切ってかまいません。ヘルパーは ADB なしで動きます

ヘルパーはテレビ本体の保存領域にだけ入ります。テレビが起動したときに、ヘルパーも自動で動き始めるようにするためです。USB メモリーや USB HDD（「内部ストレージとして」設定したものも）に入れたアプリには、Android がテレビの起動を知らせません。`INSTALL_FAILED_INSUFFICIENT_STORAGE` で失敗するときは、テレビ本体の保存領域が埋まっています（小さく、ほぼ埋まっていることがあります）。使っていないアプリを消して空けてください。

### テレビの画面で

1. ランチャーから「RecBridge ヘルパー」を開きます
2. 「番組表の読み取りを許可する」を押し、許可します。ダイアログが出ないテレビでは、入れ方 B の 4 まで進めてから `adb shell pm grant jp.hiroaki.bdbridge.helper android.permission.READ_TV_LISTINGS` を実行します
3. 「許可を取り消さない設定を開く」を押し、開いた設定で「アプリの権限を自動的に削除」をオフにします。Android は、数か月使われていないアプリの許可を自動で取り消します。ヘルパーは画面を開くことがほとんどないので、オフにしておきます
4. 「登録の番号を出す」で 6 桁の番号を出し、スマートフォンやタブレットの RecBridge で 設定 → テレビ → 「ヘルパーに登録」に入れます。番号は 5 分で消えます。登録した端末は番号の下に並び、リモコンの「取り消す」で（確認のあとに）登録を取り消せます
5. 番組表に対応したレコーダーもある家では、RecBridge の 設定 → 「番組表の取得元」で「テレビ」を選ぶと、テレビの番組表になります。選んでいる間、RecBridge はレコーダーの番組表を取りません。レコーダーが番組表に対応していない家では、選ばなくてもテレビの番組表になります

### 番組表が取れないとき

ヘルパーの画面の「テレビの入力を見る」で、テレビのチューナーの種類の入力が並びます。入力ごとに、ヘルパーが番組表に使っているか、テレビに初めから入っているアプリか、番組表ストアに書いた局と番組の数、局のネットワーク ID が示す種別が出ます。ヘルパーが使う入力が無い、局はあるのに番組が 0、といったことがここで分かります。報告をいただくときは、この画面も見せてください。

### 更新

入れたときと同じ方法で、新しい `recbridge-helper.apk` を入れ直します（B は `adb install -r`）。同じ鍵で署名された版なら、許可と登録は残ります。

### 確かめ方

`SHA256SUMS` と照合できます。署名の証明書は、`apksigner verify --print-certs recbridge-helper.apk` で出る SHA-256 が、リリースの説明に書いたものと同じであることを見てください。

## API

ポートは 8780。`GET /ping` と `POST /v1/pair` のほかは `Authorization: Bearer <token>` が要ります。

| 経路 | 内容 |
|---|---|
| `GET /ping` | `{app, api, version}`。トークン不要 |
| `POST /v1/pair` `{code, label}` | 画面の番号でトークンを 1 つ発行。5 回間違えると 10 分受け付けない（その間は 429 `locked`、`Retry-After` 付き） |
| `GET /v1/info` | 版、許可の状態、チューナーの有無、時計、起動した時刻、空き容量、写しの状態（種別ごとの `etag / snapshotAt / changedAt / programs / channels`）、`tunerLastWrite`、最後に読んだときに番組表の保存場所が返した行の数（`storeRows`：局と番組のそれぞれ全部と、チューナーのもの） |
| `GET /v1/channels` | チューナーの局。`bt, sid, onid, tsid, number, name, serviceType, browsable, hasPrograms, siblings, data`（ETag） |
| `GET /v1/guide/{bt}` | 種別（`td / bs / cs / bs4k / cs4k`）の番組すべて。ETag と `If-None-Match` → 304、gzip |
| `GET /v1/logos/{bt}` | 種別の局ロゴ（PNG、base64）とハッシュ |

番組の行は `sid, eid, startMs, endMs, title, short, long または longTail, genre, canonicalGenre, rating, videoWidth, videoHeight, flag1, flag2, flag4, siblings, siblingEids, data, recordingProhibited`。文字はテレビにあるとおりで、記号の変換や並べ替えはしません（RecBridge の側で行います）。`long` が `short` と空行で始まるときは残りだけを `longTail` に入れます。

種別がテレビに無ければ 404 `{"error":"noSuchType"}`、写しをまだ作れていなければ 503 と `Retry-After`（理由は `noPermission / noTuner / building`）。

写しは、テレビの番組表ストアが変わったあと、変更のない時間が 10 分続いたとき（遅くとも 1 時間後）に作り直し、1 世代だけ持ちます。

## ビルド

JDK 17 と Android SDK（platform 36、build-tools 36.0.0）があれば `./gradlew assembleDebug` で `app/build/outputs/apk/debug/recbridge-helper-debug.apk`、`./gradlew assembleRelease` で `app/build/outputs/apk/release/recbridge-helper.apk` ができます。APK に入る依存ライブラリはありません（テストだけが JUnit を使います）。

`./gradlew test` で、テストがパソコンの上で走ります。テストするのは、テレビに触れない部分です: 写しを作り直す時機、チューナーの種別の見分け方、入力ごとの数え方、番組の付加データの読み方。番組表ストアから実際に読む部分は、実機で確かめます。

release は、署名鍵の設定ファイルがあればそれで署名し、無ければ署名なしの APK になります。設定ファイルは、環境変数 `RECBRIDGE_HELPER_KEYS` で指定するか、`~/.config/recbridge-helper/key.properties` に置きます:

```
storeFile=recbridge-helper.jks
storePassword=…
keyAlias=helper
keyPassword=…
```

`storeFile` は設定ファイルと同じフォルダーからの相対パスです。鍵はリポジトリに入れません（`.gitignore`）。

## 対応

Android 7.0 以降の Android TV の BRAVIA に入ります。確かめたのは BRAVIA XRJ-65X95K（Android 12）だけです。入れ方は B（ADB）で確かめました。入れ方 A（Downloader）は、まだ確かめていません。
