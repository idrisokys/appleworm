#!/bin/bash
# Kullanım: elmakurdu-apk.sh <dosya.apk>  — APK'yı Downloads'a kopyalar, bağlı telefon varsa yükler.
apk="$1"; log="${ELMA_LOG:-/dev/null}"
export PATH="${ANDROID_HOME:+$ANDROID_HOME/platform-tools:}/opt/homebrew/share/android-commandlinetools/platform-tools:/usr/local/share/android-commandlinetools/platform-tools:$HOME/Library/Android/sdk/platform-tools:/opt/homebrew/bin:/usr/local/bin:$PATH"
say() { echo "▶ $*" >>"$log"; }
durum() { [ -n "${ELMA_STATE:-}" ] && printf '%s' "$1|$2" >"$ELMA_STATE"; return 0; }
fail() { echo "✗ $1" >>"$log"; echo "$1" >&2; exit 1; }

name=$(basename "$apk")
dest="$HOME/Downloads/$name"
mkdir -p "$HOME/Downloads"
if [ "$apk" != "$dest" ]; then cp -f "$apk" "$dest" || fail "APK Downloads klasörüne kopyalanamadı"; fi
say "APK hazır: $dest"

command -v adb >/dev/null 2>&1 || { say "adb bulunamadı. Terminal'de: sdkmanager \"platform-tools\""; echo "$name Downloads klasöründe"; exit 0; }
list=$(adb devices 2>>"$log" | tail -n +2)
case "$list" in *unauthorized*)
  say "Telefonda USB hata ayıklama iznini onaylayın"
  durum bekliyor "telefonda USB hata ayıklama iznini onaylayın"
  # Onay gelene kadar en fazla 60 sn bekle
  for i in $(seq 1 30); do
    sleep 2
    list=$(adb devices 2>>"$log" | tail -n +2)
    case "$list" in *unauthorized*) ;; *) break ;; esac
  done
  durum calisiyor "" ;;
esac
serials=$(printf '%s\n' "$list" | awk '$2=="device"{print $1}')
if [ -z "$serials" ]; then say "Bağlı telefon yok, yükleme atlandı"; echo "$name Downloads klasöründe"; exit 0; fi
while IFS= read -r s; do
  say "Telefona yükleniyor: $s"
  out=$(adb -s "$s" install -r "$dest" </dev/null 2>&1); rc=$?
  echo "$out" >>"$log"
  [ $rc = 0 ] || fail "APK yüklenemedi: $(printf '%s\n' "$out" | tail -n 3)"
done <<<"$serials"
echo "$name telefona yüklendi"
