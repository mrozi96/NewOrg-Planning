# Project Checkpoint
**Updated**: 2026-12-25 16:58 WIB

## Selesai
- **Fase 0+1**: Auth/RBAC, 141 lokasi IOP (4-level), grade bands, approval limits, M1 Profile, M2 OChart/5 Dept + 117 Planning Distrik, M3 Standard Manning vs Aktual & Direktori Karyawan (+ import CSV/XLSX).
- **Fase 2**: M9 Approval Workflow Engine & M4 Role Charter / JD Cascading.
- **Fase 3**: M5 KPI Management, Cascading Tree, Tracking Realisasi (cap 120%, Hijau >=99.9 / Kuning 80-99.8 / Merah <80), Scorecard, Export & Import CSV/XLSX.
- **Manning Calculator (M3+)**: Driver beban kerja + import CSV/XLSX, day-off roster (`22-8`, `11-4`, `5-2`), mandah, mikroplanning (`FULL`/`GUIDE_PANCANG`), Master Norma & WLA, pembulatan >=0.3, simulasi -> approval `MANNING_PLAN` -> apply.
- **Fase 4 (M6 Budget Capex/Opex + M7 PR/PO & Pengajuan Khusus)**:
  - M6 Budget Capex/Opex: rencana tahunan & bulanan M01-M12, real-time Committed/Actual/Available per line/Dept/Region, approval `BUDGET_OPEX`/`BUDGET_CAPEX`, Import & Export CSV/XLSX.
  - M7 PR/PO & Pengajuan Khusus: PR multi-item, auto-eskalasi over-budget/non-budget ke `PR_SPECIAL` (wajib justifikasi khusus), approval berjenjang sesuai `approval_limits`, penerbitan PO & Goods Receipt (GR) otomatis menggeser Committed -> Actual.
  - Tambahan role & akun demo: `finance/finance123` (Finance Controller) dan `proc/proc123` (Procurement Officer).
  - Seluruh syntax check & E2E smoke test lulus.

## File Terkait
- `db/schema.sql`: tambah 5 tabel Fase 4 (`budget_lines`, `budget_monthly`, `purchase_requests`, `pr_items`, `purchase_orders`).
- `backend/budget.rb`, `backend/procurement.rb`: engine M6 Budget & M7 PR/PO.
- `backend/auth.rb`, `backend/workflow.rb`, `backend/seed.rb`, `backend/server.rb`: role `finance`/`procurement`, workflow `budget_line`/`purchase_request`, seed 9 budget + 3 PR + 1 PO, route `/api/budget/*` & `/api/procurement/*`.
- `public/js/budget.js`, `public/js/procurement.js`, `public/js/app.js`, `public/index.html`: 2 menu terpisah (`Budget Capex/Opex` & `PR / PO & Khusus`).

## Kendala
- Tidak ada kendala aktif.

## Langkah Berikutnya
- **Fase 5**: M8 Monitoring Aset Planning (integrasi dari PO Capex M7, QR/kode aset, kalibrasi GPS/Drone/Logger TMA, mutasi via `ASSET_TRANSFER`) + Dashboard Eksekutif terpadu.
