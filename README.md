[@andrebejo024-big](https://github.com/andrebejo024-big).

| Nama | Nur Faatihah Ashar] |
| NIM | V126241002 |
| Mata Kuliah | Mobile SIG |
| Program Studi | Penginderaan Jauh dan Sistem Informasi Geografis

# GeoMap Mobile

Aplikasi GIS survei lapangan **offline-first** berbasis **Flutter (Dart 3)** dengan penyimpanan lokal **SQLite (`sqflite`)**, peta interaktif **`flutter_map`** (+ dukungan tile offline **MBTiles**), transformasi koordinat **`proj4dart`**, serta sinkronisasi cloud opsional via **Supabase**.

## Fitur Utama
1. **Peta Kerja & Digitasi Lapangan**:
   - Mode geser/pilih, digitasi ketuk peta, digitasi crosshair, dan perekaman jalur GPS aktif.
   - Ukur jarak dan luas geodesik (Haversine & Chamberlain-Duquette); fitur snapping tidak tersedia.
   - Telemetri GPS terpisah (`ValueListenableBuilder`) agar peta tidak rebuild setiap detik.
2. **Manajemen Folder & Layer Hierarkis**:
   - Struktur folder bersarang, urutkan ulang layer, ubah warna simbologi dan pratinjau opasitas langsung.
   - Soft delete rekursif ke **Recycle Bin** beserta pemulihan dan hapus permanen khusus Admin.
3. **Impor & Ekspor Multi-Format (Background Isolate)**:
   - Impor: GeoJSON, KML, KMZ (batas keamanan arsip 50 MB), CSV, GPX, Shapefile ZIP, GeoPackage (`.gpkg`), dan footprint GeoTIFF (`.tif`/`.tfw`).
   - Transformasi CRS sumber ke WGS84 dijalankan **sebelum** validasi & deteksi duplikat berbasis grid spasial (`_SpatialGridIndex`).
   - Ekspor: GeoJSON, KML (`MultiGeometry`), GPX, CSV (dengan kolom `wkt`), Shapefile ZIP, dan GeoPackage.
4. **Sinkronisasi Offline-First, Riwayat Versi & Backup**:
   - Antrean sinkronisasi lokal (`sync_queue`), deteksi konflik versi server vs lokal, dan resolusi konflik.
   - Snapshot riwayat versi fitur (`feature_versions`) serta backup & pemulihan ZIP (termasuk foto geotagging).
5. **Rekap dan Anggota Tim**:
   - Rekap jumlah dan ukuran fitur, foto geotag, wilayah kerja per username, serta ekspor laporan PDF dan Excel.
   - Ekspor Excel memuat atribut polygon; laporan juga dapat mengekspor feature ke GeoJSON/KML/Shapefile/GeoPackage dan foto geotag sebagai PNG.
   - Undangan anggota dapat memakai QR P2P langsung antarperangkat; Supabase tetap opsional untuk sinkronisasi cloud.
6. **Setelan dan Pemulihan**:
   - Backup ZIP, Recycle Bin fitur/folder/layer/proyek, serta ekspor keseluruhan tersedia dari Setelan.
   - Foto geotag ditampilkan sebagai ikon langsung di peta tanpa halaman media terpisah.
7. **GPS Android**:
   - Geolocator menyediakan koordinat, elevasi, akurasi, dan kecepatan; jumlah satelit tidak dijamin tersedia.
   - Pada Android, `MainActivity` menggunakan `GnssStatus.Callback` melalui MethodChannel. Jika callback tidak tersedia atau perangkat tidak mendukung API, bar GPS menampilkan `-` untuk satelit.
8. **P2P Offline-First**:
   - Admin membagikan QR proyek; anggota memindai QR dari layar login dan membuat kredensial lokal sendiri.
   - Perangkat admin menjadi peer yang melayani transfer langsung sementara. Payload proyek dan foto dienkripsi AES-GCM memakai kunci undangan; kata sandi anggota tidak dikirim.
   - Perubahan disimpan lokal saat offline dan perangkat anggota mencoba sinkronisasi otomatis setiap 30 detik saat admin dapat dijangkau. Status sinkronisasi tampil di bar bawah peta.

## Cara Menjalankan di Windows
1. Pastikan **Git**, **Flutter SDK**, **Android Studio / Android SDK**, dan **Java JDK 17** sudah terpasang. Periksa konfigurasi Flutter dengan:
   ```powershell
   flutter doctor
   ```
2. Clone repository dan masuk ke folder proyek:
   ```powershell
   git clone https://github.com/if44s/geomap_mobile.git
   cd geomap_mobile
   ```
   Folder konfigurasi Android sudah tersedia di repository, jadi tidak perlu menjalankan `flutter create`.
3. Unduh dependensi dan verifikasi kode:
   ```powershell
   flutter pub get
   flutter analyze
   flutter test
   ```
4. Hubungkan perangkat Android fisik dengan **USB debugging** aktif, lalu jalankan:
   ```powershell
   flutter devices
   flutter run
   ```
5. *(Opsional)* Untuk menggunakan sinkronisasi cloud Supabase, jalankan dengan `--dart-define`:
   ```powershell
   flutter run --dart-define=SUPABASE_URL=https://PROJECT.supabase.co --dart-define=SUPABASE_ANON_KEY=YOUR_ANON_KEY
   ```

## Deploy Pengelolaan Anggota Supabase

Jalankan `supabase/schema.sql` pada SQL Editor proyek Supabase untuk menerapkan kebijakan RLS per operasi/peran serta kebijakan bucket `survey-photos`. Admin memiliki akses penuh; anggota dapat membaca data proyek dan menulis data yang dibuatnya sendiri tanpa izin delete langsung.

Pembuatan akun surveyor, reset kata sandi, penonaktifan, dan penghapusan akses diproses oleh `supabase/functions/manage-project-member`. Akun yang membuat permintaan harus memiliki akses admin untuk proyek di server (`projects.owner_id` sama dengan UID Supabase atau memiliki baris admin aktif di `project_members`).

## Undangan Proyek P2P tanpa Supabase

Admin membuka **Anggota Tim Proyek > Undang via QR**. Anggota memilih **Gabung Proyek lewat QR P2P** pada layar login, memindai undangan, lalu membuat username dan kata sandi lokal. Perangkat admin perlu tetap menyala dan aplikasi tetap terbuka agar dapat menerima sinkronisasi. Kedua perangkat dapat bekerja offline; sinkronisasi dicoba ulang otomatis ketika koneksi langsung tersedia.

Pada jaringan yang sama, QR menggunakan alamat IPv4 perangkat admin. Untuk jaringan berbeda, admin harus memasukkan alamat yang dapat dirutekan dan mengatur port forwarding/firewall TCP **48573** menuju perangkat admin. Aplikasi tidak memakai server penyimpanan atau relay dan tidak dapat menembus NAT/firewall yang memblokir jalur langsung. Setiap pertukaran data dibatasi 20 MB, snapshot proyek 12 MB, dan transfer foto 8 MB; filter/subset data yang lebih kecil diperlukan jika batas ini terlampaui. Sinkronisasi konflik mengutamakan versi dengan waktu perubahan lebih baru.

1. Pasang Supabase CLI, masuk, dan tautkan proyek:
   ```powershell
   supabase login
   supabase link --project-ref PROJECT_REF
   ```
2. Atur domain email sintetis opsional dan deploy function:
   ```powershell
   supabase secrets set SYNTHETIC_EMAIL_DOMAIN=proyek.geomap.local
   supabase functions deploy manage-project-member
   ```
   `SUPABASE_SERVICE_ROLE_KEY` hanya digunakan oleh runtime Edge Function. Jangan pernah menambahkannya ke `--dart-define`, aplikasi, atau berkas konfigurasi Flutter.
3. Isi `SUPABASE_URL` dan `SUPABASE_ANON_KEY` untuk aplikasi seperti contoh `flutter run` di atas. Pembuatan anggota memerlukan koneksi internet, function ter-deploy, proyek yang tersedia di Supabase, dan sesi admin Supabase yang aktif.

Sinkronisasi menarik project, folder, layer, dan fitur per halaman maksimum 1.000 baris. Perubahan katalog dan fitur yang dihapus secara soft delete tetap dikirim; perbedaan versi yang tidak dapat dipastikan disimpan sebagai konflik lokal, tidak ditimpa otomatis.

## Migrasi Data Fitur Lama

Hierarki wilayah, cakupan survei, penugasan kerja, formulir dinamis, dan merge polygon telah dihapus dari aplikasi. Migrasi SQLite v12 mengarsipkan tabel lama sebagai `archived_regions`, `archived_tasks`, dan `archived_form_definitions`; `supabase/schema.sql` melakukan hal yang sama pada tabel cloud lama dan mencabut akses API pengguna biasa. Data tidak dihapus. Kolom wilayah lama pada fitur lokal/cloud juga dipertahankan, tetapi tidak lagi digunakan aplikasi.
