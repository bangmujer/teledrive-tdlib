# TeleDrive (tanpa backend)

TeleDrive versi tanpa backend: app login langsung ke Telegram memakai
[TDLib](https://core.telegram.org/tdlib), lalu memakai grup privat
**TeleDrive Storage** (dengan topics General, Image, Document, Audio,
Archive, Video, Other) sebagai storage. File lama di grup langsung tampil,
upload/download file besar sampai 2 GB.

- **iOS**: native SwiftUI (`ios/`), TDLib lewat
  [Swiftgram/TDLibFramework](https://github.com/Swiftgram/TDLibFramework) (SPM),
  proyek digenerate XcodeGen, IPA unsigned via GitHub Actions, install via TrollStore.
- **Android**: native Kotlin (menyusul di `android/`).

## Login

1. Ambil **API ID** dan **API Hash** dari [my.telegram.org](https://my.telegram.org)
   (API development tools).
2. Isi di layar setup pertama kali di app. Nilai itu tersimpan hanya di HP,
   tidak pernah masuk repo ini.
3. Login dengan nomor HP + kode OTP (+ password 2FA bila aktif).
   Session TDLib tersimpan lokal, sekali login saja.

## Build iOS

Workflow `.github/workflows/build-ipa.yml` berjalan di macOS runner:
install XcodeGen, generate proyek dari `ios/project.yml`, archive tanpa
codesign, kemas `.app` jadi IPA unsigned, upload sebagai artifact
`teledrive-unsigned-ipa`.

MIT © 2026 MJR
