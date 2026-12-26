# Elmakurdu · Appleworm

[Türkçe](#elmakurdu) · [English](#appleworm)

# Elmakurdu

Elmakurdu bir sürükle-bırak uygulama kurucusudur. Yalnız **macOS 15 ve üzeri, Apple Silicon** Mac’lerde çalışır.

## Özellikler

- `.app`, `.dmg`, `.zip` ve `.pkg` dosyalarını kurar. İç içe zip’leri açar.
- Kaynak kod klasörünü derler. Desteklenen türler: Flutter, Tauri, Electron, Xcode, Swift Package, AppleScript, Android.
- Android projesinden debug APK üretir. APK’yı `Downloads` klasörüne kopyalar. Telefon bağlıysa APK’yı yükler.
- İşlemi ve hataları canlı bir pencerede gösterir. Günlük dosyası: `~/Library/Logs/elmakurdu.log`

**Dikkat:** Aynı adlı uygulama varsa Elmakurdu onu onay istemeden kapatır ve siler.

## Kurulum

1. [Releases](../../releases/latest) sayfasından `elmakurdu-macOS.zip` dosyasını indirin.
2. Zip dosyasını açın.
3. `elmakurdu.app` dosyasını `/Applications` klasörüne taşıyın.
4. macOS uyarı verirse Terminal’de şu komutu çalıştırın: `xattr -cr /Applications/elmakurdu.app`

Kaynaktan kurmak için:

```bash
git clone https://github.com/idrisokys/elmakurdu.git
cd elmakurdu
./Olustur.command
```

## Kullanım

Dosyayı veya klasörü uygulama simgesinin üzerine bırakın. İstenirse yönetici şifresini girin.

## Güvenlik

Elmakurdu, verdiğiniz dosyaların karantina işaretini kaldırır. Böylece Gatekeeper kontrolü atlanır. Yalnız güvendiğiniz dosyaları kullanın.

# Appleworm

Appleworm is a drag-and-drop app installer. It runs only on **Apple Silicon Macs with macOS 15 or later**.

Finder shows the name as Appleworm on an English Mac. The file name stays `elmakurdu.app`. The app shows its messages in Turkish.

## Features

- It installs `.app`, `.dmg`, `.zip` and `.pkg` files. It opens nested zip files.
- It builds source code folders. Supported types: Flutter, Tauri, Electron, Xcode, Swift Package, AppleScript, Android.
- It builds a debug APK from an Android project. It copies the APK to `Downloads`. It installs the APK on a connected phone.
- It shows the progress and errors in a live window. Log file: `~/Library/Logs/elmakurdu.log`

**Caution:** If an app with the same name exists, Appleworm closes and deletes it without confirmation.

## Installation

1. Download `elmakurdu-macOS.zip` from [Releases](../../releases/latest).
2. Open the zip file.
3. Move `elmakurdu.app` to `/Applications`.
4. If macOS shows a warning, run this command in Terminal: `xattr -cr /Applications/elmakurdu.app`

To build from source:

```bash
git clone https://github.com/idrisokys/elmakurdu.git
cd elmakurdu
./Olustur.command
```

## Use

Drop a file or folder on the app icon. Enter the administrator password if the app asks for it.

## Security

Appleworm removes the quarantine flag from your files. This bypasses the Gatekeeper check. Use only files that you trust.

# Sürüm yayınlama · Releases

`main` veya `master` dalına her push, derleme ve test başarılıysa bir Release oluşturur. Release istemiyorsanız commit mesajına `[skip release]` yazın. Sürüm numarasının başı `version.env` dosyasındadır.

Each push to `main` or `master` creates a release if the build and test pass. To skip the release, add `[skip release]` to the commit message. `version.env` sets the first part of the version number.

Lisans / License: MIT, [LICENSE](LICENSE)
