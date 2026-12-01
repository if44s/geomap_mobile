# Checklist Uji GeoMap Mobile

Lakukan uji perangkat setelah menjalankan perintah validasi di README. Uji login anggota memerlukan proyek Supabase dan Edge Function `manage-project-member` yang sudah dikonfigurasi.

## A. Validasi Build
- [ ] `flutter pub get` selesai tanpa konflik dependensi.
- [ ] `flutter analyze` menghasilkan `No issues found!`.
- [ ] `flutter test` meluluskan test yang tersedia.
- [ ] Pada Windows, pastikan Developer Mode aktif sebelum build Android.

## B. Akses dan Setelan
- [ ] Masuk Survei Perorangan dan verifikasi peringatan kehilangan data ditampilkan pertama kali.
- [ ] Verifikasi mode Survei Perorangan hanya menampilkan Peta, Data, dan Setelan serta tidak melakukan sinkronisasi.
- [ ] Ubah tema Terang, Gelap, dan Ikuti Sistem; tutup dan buka aplikasi untuk memastikan pilihan tersimpan.
- [ ] Masuk dengan akun proyek dan verifikasi tab dibatasi sesuai peran.

## C. Peta, Digitasi, dan Foto
- [ ] Buat polygon, line, dan point; ketuk tiap fitur dan verifikasi nama, jenis, ukuran/koordinat, folder, kategori, surveyor, Ubah, dan Hapus.
- [ ] Gunakan tombol tambah untuk Polygon, Line, Point, Buffer, ukur jarak, dan ukur luas.
- [ ] Buat buffer dari titik tengah crosshair dan simpan hasilnya sebagai fitur.
- [ ] Simpan fitur tanpa folder maupun ke folder pilihan; verifikasi nama wajib dan atribut standar.
- [ ] Tambahkan foto geotag; ketuk ikon foto dan periksa waktu, koordinat, serta surveyor.
- [ ] Verifikasi bar GPS menampilkan koordinat, ketinggian, akurasi, dan `-` jika jumlah satelit tidak tersedia.
- [ ] Jalankan aplikasi Android fisik dan pastikan `MainActivity` memperoleh satelit GNSS; bar tetap boleh menampilkan `-` pada emulator atau perangkat tanpa API GNSS.
- [ ] Pastikan tidak ada halaman Geotagging terpisah; foto hanya tampil sebagai ikon pada peta.

## D. Data dan Ekspor
- [ ] Menu Data menampilkan daftar fitur dan pencarian sederhana.
- [ ] Ketuk fitur lalu ekspor GeoJSON, KML, CSV, GPX, Shapefile, dan GeoPackage.
- [ ] Hapus fitur/folder dan pulihkan dari Recycle Bin; pastikan penghapusan permanen meminta konfirmasi admin.
- [ ] Buat dan pulihkan Backup ZIP yang menyertakan foto geotag.

## E. Rekap Hasil Survei
- [ ] Verifikasi ringkasan total fitur, jumlah/luas polygon, jumlah/panjang line, point, dan foto geotag.
- [ ] Verifikasi rekap per username menampilkan nama, wilayah kerja, jumlah geometri, total luas/panjang, foto, dan aktivitas terakhir.
- [ ] Filter username dan rentang tanggal; ketuk baris untuk melihat daftar fitur username tersebut.
- [ ] Pastikan surveyor hanya dapat melihat rekap dan fitur miliknya.
- [ ] Ekspor rekap ke PDF dan Excel dan periksa ringkasan serta tabel per username.

## F. Anggota Tim dan Edge Function
- [ ] Deploy Edge Function mengikuti README; verifikasi service-role hanya berada di secrets server.
- [ ] Admin membuat beberapa username unik, nama lengkap, kata sandi awal, dan wilayah kerja.
- [ ] Login surveyor menggunakan username, ID proyek, dan kata sandi dari perangkat lain.
- [ ] Uji reset kata sandi, nonaktif/aktif, serta hapus akses.
- [ ] Tanpa konfigurasi, koneksi, atau sesi Supabase admin, pastikan aplikasi menampilkan pesan bahwa pengelolaan akun memerlukan server dan tidak membuat akun lokal palsu.

## G. RLS dan Sinkronisasi
- [ ] Jalankan `supabase/schema.sql` dua kali; verifikasi kebijakan dapat diterapkan ulang tanpa duplikasi.
- [ ] Dengan akun surveyor, uji baca data proyek, insert/update data miliknya, serta pastikan delete langsung dan perubahan data anggota ditolak.
- [ ] Verifikasi foto dapat diunggah pada jalur `<project_id>/<feature_id>/<photo_id>.jpg`, dan akses proyek lain ditolak.
- [ ] Sinkronkan lebih dari 1.000 fitur/folder/layer dan pastikan semua halaman terambil.
- [ ] Buat kegagalan pada satu item antrean; pastikan item berikutnya tetap diproses dan item gagal memiliki status serta pesan error.
- [ ] Ubah satu data pada dua perangkat sebelum sinkronisasi; pastikan konflik tercatat dan tidak ada versi yang menimpa versi lain secara diam-diam.
- [ ] Tarik fitur dengan layer induk yang belum lokal; pastikan layer katalog tersedia sebelum fitur dimasukkan.

## H. Migrasi dan Fitur yang Dihentikan
- [ ] Jalankan aplikasi dengan database lama; pastikan migrasi v12 selesai dan data wilayah/tugas/form lama tetap ada di tabel `archived_*`.
- [ ] Pastikan tidak ada menu Cakupan Survei, Regional Data, Tugas Saya, Penugasan Kerja, atau Desainer Formulir.
- [ ] Pastikan alat snapping dan merge polygon tidak muncul; digitasi, buffer, dan alat ukur tetap tersedia.
- [ ] Jalankan `supabase/schema.sql`; pastikan tabel legacy diarsipkan dan tidak dapat dibaca oleh klien `anon`/`authenticated`.
