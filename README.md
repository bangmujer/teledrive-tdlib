# TeleDrive (tanpa backend)

TeleDrive versi tanpa backend: app login langsung ke Telegram memakai
[TDLib](https://core.telegram.org/tdlib), lalu memakai grup privat
**TeleDrive Storage** (dengan topics General, Image, Document, Audio,
Archive, Video, Other) sebagai storage. File lama di grup langsung tampil,
upload/download file besar sampai 2 GB.

- **iOS**: native SwiftUI (`ios/`), TDLib lewat
  [Swiftgram/TDLibFramework](https://github.com/Swiftgram/TDLibFramework) (SPM),
  proyek digenerate XcodeGen, IPA unsigned via GitHub Actions, install via TrollStore.
- **Android**: native Kotlin + Jetpack Compose (`android/`), TDLib prebuilt
  AAR `io.github.tdlib-android:core`, APK debug via GitHub Actions.
  Fitur dan keamanan cerminan iOS: tab Beranda/Kategori/Transfer/Pengaturan,
  kredensial terenkripsi Android Keystore, database TDLib terenkripsi,
  kunci aplikasi biometrik/PIN opsional.

## Login

1. Ambil **API ID** dan **API Hash** dari [my.telegram.org](https://my.telegram.org)
   (API development tools).
2. Isi di layar setup pertama kali di app. Nilai itu tersimpan di Keychain
   HP ini, tidak pernah masuk repo ini.
3. Login dengan nomor HP + kode OTP (+ password 2FA bila aktif).
   Session TDLib tersimpan lokal dengan database terenkripsi
   (kunci acak di Keychain), sekali login saja.

## Keamanan & UI

- UI native iOS polos (SwiftUI, SF Symbols, mode terang/gelap sistem),
  tab Beranda / Kategori / Transfer / Pengaturan.
- API ID/Hash + kunci enkripsi database TDLib di Keychain
  (`WhenUnlockedThisDeviceOnly`); tidak ada analytics/backend.
- Kunci aplikasi Face ID/PIN opsional di Pengaturan, penutup privasi
  di app switcher, logout menghapus sesi + data lokal (file di grup
  Telegram tetap ada), cache download bisa dibersihkan.
- Upload antre satu per satu (hindari flood wait), batas 2 GB
  divalidasi sebelum kirim, flood wait ditampilkan apa adanya.

## Build Android

Workflow `.github/workflows/build-apk.yml` berjalan di Ubuntu runner:
setup JDK 17 + Gradle, `gradle -p android assembleDebug`, upload artifact
`teledrive-debug-apk`. APK debug bisa langsung diinstall untuk tes pribadi.

## Build iOS

Workflow `.github/workflows/build-ipa.yml` berjalan di macOS runner:
install XcodeGen, generate proyek dari `ios/project.yml`, archive tanpa
codesign, kemas `.app` jadi IPA unsigned, upload sebagai artifact
`teledrive-unsigned-ipa`.

MIT © 2026 MJR

## Fitur v0.3.0 (iOS + Android)

- Folder virtual lokal + Smart Collection (PDF besar, bulan ini, arsip,
  file besar, favorit, terakhir dibuka, offline). Folder virtual hanya
  ada di HP itu, tidak tersinkron antarperangkat.
- Favorit, Terakhir Dibuka, Keep Offline (salinan dikelola app, aman dari
  pembersihan cache TDLib).
- Kesehatan Storage + deteksi duplikat (nama+ukuran+tipe sama).
- Backup/restore metadata lokal (tanpa kredensial/sesi).
- Multi-select: favorit/download/hapus massal.
- Transfer persisten: upload gagal/terputus bisa di-retry dari file staging.
- Filter lanjutan (ukuran, PDF, arsip, terdownload), tema terang/gelap,
  baris kompak, metadata inspector di detail file.

- Onboarding storage: akun yang belum punya grup TeleDrive Storage bisa
  membuat grup forum privat + topics standar otomatis dari app, atau
  memilih grup supergroup yang sudah ada (forum diaktifkan bila owner,
  topics yang kurang dilengkapi). Pilihan grup tersimpan di HP.
