#!/bin/bash
#
# Google Play 用のスクリーンショットを撮る。
#
#   使い方: ANDROID_SERIAL=emulator-5554 android/scripts/screenshots/capture.sh <phone|tablet7|tablet10> [ラベル]
#
# 画面の大きさを変えるので、エミュレータでしか動かない（実機・テレビには触らない）。
# 中身は架空のデモ（DemoLineUp の局と番組、偽のレコーダーとテレビ）で、撮るのは
# app/src/androidTest/kotlin/jp/hiroaki/bdbridge/ScreenshotTests.kt。詳しくは README.md。
#
set -euo pipefail

KIND="${1:?phone / tablet7 / tablet10 のどれかを渡してください}"
LABEL="${2:-$KIND}"

case "$KIND" in
    # タブレットの 2 種は同じ画素数で密度だけ違う（エミュレータは 1920 より横に広げられない）。
    phone)    SIZE=1080x1920; DENSITY=420 ;;
    tablet7)  SIZE=1920x1080; DENSITY=320 ;;   # 960x540 dp
    tablet10) SIZE=1920x1080; DENSITY=240 ;;   # 1280x720 dp
    *) echo "種類は phone / tablet7 / tablet10 のどれか: $KIND" >&2; exit 1 ;;
esac

# 実機に触らないための確認。画面の大きさと密度を変えるので、エミュレータ以外は断る。
case "${ANDROID_SERIAL:-}" in
    emulator-*) ;;
    *) echo "ANDROID_SERIAL にエミュレータ（emulator-5554 など）を指定してください。" \
            "画面の大きさを変えるので、実機には使いません（いまの値: '${ANDROID_SERIAL:-}'）。" >&2
       exit 1 ;;
esac
: "${JAVA_HOME:?JAVA_HOME を JDK 21 の場所にしてください（Gradle が使います）}"
export ANDROID_SERIAL JAVA_HOME

ANDROID_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="${RECBRIDGE_SHOT_OUT:-$HOME/Pictures/RecBridge-Play}"
DEST="$OUT/$LABEL"
ADDITIONAL="$ANDROID_DIR/app/build/outputs/connected_android_test_additional_output"

adb_() { adb -s "$ANDROID_SERIAL" "$@"; }
sh_() { adb_ shell "$@"; }

# 元の文字サイズ。未設定なら 1.0 に戻す。
FONT_SCALE="$(sh_ settings get system font_scale | tr -d '\r')"
DEMO_ALLOWED="$(sh_ settings get global sysui_demo_allowed | tr -d '\r')"

restore() {
    sh_ wm size reset >/dev/null 2>&1 || true
    sh_ wm density reset >/dev/null 2>&1 || true
    sh_ am broadcast -a com.android.systemui.demo -e command exit >/dev/null 2>&1 || true
    if [ "$DEMO_ALLOWED" = "null" ] || [ -z "$DEMO_ALLOWED" ]; then
        sh_ settings delete global sysui_demo_allowed >/dev/null 2>&1 || true
    else
        sh_ settings put global sysui_demo_allowed "$DEMO_ALLOWED" >/dev/null 2>&1 || true
    fi
    if [ "$FONT_SCALE" = "null" ] || [ -z "$FONT_SCALE" ]; then
        sh_ settings delete system font_scale >/dev/null 2>&1 || true
    else
        sh_ settings put system font_scale "$FONT_SCALE" >/dev/null 2>&1 || true
    fi
}
trap restore EXIT

# 画面の大きさ。Play は縦横 16:9（または 9:16）を求める。
sh_ wm size "$SIZE"
sh_ wm density "$DENSITY"
# エミュレータは指定を黙って切り詰めることがある（2560x1440 を 1920x1440 にした）ので、読み戻して確かめる。
GOT="$(sh_ wm size | tr -d '\r' | sed -n 's/^Override size: //p')"
if [ "$GOT" != "$SIZE" ]; then
    echo "画面の大きさが $SIZE になりません（いまの値: '$GOT'）。この種類は撮れません。" >&2
    exit 1
fi
sh_ settings put system font_scale 1.0

# ステータスバーを整える。時計は 9:00、電池は満タンで充電中でなく、Wi-Fi は満、モバイル通信と通知は無し。
sh_ settings put global sysui_demo_allowed 1
demo() { sh_ am broadcast -a com.android.systemui.demo "$@" >/dev/null; }
demo -e command enter
demo -e command clock -e hhmm 0900
demo -e command battery -e level 100 -e plugged false
demo -e command network -e wifi show -e level 4 -e fully true
demo -e command network -e mobile hide
demo -e command notifications -e visible false

# 前回の画像が残っていると、数が足りているように見えるので消しておく。
rm -rf "$ADDITIONAL"

cd "$ANDROID_DIR"
./gradlew :app:connectedDebugAndroidTest \
    -Pandroid.testInstrumentationRunnerArguments.class=jp.hiroaki.bdbridge.ScreenshotTests \
    -Pandroid.testInstrumentationRunnerArguments.shots=1

rm -rf "$DEST"
mkdir -p "$DEST"
find "$ADDITIONAL" -name '*.png' -exec cp {} "$DEST/" \;

COUNT=0
BAD=0
for file in "$DEST"/*.png; do
    [ -e "$file" ] || break
    COUNT=$((COUNT + 1))
    # PNG のヘッダーから寸法を読む（Play は決まった寸法の画像しか受け付けない）。
    SIZE_OF="$(python3 -c 'import struct,sys; d=open(sys.argv[1],"rb").read(24); print("%dx%d" % struct.unpack(">II", d[16:24]))' "$file")"
    echo "$file $SIZE_OF"
    if [ "$SIZE_OF" != "$SIZE" ]; then
        echo "画像の寸法が $SIZE ではありません: $file" >&2
        BAD=1
    fi
done

if [ "$BAD" -ne 0 ]; then
    exit 1
fi
if [ "$COUNT" -lt 9 ]; then
    echo "画像が $COUNT 枚しかありません（9 枚必要）: $DEST" >&2
    exit 1
fi
echo "完了: $LABEL -> $DEST"
