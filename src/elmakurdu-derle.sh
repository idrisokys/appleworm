#!/bin/bash
# Kullanım: elmakurdu-derle.sh <kaynak-klasör> <çalışma-klasörü> [uygulama-adı-ipucu]
# Kod klasörünü türüne göre derleyip .app üretir; üretilen .app yolunu stdout'a TEK satır olarak yazar.
# Tüm derleme çıktısı <çalışma-klasörü>/derleme.log dosyasına gider; hata olursa son satırlar stderr'e yazılır.
#
# Desteklenen proje türleri (bu sırayla aranır):
#   Flutter (macOS) · Tauri · Electron · Xcode (.xcworkspace/.xcodeproj) · Swift Package · AppleScript

src="${1%/}"; out="$2"; hint="$3"
mkdir -p "$out"
# Uygulama ELMA_LOG verirse çıktı doğrudan canlı pencerenin okuduğu dosyaya gider.
log="${ELMA_LOG:-$out/derleme.log}"
[ -n "${ELMA_LOG:-}" ] || : > "$log"
say() { echo "▶ $*" >>"$log"; }

# Gerçek klasörlerde derleme önbelleği kalıcıdır (sonraki derleme hızlanır). Zip için geçicidir.
cache="$out"
if [ -z "$hint" ]; then
  cache="${HOME:-$(eval echo ~)}/Library/Caches/elmakurdu/$(basename "$src")-$(printf '%s' "$src" | cksum | cut -d' ' -f1)"
  mkdir -p "$cache" 2>/dev/null || cache="$out"
fi

# Çift tıklanan uygulamalarda PATH çok kısıtlıdır; yaygın araç konumlarını ekle.
export HOME="${HOME:-$(eval echo ~)}"
export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:$HOME/.cargo/bin:$HOME/.volta/bin:$HOME/flutter/bin:$HOME/development/flutter/bin:$HOME/.bun/bin:$PATH"
if [ -s "$HOME/.nvm/nvm.sh" ]; then . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; fi
command -v fnm >/dev/null 2>&1 && eval "$(fnm env 2>/dev/null)" >/dev/null 2>&1
export CI=1 NO_COLOR=1 FORCE_COLOR=0 NSUnbufferedIO=YES

fail() {
  echo "$1" >&2
  if [ -s "$log" ]; then
    echo "---" >&2
    # Asıl hata genelde son satırların çok üstündedir (örn. cargo/rustc/linker); önce onları göster.
    grep -nE '^(error|error\[E[0-9]+\])|error: |could not find|not found|linker|failed to run|No such file|is not installed|requires' "$log" 2>/dev/null | grep -v 'finished with non-zero' | tail -n 15 >&2
    echo "--- (son satırlar)" >&2
    tail -n 12 "$log" >&2
  fi
  echo "✗ $1" >>"$log"
  exit 1
}
need() { command -v "$1" >/dev/null 2>&1 || fail "$2"; }
# Komutu çalıştır, çıktısını log'a yaz; başarısızsa dönüş kodunu aynen ver.
run() { echo "\$ $*" >>"$log"; "$@" </dev/null >>"$log" 2>&1; }
runfail() { run "$@" || fail "Komut başarısız: $*"; }

marker="$out/.baslangic"; touch "$marker"
result=""

# İşaretçiden sonra üretilmiş ilk .app'i bul (node_modules vb. hariç)
newest_app() {
  find "$1" -maxdepth "${2:-6}" -name '*.app' -type d -prune \
    -not -path '*/node_modules/*' -not -path '*/.git/*' -newer "$marker" 2>/dev/null | head -n 1
}

pick_pm() {
  if [ -f pnpm-lock.yaml ] && command -v pnpm >/dev/null 2>&1; then echo pnpm
  elif [ -f yarn.lock ] && command -v yarn >/dev/null 2>&1; then echo yarn
  elif { [ -f bun.lockb ] || [ -f bun.lock ]; } && command -v bun >/dev/null 2>&1; then echo bun
  else echo npm; fi
}

# Kilit dosyası varsa npm için temiz ve tekrarlanabilir kurulum yapar.
install_deps() {
  if [ "$1" = npm ] && [ -f package-lock.json ]; then
    run npm ci && return 0
    say "npm ci başarısız, npm install deneniyor"
  fi
  runfail "$1" install
}

json_get() { plutil -extract "$1" raw -o - "$2" 2>/dev/null; }

# ---------- Android ----------
# Simgeden açılan uygulama ~/.zshrc okumaz; Java ve SDK burada bulunur.
android_env() {
  local j s
  for j in /opt/homebrew/opt/openjdk@17 /usr/local/opt/openjdk@17 /opt/homebrew/opt/openjdk@21 /usr/local/opt/openjdk@21; do
    [ -x "$j/libexec/openjdk.jdk/Contents/Home/bin/java" ] && { JAVA_HOME="$j/libexec/openjdk.jdk/Contents/Home"; break; }
  done
  [ -n "${JAVA_HOME:-}" ] || JAVA_HOME=$(/usr/libexec/java_home -v 17+ 2>/dev/null)
  [ -n "${JAVA_HOME:-}" ] || JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
  [ -x "$JAVA_HOME/bin/java" ] || fail "Java bulunamadı. Terminal'de: brew install openjdk@17"
  for s in "${ANDROID_HOME:-}" /opt/homebrew/share/android-commandlinetools /usr/local/share/android-commandlinetools "$HOME/Library/Android/sdk"; do
    [ -n "$s" ] && [ -d "$s" ] && { ANDROID_HOME="$s"; break; }
  done
  [ -d "${ANDROID_HOME:-}" ] || fail "Android SDK bulunamadı. Terminal'de: brew install --cask android-commandlinetools"
  export JAVA_HOME ANDROID_HOME
  say "Java: $JAVA_HOME"
  say "Android SDK: $ANDROID_HOME"
}

is_android() {
  { [ -f "$1/settings.gradle" ] || [ -f "$1/settings.gradle.kts" ] || [ -f "$1/build.gradle" ] || [ -f "$1/build.gradle.kts" ]; } &&
    grep -rqsE 'com\.android' "$1" --include='*.gradle' --include='*.gradle.kts' --include='libs.versions.toml'
}

# $1 altında üretilen APK'yı seçer ve proje adıyla çalışma klasörüne kopyalar.
pick_apk() {
  local all apk name
  all=$(find "$1" -type f -name '*.apk' -path '*/outputs/*' ! -name '*androidTest*' 2>/dev/null | sort)
  [ -n "$all" ] || fail "APK üretilmedi"
  say "Üretilen APK'lar:"; echo "$all" >>"$log"
  apk=$(printf '%s\n' "$all" | grep -E 'universal|arm64' | head -n 1)
  [ -n "$apk" ] || apk=$(printf '%s\n' "$all" | head -n 1)
  name="${hint:-$(basename "$src")}"
  result="$out/$name-debug.apk"
  cp "$apk" "$result" || fail "APK kopyalanamadı"
}

# gradlew'siz projede uyumlu Gradle'ı seçip indirir. Homebrew'daki en yeni Gradle eski Android eklentisini bozar.
gradle_surumu() {
  local v agp
  v=$(sed -n 's/^distributionUrl=.*gradle-\([0-9][0-9.]*\)-.*\.zip.*/\1/p' gradle/wrapper/gradle-wrapper.properties 2>/dev/null | head -n 1)
  if [ -z "$v" ]; then
    agp=$(find . -maxdepth 4 \( -name '*.gradle' -o -name '*.gradle.kts' -o -name 'libs.versions.toml' \) -type f -exec cat {} + 2>/dev/null |
      sed -nE "s/.*com\.android\.tools\.build:gradle:([0-9]+)\..*/\1/p; s/.*com\.android\.(application|library)[\"')]*[[:space:]]*version[[:space:]]*[\"']([0-9]+)\..*/\2/p; s/^[[:space:]]*(agp|androidGradlePlugin|android-gradle-plugin)[[:space:]]*=[[:space:]]*[\"']([0-9]+)\..*/\2/p" | head -n 1)
    case "$agp" in 7) v=7.6.4 ;; 9) v=9.5.0 ;; *) v=8.14.3 ;; esac
  fi
  echo "$v"
}
gradle_hazirla() {
  local v dir zip
  v=$(gradle_surumu)
  dir="$HOME/Library/Caches/elmakurdu/gradle"; zip="$dir/gradle-$v.zip"
  GRADLE_BIN="$dir/gradle-$v/bin/gradle"
  [ -x "$GRADLE_BIN" ] && return 0
  mkdir -p "$dir"; rm -rf "$dir/gradle-$v"
  say "Gradle $v indiriliyor (yalnızca ilk seferde)"
  run curl -fL --retry 3 -sS -o "$zip" "https://services.gradle.org/distributions/gradle-$v-bin.zip" || fail "Gradle $v indirilemedi (internet bağlantısını kontrol edin)"
  run unzip -q -o "$zip" -d "$dir" || fail "Gradle $v açılamadı"
  rm -f "$zip"
}

# Android projesi Rust (cargo) kullanıyorsa gerekli araçları hazırlar (buildRust, cargo-ndk, rust-android-gradle).
android_rust_hazirla() {
  local uses=0
  find . -maxdepth 4 -name Cargo.toml -not -path '*/node_modules/*' -not -path '*/target/*' 2>/dev/null | grep -q . && uses=1
  [ "$uses" = 1 ] || return 0
  say "Rust bileşenleri hazırlanıyor"
  need cargo "Bu proje Rust içeriyor ama Rust kurulu değil. Terminal'de: curl https://sh.rustup.rs -sSf | sh"
  if command -v rustup >/dev/null 2>&1; then
    run rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android i686-linux-android \
      || fail "Rust Android hedefleri eklenemedi (rustup target add ...)"
  else
    echo "! rustup yok; Android hedefleri elle eklenmeli" >>"$log"
  fi
  # NDK: yoksa sdkmanager ile kur, sonra cargo'nun göreceği ortam değişkenlerini ver
  local ndk sm
  ndk="${ANDROID_NDK_HOME:-}"
  [ -d "$ndk" ] || ndk=$(ls -d "$ANDROID_HOME"/ndk/* 2>/dev/null | sort -V | tail -n 1)
  if [ -z "$ndk" ] || [ ! -d "$ndk" ]; then
    sm=$(command -v sdkmanager || ls "$ANDROID_HOME"/cmdline-tools/*/bin/sdkmanager 2>/dev/null | tail -n 1)
    [ -n "$sm" ] || fail "Android NDK yok ve sdkmanager bulunamadı. Terminal'de: sdkmanager --install \"ndk;27.2.12479018\""
    say "Android NDK indiriliyor (yalnızca ilk seferde)"
    yes | "$sm" --licenses >>"$log" 2>&1
    run "$sm" --install "ndk;27.2.12479018" || fail "NDK kurulamadı"
    ndk=$(ls -d "$ANDROID_HOME"/ndk/* 2>/dev/null | sort -V | tail -n 1)
  fi
  export ANDROID_NDK_HOME="$ndk" ANDROID_NDK_ROOT="$ndk" NDK_HOME="$ndk"
  say "Android NDK: $ndk"
  local bin="$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin"   # NDK macOS'ta hem Intel hem Apple Silicon için bu klasörü kullanır
  if [ -d "$bin" ]; then
    export PATH="$bin:$PATH"
    local api=24
    export CC_aarch64_linux_android="$bin/aarch64-linux-android$api-clang" AR_aarch64_linux_android="$bin/llvm-ar" \
      CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$bin/aarch64-linux-android$api-clang" \
      CC_armv7_linux_androideabi="$bin/armv7a-linux-androideabi$api-clang" AR_armv7_linux_androideabi="$bin/llvm-ar" \
      CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER="$bin/armv7a-linux-androideabi$api-clang" \
      CC_x86_64_linux_android="$bin/x86_64-linux-android$api-clang" AR_x86_64_linux_android="$bin/llvm-ar" \
      CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER="$bin/x86_64-linux-android$api-clang" \
      CC_i686_linux_android="$bin/i686-linux-android$api-clang" AR_i686_linux_android="$bin/llvm-ar" \
      CARGO_TARGET_I686_LINUX_ANDROID_LINKER="$bin/i686-linux-android$api-clang"
  fi
  if grep -rqs 'cargo ndk\|cargo-ndk' . --include='*.gradle' --include='*.kts' 2>/dev/null && ! command -v cargo-ndk >/dev/null 2>&1; then
    run cargo install cargo-ndk || fail "cargo-ndk kurulamadı"
  fi
}

build_android() {
  say "Proje türü: Android"
  cd "$1" || fail "Klasöre girilemedi"
  android_env
  android_rust_hazirla
  # Başka bilgisayardan kalan SDK yolu derlemeyi bozar
  local sdk
  sdk=$(sed -n 's/^sdk\.dir=//p' local.properties 2>/dev/null)
  if [ -n "$sdk" ] && [ ! -d "$sdk" ]; then
    say "local.properties içindeki geçersiz sdk.dir düzeltiliyor"
    echo "sdk.dir=$ANDROID_HOME" > local.properties
  fi
  find . -type f -name '*.apk' -path '*/build/outputs/*' -delete 2>/dev/null
  if [ -f gradlew ]; then
    runfail /bin/bash ./gradlew assembleDebug --console=plain --build-cache --parallel
  else
    gradle_hazirla
    runfail "$GRADLE_BIN" assembleDebug --console=plain --build-cache --parallel
  fi
  pick_apk "$PWD"
}

build_flutter_apk() {
  say "Proje türü: Flutter (Android)"
  cd "$1" || fail "Klasöre girilemedi"
  need flutter "Flutter kurulu değil (flutter bulunamadı)"
  android_env
  runfail flutter build apk --debug
  pick_apk "$PWD/build"
}

build_react_native() {
  say "Proje türü: React Native (Android)"
  cd "$1" || fail "Klasöre girilemedi"
  local pm; pm=$(pick_pm); need "$pm" "Node.js kurulu değil ($pm bulunamadı)"
  install_deps "$pm"
  build_android "$PWD/android"
}

# ---------- Flutter ----------
build_flutter() {
  say "Proje türü: Flutter"
  cd "$1" || fail "Klasöre girilemedi"
  need flutter "Flutter kurulu değil (flutter bulunamadı)"
  runfail flutter build macos --release
  result=$(find build/macos/Build/Products/Release -maxdepth 1 -name '*.app' -type d | head -n 1)
  [ -n "$result" ] && result="$PWD/$result"
}

# ---------- Tauri ----------
build_tauri() {
  say "Proje türü: Tauri"
  cd "$1" || fail "Klasöre girilemedi"
  if [ -f package.json ]; then
    pm=$(pick_pm); need "$pm" "Node.js kurulu değil ($pm bulunamadı)"
    install_deps "$pm"
    if ! run npx --no-install tauri build --bundles app; then
      run cargo tauri build --bundles app || fail "Tauri derlemesi başarısız"
    fi
  else
    need cargo "Rust kurulu değil (cargo bulunamadı)"
    run cargo tauri build --bundles app || fail "Tauri derlemesi başarısız (cargo-tauri kurulu mu?)"
  fi
  result=$(find . ../target -maxdepth 6 -path '*bundle/macos/*.app' -type d -prune -newer "$marker" 2>/dev/null | head -n 1)
  [ -n "$result" ] && result="$(cd "$(dirname "$result")" && pwd)/$(basename "$result")"
}

# ---------- Electron ----------
build_electron() {
  say "Proje türü: Electron"
  cd "$1" || fail "Klasöre girilemedi"
  pm=$(pick_pm); need "$pm" "Node.js kurulu değil ($pm bulunamadı)"
  install_deps "$pm"
  if grep -Eq '"build"[[:space:]]*:' package.json; then
    run "$pm" run build || say "UYARI: build betiği başarısız, paketleme deneniyor"
  fi
  result=$(newest_app "$PWD" 4)
  if [ -z "$result" ]; then
    local name arch
    name=$(json_get productName package.json); [ -n "$name" ] || name=$(json_get name package.json)
    [ -n "$name" ] || name=$(basename "$PWD")
    arch=x64; [ "$(uname -m)" = arm64 ] && arch=arm64
    runfail npx --yes @electron/packager "$PWD" "$name" --platform=darwin --arch="$arch" \
      --out "$out/paket" --overwrite --ignore='^/(\.git|\.github)($|/)'
    result=$(find "$out/paket" -maxdepth 2 -name '*.app' -type d | head -n 1)
  fi
}

# ---------- Xcode ----------
build_xcode() {
  say "Proje türü: Xcode"
  local container="$1" kind="$2" name schemes scheme
  need xcodebuild "Xcode kurulu değil (xcodebuild bulunamadı)"
  name=$(basename "$container"); name=${name%.*}
  cd "$(dirname "$container")" || fail "Klasöre girilemedi"
  schemes=$(xcodebuild -list "$kind" "$container" 2>>"$log" </dev/null \
    | awk '/Schemes:/{f=1;next} f&&NF{sub(/^[ \t]+/,"");print} f&&!NF{exit}')
  scheme=$(printf '%s\n' "$schemes" | grep -Fx "$name" | head -n 1)
  [ -n "$scheme" ] || scheme=$(printf '%s\n' "$schemes" | grep -v '^Pods-' | head -n 1)
  [ -n "$scheme" ] || fail "Xcode projesinde şema bulunamadı"
  local args=("$kind" "$container" -scheme "$scheme" -configuration Release
    -destination 'generic/platform=macOS' -derivedDataPath "$cache/dd"
    -skipPackagePluginValidation -skipMacroValidation
    CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
    COMPILER_INDEX_STORE_ENABLE=NO)
  rm -rf "$cache/dd/Build/Products"
  # Önce yalnızca arm64 (daha hızlı); olmazsa temiz ve evrensel derleme
  if ! run xcodebuild "${args[@]}" ARCHS=arm64 build; then
    say "arm64 derlemesi başarısız, temiz derleme deneniyor"
    rm -rf "$cache/dd"
    runfail xcodebuild "${args[@]}" build
  fi
  result=$(find "$cache/dd/Build/Products/Release" -maxdepth 1 -name '*.app' -type d 2>/dev/null | head -n 1)
  [ -n "$result" ] || result=$(find "$cache/dd/Build/Products" -maxdepth 2 -name '*.app' -type d 2>/dev/null | head -n 1)
}

# Çalıştırılabilir dosyayı .app paketine sarar ($1 = dosya, $2 = isteğe bağlı uygulama adı)
make_app() {
  local exe="$1" name="${2:-$(basename "$1")}" app
  app="$out/$name.app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$exe" "$app/Contents/MacOS/$name"
  [ -n "${bin:-}" ] && find "$bin" -maxdepth 1 -name '*.bundle' -exec cp -R {} "$app/Contents/Resources/" \; 2>/dev/null
  local icon iconkey=""
  icon=$(find . -maxdepth 3 -name '*.icns' -not -path './.build/*' 2>/dev/null | head -n 1)
  if [ -n "$icon" ]; then cp "$icon" "$app/Contents/Resources/AppIcon.icns"; iconkey="<key>CFBundleIconFile</key><string>AppIcon</string>"; fi
  local bid; bid=$(printf '%s' "$name" | tr -cd 'A-Za-z0-9')
  cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleIdentifier</key><string>github.idrisokys.elmakurdu.$bid</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
$iconkey
</dict></plist>
EOF
  result="$app"
}

# ---------- Swift Package ----------
# swift'i (gerekirse başka bir Xcode araç zinciriyle) çalıştırır.
SWIFT_DEV=""
swift_run() { env ${SWIFT_DEV:+"DEVELOPER_DIR=$SWIFT_DEV"} swift "$@"; }

# Kurulu Swift sürümü (ör. 6.1)
swift_ver() { swift --version 2>/dev/null | sed -nE 's/.*Swift version ([0-9]+\.[0-9]+).*/\1/p' | head -n 1; }

# Mevcut dizinde derlemeyi dener; "tools version" uyumsuzluğu için yedek yollar uygular.
swiftpm_compile() {
  SWIFT_DEV=""
  if run swift_run build -c release --scratch-path "$cache/sp"; then return 0; fi
  if ! grep -q 'Swift tools version' "$log"; then
    say "Önbellek temizleniyor, yeniden deneniyor"
    rm -rf "$cache/sp"
    run swift_run build -c release --scratch-path "$cache/sp"; return
  fi

  # 1) Mac'teki diğer Xcode'ları dene (en yeni sürüm önce)
  local x dev
  while IFS= read -r x; do
    [ -n "$x" ] || continue
    dev="$x/Contents/Developer"
    [ -x "$dev/usr/bin/swift" ] || continue
    SWIFT_DEV="$dev"
    if run swift_run build -c release --scratch-path "$cache/sp"; then return 0; fi
  done < <(ls -d /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app 2>/dev/null | sort -r)
  SWIFT_DEV=""

  # 2) Kaynağın kopyasında tools-version satırını kurulu sürüme indir ve yeniden dene
  local v copy
  v=$(swift_ver); [ -n "$v" ] || return 1
  copy="$out/kopya/$(basename "$PWD")"
  rm -rf "$out/kopya"; mkdir -p "$copy"
  ditto "$PWD" "$copy" || return 1
  rm -rf "$copy/.build"
  sed -E -i '' "1,5s#^(//[[:space:]]*swift-tools-version:?[[:space:]]*)[0-9][0-9.]*#\\1$v#" "$copy/Package.swift"
  echo "--- tools-version $v'e indirildi, yeniden deneniyor ---" >> "$log"
  cd "$copy" || return 1
  rm -rf "$cache/sp"
  run swift_run build -c release --scratch-path "$cache/sp"
}

# Swift paketine bağlanan Rust kütüphanelerini (staticlib/cdylib) önce derler.
build_rust_libs() {
  local ct d found=0
  while IFS= read -r ct; do
    [ -n "$ct" ] || continue
    grep -Eq 'staticlib|cdylib' "$ct" || continue
    d=$(dirname "$ct")
    if [ "$found" = 0 ]; then
      need cargo "Bu proje Rust kütüphanesi içeriyor ama Rust kurulu değil. Terminal'de: curl https://sh.rustup.rs -sSf | sh"
      found=1
    fi
    command -v rustup >/dev/null 2>&1 && run rustup target add aarch64-apple-darwin
    ( cd "$d" && run cargo build --release --target aarch64-apple-darwin ) \
      || fail "Rust kütüphanesi derlenemedi: $(basename "$d")"
  done < <(find . -maxdepth 4 -name Cargo.toml -not -path '*/target/*' -not -path '*/.build/*' -not -path '*/node_modules/*' 2>/dev/null | sort)
}

build_swiftpm() {
  say "Proje türü: Swift Package"
  cd "$1" || fail "Klasöre girilemedi"
  need swift "Swift araçları kurulu değil (swift bulunamadı)"
  build_rust_libs
  swiftpm_compile || fail "Swift derlemesi başarısız. Ayrıntı için canlı pencereye bakın (kurulu Swift: $(swift_ver))."
  local bin exe name app
  bin=$(swift_run build -c release --scratch-path "$cache/sp" --show-bin-path 2>>"$log" </dev/null)
  name=$(basename "$PWD")
  exe=$(find "$bin" -maxdepth 1 -type f -perm -u+x ! -name '*.*' ! -name '*Tests*' 2>/dev/null | grep -F "/$name" | head -n 1)
  [ -n "$exe" ] || exe=$(find "$bin" -maxdepth 1 -type f -perm -u+x ! -name '*.*' ! -name '*Tests*' 2>/dev/null | head -n 1)
  [ -n "$exe" ] || fail "Swift paketinde çalıştırılabilir hedef bulunamadı"
  make_app "$exe" "${2:-}"
}

# ---------- build.sh ----------
build_script() {
  say "Proje türü: build.sh"
  cd "$1" || fail "Klasöre girilemedi"
  run /bin/bash ./build.sh || true
  result=$(newest_app "$PWD" 4)
}

# ---------- Düz .swift dosyaları ----------
build_swiftfiles() {
  say "Proje türü: Swift dosyaları"
  cd "$1" || fail "Klasöre girilemedi"
  need swiftc "Swift araçları kurulu değil (swiftc bulunamadı)"
  local name exe="$out/exe"
  name=$(basename "$PWD"); case $name in elmakurdu.*) name="${hint:-uygulama}";; esac
  name=$(printf '%s' "$name" | sed -E 's/_[0-9]+$//; s/[-_ ]?(main|master)$//')
  local files=() f
  while IFS= read -r f; do files+=("$f"); done < <(find . -maxdepth 2 -name '*.swift' -not -path './.build/*' -not -name 'Package.swift')
  run swiftc -O -wmo -target arm64-apple-macos15.0 -o "$exe" "${files[@]}" \
    || run swiftc -O -wmo -parse-as-library -target arm64-apple-macos15.0 -o "$exe" "${files[@]}" \
    || fail "Swift derlemesi başarısız"
  make_app "$exe" "$name"
}

# ---------- AppleScript ----------
build_applescript() {
  say "Proje türü: AppleScript"
  cd "$1" || fail "Klasöre girilemedi"
  local f name
  f=$(find . -maxdepth 2 \( -name '*.applescript' -o -name '*.scpt' \) 2>/dev/null | grep -F "/$(basename "$PWD")." | head -n 1)
  [ -n "$f" ] || f=$(find . -maxdepth 2 \( -name '*.applescript' -o -name '*.scpt' \) 2>/dev/null | head -n 1)
  [ -n "$f" ] || return 0
  name=$(basename "$f"); name=${name%.*}
  runfail osacompile -o "$out/$name.app" "$f"
  result="$out/$name.app"
}

# ---------- Tür tespiti ----------
# $1 klasörde proje var mı? Varsa derler ve 0 döner.
try_dir() {
  local d="$1" c
  if [ -f "$d/pubspec.yaml" ] && [ -d "$d/macos" ]; then build_flutter "$d"; return 0; fi
  if [ -f "$d/pubspec.yaml" ] && [ -d "$d/android" ]; then build_flutter_apk "$d"; return 0; fi
  if [ -f "$d/package.json" ] && grep -q '"react-native"' "$d/package.json" && [ -d "$d/android" ]; then
    build_react_native "$d"; return 0
  fi
  if [ -f "$d/src-tauri/tauri.conf.json" ] || [ -f "$d/tauri.conf.json" ]; then
    build_tauri "$d"; return 0
  fi
  if [ -f "$d/package.json" ] && grep -q '"electron' "$d/package.json"; then build_electron "$d"; return 0; fi
  if is_android "$d"; then build_android "$d"; return 0; fi
  for kind in workspace project; do
    case $kind in workspace) pat='*.xcworkspace'; flag=-workspace;; project) pat='*.xcodeproj'; flag=-project;; esac
    for depth in 1 2; do
      c=$(find "$d" -mindepth "$depth" -maxdepth "$depth" -name "$pat" -type d \
        -not -path '*/node_modules/*' -not -path '*/Pods/*' -not -path '*/.build/*' \
        -not -path '*.xcodeproj/*' -not -path '*/Carthage/*' 2>/dev/null | sort | head -n 1)
      if [ -n "$c" ]; then build_xcode "$c" "$flag"; return 0; fi
    done
  done
  if [ -f "$d/Package.swift" ]; then build_swiftpm "$d"; return 0; fi
  if [ -f "$d/build.sh" ]; then build_script "$d"; [ -n "$result" ] && return 0; fi
  if [ -n "$(find "$d" -maxdepth 2 -name '*.swift' -not -name Package.swift 2>/dev/null | head -n 1)" ]; then
    build_swiftfiles "$d"; return 0
  fi
  if [ -n "$(find "$d" -maxdepth 2 \( -name '*.applescript' -o -name '*.scpt' \) 2>/dev/null | head -n 1)" ]; then
    build_applescript "$d"; [ -n "$result" ] && return 0
  fi
  return 1
}

say "Proje türü aranıyor: $src"
# Önce klasörün kendisi, sonra bir alt seviyedeki klasörler (zip'ten çıkmış sarmalayıcı klasör için)
if ! try_dir "$src"; then
  for sub in "$src"/*/; do
    [ -d "$sub" ] || continue
    case "$(basename "$sub")" in node_modules|.git|build|dist) continue;; esac
    if try_dir "${sub%/}"; then break; fi
  done
fi

[ -n "$result" ] && [ -e "$result" ] || fail "Derlenen uygulama bulunamadı (proje türü desteklenmiyor olabilir)"
say "Derleme bitti (${SECONDS} sn): $(basename "$result")"
printf '%s\n' "$result"
