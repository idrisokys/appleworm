#!/bin/bash
# build/elmakurdu.app'in yalnızca macOS 15+ ve Apple Silicon için olduğunu doğrular (önce ./build.sh çalıştırın).
cd "$(dirname "$0")"
APP=build/elmakurdu.app; PL="$APP/Contents/Info.plist"; PB=/usr/libexec/PlistBuddy; rc=0
[ -d "$APP" ] || { echo "✗ $APP yok; önce ./build.sh çalıştırın"; exit 1; }
EXE="$APP/Contents/MacOS/$($PB -c 'Print :CFBundleExecutable' "$PL")"
chk() { if [ "$2" = "$3" ]; then echo "✓ $1"; else echo "✗ $1 (beklenen: $3, bulunan: $2)"; rc=1; fi; }
chk "En düşük macOS 15.0"        "$($PB -c 'Print :LSMinimumSystemVersion' "$PL" 2>&1)" "15.0"
chk "Yerel (Rosetta'sız) çalışır" "$($PB -c 'Print :LSRequiresNativeExecution' "$PL" 2>&1)" "true"
chk "Paket adresi (bundle id)"   "$($PB -c 'Print :CFBundleIdentifier' "$PL" 2>&1)" "github.idrisokys.elmakurdu"
chk "Çalıştırılabilir dosya adı" "$($PB -c 'Print :CFBundleExecutable' "$PL" 2>&1)" "elmakurdu"
chk "Uygulama adı"               "$($PB -c 'Print :CFBundleName' "$PL" 2>&1)" "elmakurdu"
chk "Yalnızca arm64"             "$(lipo -archs "$EXE" 2>&1)" "arm64"
chk "Yerelleştirilmiş ad açık"   "$($PB -c 'Print :LSHasLocalizedDisplayName' "$PL" 2>&1)" "true"
for p in en:Appleworm tr:Elmakurdu; do
  chk "Ad (${p%:*})" "$($PB -c 'Print :CFBundleDisplayName' "$APP/Contents/Resources/${p%:*}.lproj/InfoPlist.strings" 2>&1)" "${p#*:}"
done
codesign --verify --deep --strict "$APP" && echo "✓ İmza geçerli" || { echo "✗ İmza geçersiz"; rc=1; }
exit $rc
