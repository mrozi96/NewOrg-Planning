# Project Checkpoint
**Updated:** 2026-12-20 23:55 UTC
**Branch:** `main`

## Selesai (Sesi Terakhir)
- **Fase 0 (Fondasi)**: Server Ruby WEBrick (`backend/server.rb`, port `8090`) + SQLite (`db/schema.sql`), Auth/Session, RBAC + 4-level location scope (`Region → Mitra → Company → District`), Master Lokasi, Grade Band 1–20 (Div >=12, Dept 10–11, Sub Dept 9–10, Sec 8–9, Officer <8), Matriks Limit Approval (editable), Audit Log.
- **Fase 1 (Organisasi)**: M1 Profil Divisi (Visi, Misi, Nilai, Objektif per tahun), M2 Struktur & OChart interaktif (5 Department: OP, FMIS, Strategic Planning, Forest Resources, Peat Land Management) + closure table `position_path`, M3 Standard Manning vs Aktual Gap Analysis, Direktori Karyawan (field-level privacy untuk NIK/salary), & Import CSV/XLSX dengan preview/validasi.
- **Verifikasi**: `ruby -c` (9 file), `node --check` (8 file), dan smoke test end-to-end API (auth, dashboard, grade bands, approval CRUD, OChart tree, RBAC/scope masking, CSV import preview, position CRUD) lulus.

## File Terkait
- `db/schema.sql` — skema SQLite Fase 0 & 1
- `backend/{db,auth,audit,master_data,organization,manpower,importer,seed,server}.rb` — API & seed data
- `public/{index.html,styles.css}` & `public/js/{api,app,dashboard,profile,org,manpower,master,admin}.js` — SPA responsif
- `start.sh` — launcher server (`PORT=8090`)

## Kendala / Catatan Teknis (Jika Ada)
- `WEBrick::HTTPServlet::AbstractServlet` dipakai di `RouterServlet` agar metode `DELETE` & `PATCH` didukung penuh.
- File `data/*.db*` diabaikan di `.gitignore`; DB otomatis dibuat & di-seed saat server start.
- Akun demo default: `admin/admin123`, `hradmin/hradmin123`, `divhead/divhead123`, `ophead/ophead123`, `bmhsec/bmhsec123`, `viewer/viewer123`.

## Langkah Berikutnya
1. Mulai **Fase 2**: bangun **Approval Workflow Engine** (memakai master `approval_limits` & rantai `reports_to`) dan **M4 Role Charter & Job Description cascading** dari Division Head sampai Specialist.
