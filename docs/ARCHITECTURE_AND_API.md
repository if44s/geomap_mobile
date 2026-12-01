# Arsitektur & Kontrak Modul GeoMap Mobile

## 1. Prinsip Arsitektur Offline-First
- **Sumber kebenaran lokal**: Seluruh operasi baca/tulis UI berkomunikasi dengan `SQLite` (`AppDatabase` versi skema `7` dengan migrasi bertahap `SqliteMigrationHelper`).
- **Penyimpanan Geometri Internal**: Semua geometri disimpan dalam WGS 84 (`EPSG:4326`) sebagai GeoJSON terstruktur, lalu ditransformasikan saat tampilan koordinat atau ekspor sesuai CRS proyek (`CrsHelper`).
- **Isolasi Rebuild GPS**: `WorkspaceController` memisahkan `gpsNotifier` (`ValueNotifier<GpsTelemetry?>`) dari `ChangeNotifier` peta agar pembaruan koordinat GPS tiap detik hanya me-render ulang marker posisi pengguna.

## 2. Struktur Direktori (`lib/`)
- `core/constants/` — Konstanta CRS default dan konfigurasi `--dart-define` Supabase.
- `core/theme/` — Tema Material 3 (`AppTheme.buildLightTheme`) dengan target sentuh min. 48dp.
- `core/utils/` — `GeoMath`, `CrsHelper`, `GeometryValidator`, `SpatialOperations`.
- `data/db/` — `AppDatabase` (singleton race-safe) & `SqliteMigrationHelper` (backup otomatis sebelum migrasi).
- `data/models/` — 16 model data (`ProjectModel`, `FolderModel`, `LayerModel`, `FeatureModel`, `PhotoModel`, `RegionModel`, `TaskModel`, `SurveyFormModel`, dll.).
- `data/repositories/` — Lapisan akses SQLite transaksional per domain.
- `data/services/` — `GpsService`, `ShapefileCodec`, `ImportExportService` (`Isolate.run` + batch commit 500 baris), `ReportExportService`, `SupabaseClientService`.
- `data/sync/` — `SyncEngine`, `WorkspaceController`, `AppState` / `AppScope`.
- `widgets/` — Komponen UI modular (`LayerFolderDrawer`, `FeatureAttributeSheet`, `DynamicSurveyForm`, `CrosshairDigitizer`, `MeasureToolPanel`, `BottomStatusBar`, `SyncStatusBadge`, `GpsTelemetrySheet`).
- `screens/` — Layar autentikasi, ringkasan, peta kerja, manajemen data, galeri geotagging, riwayat, wilayah, tugas, tim, formulir, laporan, dan pengaturan.

## 3. Batasan Keamanan & Performa Impor
- `ArchiveSafetyLimits`: ukuran ZIP/KMZ maks. 50 MB, maks. 500 entri, maks. 100 MB/entri, maks. 150 MB total ekstraksi.
- Pipeline impor: Baca & dekode -> Transformasi CRS ke `EPSG:4326` -> Validasi geometri -> Indeks grid spasial (`_SpatialGridIndex`) untuk deteksi duplikat database & intra-file -> Commit transaksi per 500 fitur.
