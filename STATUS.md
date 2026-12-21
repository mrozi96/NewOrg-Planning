# Project Checkpoint
**Updated:** 2026-12-21 23:33 UTC

## Selesai (Sesi Terakhir)
- **Project & Repo**: Project Antigravity `NewOrg-Planning` dan repo publik `mrozi96/NewOrg-Planning` (`main`) dibuat beserta workflow `.agents/workflows/{handoff,resume}.md`.
- **Fase 0 & 1** (`01b3c2b`): Server Ruby WEBrick (`PORT=8090`) + SQLite, Auth/RBAC + scope lokasi 4-level (`Region → Mitra → Company → District`), Master Lokasi/Grade Band (1–20)/Matriks Limit Approval (editable), Audit Log, Profil Divisi, OChart 5 Department (OP, FMIS, Strategic Planning, Forest Resources, Peat Land Mgmt), Standard Manning vs Aktual, Direktori Karyawan (masking data sensitif HR), & Import CSV/XLSX.
- **Fase 2** (`bf25e8b`): M9 Approval Workflow Engine (`backend/workflow.rb`, `public/js/approval.js`) berbasis rantai `reports_to` + `approval_limits`, dan M4 Role Charter & JD Cascading (`backend/role_charter.rb`, `public/js/charter.js`) dari `Corporate Planning Head HQ` sampai bawahan.
- **Verifikasi**: `ruby -c` (11 file), `node --check` (10 file), dan smoke test end-to-end Fase 0, 1, dan 2 lulus.

## File Terkait
- `db/schema.sql` — skema SQLite Fase 0–2
- `backend/{db,auth,audit,master_data,organization,manpower,importer,workflow,role_charter,seed,server}.rb` — API & seed data
- `public/{index.html,styles.css}`, `public/js/{api,app,dashboard,profile,org,manpower,master,charter,approval,admin}.js` — SPA responsif
- `start.sh` — launcher server (`http://127.0.0.1:8090`, siap jalan di Mac lokal)

## Kendala / Catatan Teknis (Jika Ada)
- `data/*.db*` diabaikan git; DB & seed otomatis dibuat saat `./start.sh`.
- `RouterServlet` (`AbstractServlet`) dipakai di `backend/server.rb` agar `DELETE` & `PATCH` didukung WEBrick.
- Akun demo: `admin/admin123`, `hradmin/hradmin123`, `divhead/divhead123`, `ophead/ophead123`, `bmhsec/bmhsec123`, `viewer/viewer123`.

## Langkah Berikutnya
1. Mulai **Fase 3**: bangun **M5 KPI Management & Cascading** (`kpi_targets`, `kpi_actuals`, cascading antar posisi, tracking periode bulan/kuartal/semester/tahun, dan approval melalui `Workflow.submit_request`).
