#!/bin/bash
# elmakurdu.app'i derler (yerelde ve GitHub Actions'ta aynı betik kullanılır).
set -e
cd "$(dirname "$0")"
APP="build/elmakurdu.app"
PL="$APP/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy
BUNDLE_ID="github.idrisokys.elmakurdu"

for f in src/elmakurdu.applescript src/elmakurdu-expand.sh src/elmakurdu-derle.sh src/elmakurdu-apk.sh src/elmakurdu-log.swift assets/elmakurdu.icns; do
  [ -f "$f" ] || { echo "✗ Eksik dosya: $f (repoya eklendiğinden emin olun)"; exit 1; }
done

rm -rf "$APP"; mkdir -p build
osacompile -o "$APP" src/elmakurdu.applescript

# Varsayılan simgeyi kaldır, kendi simgemizi ekle
find "$APP/Contents/Resources" \( -name 'Assets.car' -o -name 'applet.icns' \) -delete
cp assets/elmakurdu.icns "$APP/Contents/Resources/elmakurdu.icns"
cp src/elmakurdu-expand.sh "$APP/Contents/Resources/elmakurdu-expand.sh"
cp src/elmakurdu-derle.sh "$APP/Contents/Resources/elmakurdu-derle.sh"
cp src/elmakurdu-apk.sh "$APP/Contents/Resources/elmakurdu-apk.sh"
swiftc -O -target arm64-apple-macos15.0 -o "$APP/Contents/Resources/elmakurdu-log" src/elmakurdu-log.swift
codesign --force --sign - --identifier "$BUNDLE_ID.log" "$APP/Contents/Resources/elmakurdu-log"

# Ana çalıştırılabilir dosya "applet" yerine "elmakurdu" olsun (Etkinlik Monitörü, ps, Dock'ta bu ad görünür)
OLDEXE="$($PB -c 'Print :CFBundleExecutable' "$PL")"
if [ "$OLDEXE" != "elmakurdu" ]; then
  mv "$APP/Contents/MacOS/$OLDEXE" "$APP/Contents/MacOS/elmakurdu"
  $PB -c "Set :CFBundleExecutable elmakurdu" "$PL"
fi

$PB -c "Delete :CFBundleIconName" "$PL" 2>/dev/null || true
$PB -c "Set :CFBundleIconFile elmakurdu" "$PL" 2>/dev/null || $PB -c "Add :CFBundleIconFile string elmakurdu" "$PL"
$PB -c "Set :CFBundleName elmakurdu" "$PL" 2>/dev/null || $PB -c "Add :CFBundleName string elmakurdu" "$PL"
$PB -c "Set :CFBundleDisplayName elmakurdu" "$PL" 2>/dev/null || $PB -c "Add :CFBundleDisplayName string elmakurdu" "$PL"
# Paket adresi (bundle identifier): github.idrisokys.elmakurdu
$PB -c "Set :CFBundleIdentifier $BUNDLE_ID" "$PL" 2>/dev/null || $PB -c "Add :CFBundleIdentifier string $BUNDLE_ID" "$PL"

# Finder'daki ad: İngilizce sistemde Appleworm, Türkçe sistemde Elmakurdu
for p in en:Appleworm tr:Elmakurdu; do
  mkdir -p "$APP/Contents/Resources/${p%:*}.lproj"
  printf '"CFBundleName" = "%s";\n"CFBundleDisplayName" = "%s";\n' "${p#*:}" "${p#*:}" > "$APP/Contents/Resources/${p%:*}.lproj/InfoPlist.strings"
done
$PB -c "Add :LSHasLocalizedDisplayName bool true" "$PL" 2>/dev/null || $PB -c "Set :LSHasLocalizedDisplayName true" "$PL"

# Disk imajlarını (.dmg) açabilen uygulama olarak tanıt: Finder'da .dmg → Birlikte Aç → elmakurdu
# seçilince macOS'un "Apple doğrulayamadı" uyarısı yerine dosya doğrudan elmakurdu'ya gider.
$PB -c "Print :CFBundleDocumentTypes" "$PL" >/dev/null 2>&1 || $PB -c "Add :CFBundleDocumentTypes array" "$PL"
$PB -c "Add :CFBundleDocumentTypes:0 dict" \
    -c "Add :CFBundleDocumentTypes:0:CFBundleTypeName string Disk Image" \
    -c "Add :CFBundleDocumentTypes:0:CFBundleTypeRole string Viewer" \
    -c "Add :CFBundleDocumentTypes:0:LSHandlerRank string Alternate" \
    -c "Add :CFBundleDocumentTypes:0:CFBundleTypeExtensions array" \
    -c "Add :CFBundleDocumentTypes:0:CFBundleTypeExtensions:0 string dmg" \
    -c "Add :CFBundleDocumentTypes:0:LSItemContentTypes array" \
    -c "Add :CFBundleDocumentTypes:0:LSItemContentTypes:0 string com.apple.disk-image-udif" \
    -c "Add :CFBundleDocumentTypes:0:LSItemContentTypes:1 string com.apple.disk-image" \
    -c "Add :CFBundleDocumentTypes:0:LSItemContentTypes:2 string public.disk-image" "$PL"

# Yalnızca macOS 15+ ve Apple Silicon: sürüm kilidi, Rosetta'sız çalıştırma, x86_64 dilimini at
$PB -c "Set :LSMinimumSystemVersion 15.0" "$PL" 2>/dev/null || $PB -c "Add :LSMinimumSystemVersion string 15.0" "$PL"
$PB -c "Set :LSRequiresNativeExecution true" "$PL" 2>/dev/null || $PB -c "Add :LSRequiresNativeExecution bool true" "$PL"
EXE="$APP/Contents/MacOS/$($PB -c 'Print :CFBundleExecutable' "$PL")"
if lipo -archs "$EXE" | grep -q x86_64; then lipo -thin arm64 "$EXE" -output "$EXE.arm64" && mv "$EXE.arm64" "$EXE" && chmod +x "$EXE"; fi

xattr -cr "$APP"
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP"
codesign --verify --deep --strict "$APP"

# Doğrulama (GitHub günlüğünde de görünür)
echo "--- Resources ---"; ls -la "$APP/Contents/Resources"
echo "--- MacOS ---"; ls -la "$APP/Contents/MacOS"
echo "--- Info.plist anahtarları ---"; grep -A1 -E "CFBundleIcon|CFBundleIdentifier|CFBundleExecutable" "$PL" || true
cmp assets/elmakurdu.icns "$APP/Contents/Resources/elmakurdu.icns" && echo "✓ Simge pakette"
echo "✓ Derlendi: $APP ($BUNDLE_ID)"
