# Project Checkpoint
**Updated**: 2026-12-31 05:43 WIB

## Selesai
- **Fase 0+1**: Auth/RBAC, 141 lokasi IOP (4-level), grade bands, approval limits, M1 Profile, M2 OChart/5 Dept + 117 Planning Distrik, M3 Standard Manning vs Aktual & Direktori Karyawan (+ import CSV/XLSX).
- **Fase 2**: M9 Approval Workflow Engine & M4 Role Charter / JD Cascading.
- **Fase 3**: M5 KPI Management, Cascading Tree, Tracking Realisasi (cap 120%, Hijau >=99.9 / Kuning 80-99.8 / Merah <80), Scorecard, Export & Import CSV/XLSX.
- **Manning Calculator (M3+)**: Driver beban kerja + import CSV/XLSX, day-off roster (`22-8`, `11-4`, `5-2`), mandah, mikroplanning (`FULL`/`GUIDE_PANCANG`), Master Norma & WLA, pembulatan >=0.3, simulasi -> approval `MANNING_PLAN` -> apply.
- **Fase 4**: M6 Budget Capex/Opex (M01-M12, Committed/Actual/Available, import/export) + M7 PR/PO & Pengajuan Khusus (auto-eskalasi over-budget ke `PR_SPECIAL`, PO & GR).
- **Fase 5 (M8 Monitoring Aset + Dashboard Eksekutif Terpadu)**:
  - Master **Kategori Aset** dinamis (`asset_categories`, tanpa hardcode, CRUD di Master Data) dengan prefix kode otomatis, umur ekonomis & interval kalibrasi default.
  - Register Aset (nilai buku otomatis, alert kalibrasi `OVERDUE`/`DUE_SOON`/`OK`), log Kalibrasi/Maintenance/Audit, integrasi 1-klik dari PO Capex M7, Mutasi/Penghapusan via `ASSET_TRANSFER` (otomatis update lokasi/PIC/status saat `APPROVED`), Import & Export CSV/XLSX.
  - Upgrade **Dashboard Eksekutif** terpadu (Manning + KPI + Budget/PR + Aset + Approval Inbox + Audit Log).
  - Seluruh syntax check & E2E smoke test lulus.

## File Terkait
- `db/schema.sql`: tambah 4 tabel Fase 5 (`asset_categories`, `assets`, `asset_logs`, `asset_transfers`).
- `backend/asset.rb`, `backend/auth.rb`, `backend/workflow.rb`, `backend/seed.rb`, `backend/server.rb`: engine M8 Aset, master kategori dinamis, auto-apply `asset_transfer`, endpoint `/api/asset-categories/*`, `/api/assets/*`, dan `/api/dashboard` terpadu.
- `public/js/assets.js`, `public/js/master.js`, `public/js/dashboard.js`, `public/js/app.js`, `public/index.html`: 4 tab Monitoring Aset, tab Kategori Aset di Master Data, dan Dashboard Eksekutif.

## Kendala
- Tidak ada kendala aktif. Seluruh modul roadmap (M1–M9 + Manning Calculator) telah selesai.

## Langkah Berikutnya
- UAT / uji coba langsung di Mac lokal (`git pull origin main && ./start.sh`), serta penyempurnaan atau penambahan laporan/fitur lanjutan sesuai masukan pengguna.
