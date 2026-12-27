<div align="center">

<img src="ios/Sources/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="128" alt="TeleDrive">

# TeleDrive

**Storage Telegram kamu, terorganisir — tanpa backend.**

Login langsung ke Telegram dari app lewat [TDLib](https://core.telegram.org/tdlib).
File tersimpan di grup forum privat atau Pesan Tersimpan akunmu sendiri,
bukan di server siapa pun.

[![Build IPA](https://github.com/bangmujer/teledrive-tdlib/actions/workflows/build-ipa.yml/badge.svg)](https://github.com/bangmujer/teledrive-tdlib/actions/workflows/build-ipa.yml)
[![Build APK](https://github.com/bangmujer/teledrive-tdlib/actions/workflows/build-apk.yml/badge.svg)](https://github.com/bangmujer/teledrive-tdlib/actions/workflows/build-apk.yml)
[![Release](https://img.shields.io/github/v/release/bangmujer/teledrive-tdlib?include_prereleases&label=release)](https://github.com/bangmujer/teledrive-tdlib/releases)
[![Platform](https://img.shields.io/badge/platform-iOS%20%7C%20Android-blue)](#download)

</div>

## Download

Build hijau terbaru otomatis terpublish ke
[rolling release `latest`](https://github.com/bangmujer/teledrive-tdlib/releases/tag/latest),
versi resmi ada di [Releases](https://github.com/bangmujer/teledrive-tdlib/releases).

- **iOS** — `TeleDrive-*.ipa` unsigned, install via TrollStore.
  Tab bar native liquid glass di iOS 26.
- **Android** — `TeleDrive-*.apk` debug, install langsung.
  Native Kotlin + Jetpack Compose, Material 3.

## Cara pakai

1. Ambil **API ID** dan **API Hash** dari
   [my.telegram.org](https://my.telegram.org) → *API development tools*.
   Buat sendiri untuk akunmu, jangan bagikan API Hash ke siapa pun.
2. Isi di layar setup TeleDrive, lalu login nomor HP + kode OTP
   (+ password 2FA bila aktif). Ini membuat sesi Telegram penuh di HP ini —
   hanya lanjutkan di perangkat yang kamu percaya.
3. Pilih storage:
   - **Buat grup baru** — grup forum privat *TeleDrive Storage* + topics
     Image, Document, Audio, Archive, Video, Other dibuat otomatis.
   - **Pilih grup saya** — grup milik sendiri, atau grup forum tempat kamu
     admin. Grup yang cuma kamu gabungi tidak ditawarkan.
   - **Pesan Tersimpan** — tanpa grup, kategori dibaca dari tipe file.
     File yang bukan dari TeleDrive tidak bisa dihapus dari app.
4. File lama di grup langsung tampil. Upload/download sampai 2 GB per file.

## Fitur

- Beranda / Kategori / Transfer / Pengaturan, cari, filter, urutkan,
  tampilan list/grid, tema terang/gelap, baris kompak
- Folder virtual, favorit, terakhir dibuka, simpan offline,
  smart collection, deteksi file duplikat
- Multi-select: favorit/download/hapus batch
- Antrean transfer persisten + retry upload, progres download + batal
- Kesehatan storage + bersihkan cache per kategori
- Backup/restore metadata lokal (tanpa kredensial)
- Migrasi antar-storage tanpa menghapus file lama
- Profil Telegram di Pengaturan: foto asli, nomor tersamar, sesi aktif
- Preview gambar, buka/bagikan file terdownload

## Keamanan

- Tanpa backend, tanpa analytics, tanpa akun TeleDrive.
- API ID/Hash + kunci enkripsi database TDLib tersimpan di
  Keychain iOS / Android Keystore di HP ini, tidak pernah masuk repo.
- Database TDLib terenkripsi kunci acak 32 byte.
- Kunci aplikasi biometrik/PIN opsional, penutup privasi di app switcher.
- Logout menghapus sesi + data lokal; file di Telegram tetap ada.
  Hapus file di app menghapus pesannya di Telegram.
- Upload antre satu per satu, batas 2 GB divalidasi sebelum kirim,
  flood wait Telegram ditampilkan apa adanya.
- Folder virtual/favorit/offline bersifat lokal per HP, tidak tersinkron
  antarperangkat.

## Build sendiri

- **iOS** (`ios/`) — SwiftUI, TDLib lewat
  [Swiftgram/TDLibFramework](https://github.com/Swiftgram/TDLibFramework) (SPM),
  proyek digenerate XcodeGen (`ios/project.yml`), IPA unsigned via
  GitHub Actions runner macOS 26.
- **Android** (`android/`) — Kotlin Compose, TDLib prebuilt AAR
  `io.github.tdlib-android:core`, APK debug via GitHub Actions.

Setiap build hijau di `main` otomatis mengupload IPA/APK ke rolling
release `latest`. Release versi resmi dibuat dari tag versi.

## Lisensi

MIT © 2026 MJR
