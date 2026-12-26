#!/bin/bash
# elmakurdu.app dosyasını kaynaktan derler ve /Applications içine kurar. Mac'te çift tıklayarak çalıştırın.
cd "$(dirname "$0")" || exit 1
bash build.sh || { echo "Derleme başarısız"; exit 1; }

osascript -e 'tell application "elmakurdu" to quit' >/dev/null 2>&1
rm -rf "/Applications/elmakurdu.app"
cp -R "build/elmakurdu.app" /Applications/ && echo "✓ /Applications içine kopyalandı"
# Yerelde derlenen uygulamada karantina olmaz; yine de garanti olsun
xattr -cr "/Applications/elmakurdu.app" 2>/dev/null
touch "/Applications/elmakurdu.app"

# Simge önbelleğini yenile
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSR" -f "/Applications/elmakurdu.app" >/dev/null 2>&1

# .dmg dosyalarını varsayılan olarak elmakurdu açsın: Finder'da çift tıklanan .dmg için
# "Apple doğrulayamadı" uyarısı çıkmaz, uygulama doğrudan kurulur.
# (Geri almak için: bir .dmg → Bilgi Al → Birlikte Aç → Disk Image Mounter → Tümünü Değiştir)
cat > /tmp/elmakurdu-varsayilan.swift <<'SWIFT'
import CoreServices
for t in ["com.apple.disk-image-udif", "com.apple.disk-image"] {
    _ = LSSetDefaultRoleHandlerForContentType(t as CFString, LSRolesMask.all, "github.idrisokys.elmakurdu" as CFString)
}
SWIFT
swift /tmp/elmakurdu-varsayilan.swift >/dev/null 2>&1 && echo "✓ .dmg dosyaları artık elmakurdu ile açılır" \
  || echo "ℹ .dmg varsayılanı ayarlanamadı; elle: .dmg → Bilgi Al → Birlikte Aç → elmakurdu → Tümünü Değiştir"
rm -f /tmp/elmakurdu-varsayilan.swift

rm -rf ~/Library/Caches/com.apple.iconservices* 2>/dev/null
killall iconservicesagent iconservicesd Dock Finder >/dev/null 2>&1
open -R "/Applications/elmakurdu.app"
