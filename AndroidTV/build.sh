#!/bin/bash
# Запуск из корня проекта: ANDROID_HOME=/путь/к/sdk ./AndroidTV/build.sh
# Нужны JDK 17+, Android SDK Platform и Build Tools 35 или 36, openssl и zip.
# Сохраните каталог подписи в надёжном месте для установки будущих обновлений.
set -euo pipefail

src="$(cd "$(dirname "$0")" && pwd)"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
work="${BUILD_DIR:-$PWD/work/android-build}"
keys="${SIGNING_DIR:-$work/signing}"
apk="${APK_OUT:-$src/../ScreenRelay-TV.apk}"

if [[ -n "${JAVA_HOME:-}" ]]; then export PATH="$JAVA_HOME/bin:$PATH"; fi
for ver in 36 35; do
    if [[ -f "$sdk/platforms/android-$ver/android.jar" ]]; then
        platform="$sdk/platforms/android-$ver/android.jar"
        break
    fi
done
for ver in 36.0.0 35.0.1 35.0.0; do
    if [[ -x "$sdk/build-tools/$ver/aapt2" ]]; then
        tools="$sdk/build-tools/$ver"
        break
    fi
done
if [[ -z "${tools:-}" || -z "${platform:-}" ]]; then
    echo "Проверьте ANDROID_HOME, Android SDK Platform 35/36 и Build Tools 35.0.0/35.0.1/36.0.0." >&2
    exit 1
fi

mkdir -p "$work" "$(dirname "$apk")"
tmp="$(mktemp -d "$work/build.XXXXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp"/{classes,gen,dex}
"$tools/aapt2" compile --dir "$src/res" -o "$tmp/res.zip"
"$tools/aapt2" link -I "$platform" --manifest "$src/AndroidManifest.xml" \
    --java "$tmp/gen" --auto-add-overlay -o "$tmp/base.apk" "$tmp/res.zip"
sources=()
while IFS= read -r -d '' f; do sources+=("$f"); done < <(find "$src/src" "$tmp/gen" -name '*.java' -print0)
javac -encoding UTF-8 -source 8 -target 8 -Xlint:-options -bootclasspath "$platform:$tools/core-lambda-stubs.jar" \
    -d "$tmp/classes" "${sources[@]}"
if [[ ! -f "$tmp/classes/local/screenrelay/tv/MainActivity.class" ]]; then
    echo "В исходниках отсутствует точка входа MainActivity." >&2
    exit 1
fi
jar cf "$tmp/classes.jar" -C "$tmp/classes" .
"$tools/d8" --min-api 23 --release --lib "$platform" --output "$tmp/dex" "$tmp/classes.jar"
# Одинаковые исходники, инструменты и ключ дают одинаковый файл APK.
export TZ=UTC
touch -t 200001010000 "$tmp/dex/"*.dex
zip -q -X -j "$tmp/base.apk" "$tmp/dex/"*.dex
"$tools/zipalign" -f 4 "$tmp/base.apk" "$tmp/aligned.apk"

store="$keys/screenrelay.p12"
pass="$keys/keystore.pass"
if [[ ! -e "$store" && ! -e "$pass" ]]; then
    (
        umask 077
        mkdir -p "$keys"
        openssl rand -hex 32 > "$pass"
        keytool -genkeypair -keystore "$store" -storetype PKCS12 -storepass:file "$pass" \
            -keyalg RSA -keysize 3072 -validity 10000 -alias screenrelay \
            -dname "CN=ScreenRelay TV" -noprompt
    )
fi
"$tools/apksigner" sign --ks "$store" --ks-key-alias screenrelay --ks-pass "file:$pass" \
    --v4-signing-enabled false --out "$tmp/signed.apk" "$tmp/aligned.apk"
"$tools/apksigner" verify --verbose --min-sdk-version 23 "$tmp/signed.apk"
"$tools/zipalign" -c 4 "$tmp/signed.apk"
mv -f "$tmp/signed.apk" "$apk"
printf 'APK готов %s\nКлюч подписи и пароль хранятся в %s\n' "$apk" "$keys"
