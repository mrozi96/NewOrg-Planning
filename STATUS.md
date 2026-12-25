# Project Checkpoint
**Updated:** 2026-12-25 14:32 WIB

## Selesai (Sesi Terakhir)
- **Fase 3 — M5 KPI Management & Cascading** (`db/schema.sql`, `backend/kpi.rb`, `public/js/kpi.js`):
  - Tabel `kpi_targets` & `kpi_actuals` dengan skor **cap max 120%**, threshold warna **Hijau >= 99.9%**, **Kuning 80–99.8%**, **Merah < 80%**, polaritas `HIGHER_BETTER`/`LOWER_BETTER`, frekuensi `MONTHLY`/`QUARTERLY`/`SEMESTER`/`ANNUAL`, dan agregasi `SUM`/`AVG`/`LAST`.
  - **4 Tab UI**: `Cascading Tree` (Division Head → 5 Dept → Region → Distrik), `Target KPI`, `Tracking Realisasi` (M01–M12, Q1–Q4, S1–S2, YTD, FY + filter lokasi 4-level), dan `Scorecard & Laporan` + Export CSV.
  - **Approval Integration**: `Workflow.sync_entity_status` di `backend/workflow.rb` diperluas untuk `kpi_target` (`KPI_TARGET`) dan `kpi_actual` (`KPI_ACTUAL`).
  - **Bulk Excel/CSV Import**: preview validasi & commit untuk Target KPI maupun Realisasi KPI + download template CSV (`/api/kpi/template-{targets,actuals}.csv`).
- **Verifikasi**: `ruby -c` (12 file), `node --check` (11 file), dan 8 smoke test end-to-end Fase 3 lulus (scoring cap 120%, threshold 99.9/99.8/79.9, workflow approval target & actual, import preview/commit, export CSV).

## File Terkait
- `db/schema.sql` — tabel `kpi_targets` & `kpi_actuals` + indeks
- `backend/{kpi,workflow,auth,seed,server}.rb` — modul KPI, sync workflow, permission `manage_kpi`/`input_kpi_actual`, 16 seed KPI cascading, routes `/api/kpi/*`
- `public/js/{kpi,app}.js`, `public/{index.html,styles.css}` — UI KPI Cascading, Tracking, Scorecard, & Import Modal

## Kendala / Catatan Teknis (Jika Ada)
- Di Mac lokal setelah `git pull`, jalankan `./start.sh` (tabel baru otomatis dibuat; hapus `data/neworg_planning.db*` bila ingin memuat seed KPI bawaan + 141 lokasi IOP).
- Akun demo: `admin/admin123`, `hradmin/hradmin123`, `divhead/divhead123`, `ophead/ophead123`, `bmhsec/bmhsec123`, `viewer/viewer123`.

## Langkah Berikutnya
1. Mulai **Fase 4**: bangun **M6 Anggaran (Budget Capex & Opex)** dan **M7 Pengadaan (PR/PO & Pengajuan Khusus)** terintegrasi dengan Master `approval_limits` dan M9 Approval Workflow Engine.
