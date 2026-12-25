# Project Checkpoint
**Updated**: 2026-12-25 16:26 WIB

## Selesai
- **Fase 0+1**: Auth/RBAC, 141 lokasi IOP (4-level), grade bands, approval limits, M1 Profile, M2 OChart/5 Dept + 117 Planning Distrik, M3 Standard Manning vs Aktual & Direktori Karyawan (+ import CSV/XLSX).
- **Fase 2**: M9 Approval Workflow Engine (berjenjang via `positions.reports_to_position_id`) & M4 Role Charter / JD Cascading.
- **Fase 3**: M5 KPI Management, Cascading Tree, Tracking Realisasi (cap 120%, Hijau >=99.9 / Kuning 80-99.8 / Merah <80), Scorecard, Export & Import CSV/XLSX.
- **Manning Calculator (M3+)**:
  - Driver beban kerja distrik (Ha gross/efektif, petak, tanam/panen, gambut, TMA, PSP, kelas A/B/C) + Import CSV/XLSX.
  - Sistem day-off roster (`22-8`, `11-4`, `5-2`), sistem kerja mandah (camp terpisah surveyor), sistem mikroplanning (`FULL` vs `GUIDE_PANCANG`).
  - Master Norma (`FIXED`, `RATIO`, `WLA`, `TIERED`) + WLA tasks + pembulatan threshold >= 0.3 (opsi `CEIL`/`ROUND`).
  - Simulasi live & snapshot -> Approval `MANNING_PLAN` -> Apply otomatis ke `manning_standards` + Export CSV.
  - Seluruh syntax check & E2E smoke test lulus.

## File Terkait
- `db/schema.sql`: tambah 6 tabel calculator (`location_drivers`, `location_mandah_sites`, `manning_norms`, `manning_wla_tasks`, `manning_simulations`, `manning_sim_lines`).
- `backend/manning_calc.rb`: engine kalkulasi, import driver, CRUD norma/WLA/mandah, simulasi, approval, apply, export CSV.
- `backend/workflow.rb`, `backend/seed.rb`, `backend/server.rb`: integrasi `MANNING_PLAN`, seed 118 driver distrik & 9 norma default, route `/api/manning-calc/*`.
- `public/js/manning_calc.js`, `public/js/manpower.js`, `public/index.html`: 4 tab pada halaman Manning (`Gap Manning`, `Driver Beban Kerja`, `Master Norma & WLA`, `Simulasi & Apply`).

## Kendala
- Tidak ada kendala aktif. (Seeding awal 141 lokasi + 529 posisi memakan waktu ~20-35 detik pada DB baru.)

## Langkah Berikutnya
- **Fase 4**: M6 Budget Capex/Opex + M7 PR/PO & Pengajuan Khusus (integrasi `approval_limits` & Workflow).
- **Fase 5**: M8 Monitoring Aset Planning + Dashboard Eksekutif lengkap.
