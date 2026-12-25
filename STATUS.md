# Project Checkpoint
**Updated:** 2026-12-25 09:09 WIB

## Selesai (Sesi Terakhir)
- **Clone & Server Lokal**: Repo `mrozi96/NewOrg-Planning` di-clone ke `/Users/azkaali/.gemini/antigravity/scratch/NewOrg-Planning` dan berjalan di `http://127.0.0.1:8090` (`./start.sh`).
- **Master Lokasi Sinkron IOP**: Diekspor langsung dari `IOP-transform/data/plantation.db` ke `db/iop_master_locations.json` (9 Region, 7 Mitra, 79 Master PT, 118 Distrik + `HQ-JKT` + 8 Regional Office = 141 lokasi) dan ditambahkan filter berjenjang + pencarian di `public/js/master.js`.
- **Struktur OP HQ & 8 OP Region**: Ditambahkan 2 Sub-Department HQ (`Land Management HQ`: Head + Specialist; `Operational Planning HQ`: Head + Senior Specialist + Specialist) dan 8 Sub-Department OP Region (`Riau/Perawang`, `Jambi/Tebing Tinggi`, `Muba/Jambi`, `Palembang/Palembang`, `Babel/Pangkalpinang`, `Kalbar/Pontianak`, `Kaltim/Samarinda`, `Kalteng/Sampit`).
- **Struktur Tactical, License & 117 Planning Distrik**: Di bawah tiap OP Region dibuat `Tactical Planning` (Head & Officer), `License` (Head & Officer), dan `Planning Distrik` untuk seluruh 117 distrik IOP (masing-masing `Planning Distrik Head` → `Operational Planning`, `GIS Technician`, `Forest Surveyor`).
- **OChart & Daftar Posisi**: `public/js/org.js` default collapse di level Region/Section + tombol `Ringkas Region` & pencarian cepat di Daftar Posisi; `ruby -c` dan re-seed DB lulus.

## File Terkait
- `db/iop_master_locations.json` — master lokasi IOP (Region, Mitra, Company, District, HQ, Regional Office)
- `backend/seed.rb` — batch seeding lokasi IOP, struktur OP HQ, 8 OP Region, Tactical/License, dan 117 Planning Distrik
- `backend/master_data.rb`, `backend/server.rb` — filter opsi lokasi bersih (`-` diabaikan) & template CSV pakai kode IOP
- `public/js/master.js`, `public/js/org.js` — filter & pencarian Master Lokasi serta default collapse OChart + pencarian Posisi

## Kendala / Catatan Teknis (Jika Ada)
- `data/*.db*` diabaikan git; DB & seed otomatis dibuat saat `./start.sh` (hapus `data/neworg_planning.db*` jika ingin re-seed ulang).
- Lokasi Regional Office **Babel** sementara diset `Pangkalpinang` (dapat diubah jika menggunakan kota/site lain).
- Akun demo: `admin/admin123`, `hradmin/hradmin123`, `divhead/divhead123`, `ophead/ophead123`, `bmhsec/bmhsec123`, `viewer/viewer123`.

## Langkah Berikutnya
1. Lanjutkan melengkapi struktur detail 4 Department lainnya (FMIS, Strategic Planning, Forest Resources, Peat Land Mgmt) bila diperlukan, atau mulai **Fase 3 — M5 KPI Management & Cascading** (`kpi_targets`, `kpi_actuals`, cascading antar posisi, tracking periode, dan approval via `Workflow.submit_request`).
