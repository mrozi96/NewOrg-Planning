PRAGMA foreign_keys = ON;

-- ============================================================================
-- FASE 0: SHARED / FOUNDATION TABLES
-- ============================================================================

CREATE TABLE IF NOT EXISTS users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  username TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  salt TEXT NOT NULL,
  full_name TEXT NOT NULL,
  email TEXT,
  role TEXT NOT NULL DEFAULT 'viewer', -- super_admin, hr_admin, division_head, dept_head, sub_dept_head, section_head, officer, specialist, viewer
  position_id INTEGER,
  org_unit_id INTEGER,
  is_active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS sessions (
  token TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  expires_at TEXT NOT NULL
);

-- 4-level location scope matching IOP-transform: Region -> Mitra -> Company -> District (+ HQ)
CREATE TABLE IF NOT EXISTS user_scopes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  region TEXT,
  mitra TEXT,
  company TEXT,
  district TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS locations (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL UNIQUE,
  region TEXT NOT NULL,
  mitra TEXT NOT NULL,
  company TEXT NOT NULL,
  district TEXT NOT NULL,
  is_hq INTEGER NOT NULL DEFAULT 0,
  is_active INTEGER NOT NULL DEFAULT 1,
  notes TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS grade_bands (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  position_level TEXT NOT NULL UNIQUE, -- DIVISION_HEAD, DEPT_HEAD, SUB_DEPT_HEAD, SECTION_HEAD, OFFICER, SPECIALIST
  label TEXT NOT NULL,
  grade_min INTEGER NOT NULL CHECK (grade_min BETWEEN 1 AND 20),
  grade_max INTEGER NOT NULL CHECK (grade_max BETWEEN 1 AND 20),
  sort_order INTEGER NOT NULL DEFAULT 0,
  notes TEXT,
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Configurable approval limits master (ready for Fase 2+ Workflow Engine)
CREATE TABLE IF NOT EXISTS approval_limits (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  doc_type TEXT NOT NULL,           -- JD, KPI_TARGET, KPI_ACTUAL, BUDGET_CAPEX, BUDGET_OPEX, PR_BUDGETED, PR_SPECIAL, ASSET_TRANSFER
  doc_label TEXT NOT NULL,
  tier_order INTEGER NOT NULL DEFAULT 1,
  min_amount REAL NOT NULL DEFAULT 0,
  max_amount REAL,                  -- NULL = no upper bound
  required_level TEXT NOT NULL,     -- SECTION_HEAD, SUB_DEPT_HEAD, DEPT_HEAD, DIVISION_HEAD
  secondary_role TEXT,              -- optional: finance, procurement, hr_admin
  requires_special_justification INTEGER NOT NULL DEFAULT 0,
  sla_hours INTEGER NOT NULL DEFAULT 48,
  is_active INTEGER NOT NULL DEFAULT 1,
  notes TEXT,
  updated_by TEXT,
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS audit_logs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  actor_user_id INTEGER,
  actor_username TEXT NOT NULL,
  action TEXT NOT NULL,             -- CREATE, UPDATE, DELETE, IMPORT, LOGIN, LOGOUT
  entity_type TEXT NOT NULL,
  entity_id TEXT,
  summary TEXT,
  before_json TEXT,
  after_json TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- ============================================================================
-- FASE 1: M1 PROFIL DIVISI
-- ============================================================================

CREATE TABLE IF NOT EXISTS division_profiles (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  fiscal_year INTEGER NOT NULL UNIQUE,
  division_name TEXT NOT NULL DEFAULT 'Planning Division',
  vision TEXT NOT NULL,
  mission_json TEXT NOT NULL,       -- JSON array of mission strings
  values_json TEXT NOT NULL,        -- JSON array of {title, description}
  objectives_json TEXT NOT NULL,    -- JSON array of {code, title, description, dept_code}
  status TEXT NOT NULL DEFAULT 'ACTIVE', -- DRAFT, ACTIVE, ARCHIVED
  updated_by TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- ============================================================================
-- FASE 1: M2 STRUKTUR ORGANISASI & OCHART
-- ============================================================================

CREATE TABLE IF NOT EXISTS org_units (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  short_name TEXT,
  unit_type TEXT NOT NULL CHECK (unit_type IN ('DIVISION', 'DEPARTMENT', 'SUB_DEPARTMENT', 'SECTION')),
  parent_id INTEGER REFERENCES org_units(id) ON DELETE RESTRICT,
  location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  description TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  valid_from TEXT NOT NULL DEFAULT '2026-01-01',
  valid_to TEXT,
  is_active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS positions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL UNIQUE,
  title TEXT NOT NULL,
  org_unit_id INTEGER NOT NULL REFERENCES org_units(id) ON DELETE RESTRICT,
  position_level TEXT NOT NULL CHECK (position_level IN ('DIVISION_HEAD', 'DEPT_HEAD', 'SUB_DEPT_HEAD', 'SECTION_HEAD', 'OFFICER', 'SPECIALIST')),
  grade_min INTEGER NOT NULL CHECK (grade_min BETWEEN 1 AND 20),
  grade_max INTEGER NOT NULL CHECK (grade_max BETWEEN 1 AND 20),
  reports_to_position_id INTEGER REFERENCES positions(id) ON DELETE SET NULL,
  location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  is_head INTEGER NOT NULL DEFAULT 0,
  is_critical INTEGER NOT NULL DEFAULT 0,
  valid_from TEXT NOT NULL DEFAULT '2026-01-01',
  valid_to TEXT,
  is_active INTEGER NOT NULL DEFAULT 1,
  notes TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Closure table for instant subtree / cascading queries
CREATE TABLE IF NOT EXISTS position_path (
  ancestor_id INTEGER NOT NULL REFERENCES positions(id) ON DELETE CASCADE,
  descendant_id INTEGER NOT NULL REFERENCES positions(id) ON DELETE CASCADE,
  depth INTEGER NOT NULL,
  PRIMARY KEY (ancestor_id, descendant_id)
);

-- ============================================================================
-- FASE 1: M3 STANDARD MANNING & AKTUAL MAN POWER
-- ============================================================================

CREATE TABLE IF NOT EXISTS manning_standards (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  position_id INTEGER NOT NULL REFERENCES positions(id) ON DELETE CASCADE,
  location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  standard_hc INTEGER NOT NULL DEFAULT 1 CHECK (standard_hc >= 0),
  notes TEXT,
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (position_id, location_id, fiscal_year)
);

CREATE TABLE IF NOT EXISTS employees (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  emp_no TEXT NOT NULL UNIQUE,
  full_name TEXT NOT NULL,
  nik TEXT,                         -- sensitive HR field
  gender TEXT,
  birth_date TEXT,                  -- sensitive HR field
  email TEXT,
  phone TEXT,
  address TEXT,                     -- sensitive HR field
  education TEXT,
  major TEXT,
  join_date TEXT,
  employment_status TEXT NOT NULL DEFAULT 'PERMANENT', -- PERMANENT, CONTRACT, PROBATION, INTERN, RESIGNED
  grade INTEGER CHECK (grade BETWEEN 1 AND 20),
  base_location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  salary_band TEXT,                 -- sensitive HR field
  notes TEXT,
  is_active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Effective-dated placement of employees into positions (supports acting / Pjs & dual-hatting)
CREATE TABLE IF NOT EXISTS assignments (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  employee_id INTEGER NOT NULL REFERENCES employees(id) ON DELETE CASCADE,
  position_id INTEGER NOT NULL REFERENCES positions(id) ON DELETE CASCADE,
  location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  assignment_type TEXT NOT NULL DEFAULT 'PRIMARY', -- PRIMARY, ACTING, SECONDMENT
  start_date TEXT NOT NULL DEFAULT '2026-01-01',
  end_date TEXT,
  is_current INTEGER NOT NULL DEFAULT 1,
  notes TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- Indexes for performance
CREATE INDEX IF NOT EXISTS idx_locations_hierarchy ON locations(region, mitra, company, district);
CREATE INDEX IF NOT EXISTS idx_org_units_parent ON org_units(parent_id);
CREATE INDEX IF NOT EXISTS idx_positions_org ON positions(org_unit_id);
CREATE INDEX IF NOT EXISTS idx_positions_reports ON positions(reports_to_position_id);
CREATE INDEX IF NOT EXISTS idx_positions_loc ON positions(location_id);
CREATE INDEX IF NOT EXISTS idx_pos_path_desc ON position_path(descendant_id);
CREATE INDEX IF NOT EXISTS idx_assignments_pos ON assignments(position_id, is_current);
CREATE INDEX IF NOT EXISTS idx_assignments_emp ON assignments(employee_id, is_current);
CREATE INDEX IF NOT EXISTS idx_audit_entity ON audit_logs(entity_type, entity_id);
CREATE INDEX IF NOT EXISTS idx_audit_created ON audit_logs(created_at DESC);

-- ============================================================================
-- FASE 2: M9 APPROVAL WORKFLOW ENGINE (Shared Service)
-- ============================================================================

CREATE TABLE IF NOT EXISTS approval_requests (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  request_no TEXT NOT NULL UNIQUE,
  doc_type TEXT NOT NULL,           -- JD, KPI_TARGET, KPI_ACTUAL, BUDGET_CAPEX, BUDGET_OPEX, PR_BUDGETED, PR_SPECIAL, ASSET_TRANSFER
  entity_type TEXT NOT NULL,        -- role_charter, kpi_target, budget, pr, asset_transfer, etc.
  entity_id INTEGER NOT NULL,
  title TEXT NOT NULL,
  summary TEXT,
  amount REAL NOT NULL DEFAULT 0,
  special_justification TEXT,
  requester_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  requester_position_id INTEGER REFERENCES positions(id) ON DELETE SET NULL,
  location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REVISION', 'APPROVED', 'REJECTED', 'CANCELLED')),
  current_step_order INTEGER NOT NULL DEFAULT 1,
  sla_due_at TEXT,
  submitted_at TEXT,
  completed_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS approval_steps (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  request_id INTEGER NOT NULL REFERENCES approval_requests(id) ON DELETE CASCADE,
  step_order INTEGER NOT NULL,
  step_label TEXT NOT NULL,
  approver_level TEXT,              -- SECTION_HEAD, SUB_DEPT_HEAD, DEPT_HEAD, DIVISION_HEAD
  approver_role TEXT,               -- optional role: hr_admin, finance, procurement
  approver_position_id INTEGER REFERENCES positions(id) ON DELETE SET NULL,
  approver_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  status TEXT NOT NULL DEFAULT 'WAITING' CHECK (status IN ('WAITING', 'PENDING', 'APPROVED', 'REVISION', 'REJECTED', 'SKIPPED')),
  acted_by_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  acted_by_name TEXT,
  comment TEXT,
  acted_at TEXT,
  UNIQUE (request_id, step_order)
);

CREATE TABLE IF NOT EXISTS approval_actions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  request_id INTEGER NOT NULL REFERENCES approval_requests(id) ON DELETE CASCADE,
  step_id INTEGER REFERENCES approval_steps(id) ON DELETE SET NULL,
  actor_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  actor_name TEXT NOT NULL,
  action TEXT NOT NULL,             -- SUBMIT, RESUBMIT, APPROVE, REVISION, REJECT, CANCEL, COMMENT
  comment TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

-- ============================================================================
-- FASE 2: M4 ROLE CHARTER & JOB DESCRIPTION (CASCADING)
-- ============================================================================

CREATE TABLE IF NOT EXISTS role_charters (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  position_id INTEGER NOT NULL REFERENCES positions(id) ON DELETE CASCADE,
  version INTEGER NOT NULL DEFAULT 1,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REVISION', 'APPROVED', 'REJECTED', 'ARCHIVED')),
  job_purpose TEXT NOT NULL,
  authority_notes TEXT,
  qualifications TEXT,
  competencies_json TEXT NOT NULL DEFAULT '[]',
  kpi_highlights_json TEXT NOT NULL DEFAULT '[]',
  working_relationships_json TEXT NOT NULL DEFAULT '[]',
  approval_request_id INTEGER REFERENCES approval_requests(id) ON DELETE SET NULL,
  updated_by TEXT,
  approved_by TEXT,
  approved_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (position_id, fiscal_year, version)
);

CREATE TABLE IF NOT EXISTS jd_accountabilities (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  role_charter_id INTEGER NOT NULL REFERENCES role_charters(id) ON DELETE CASCADE,
  position_id INTEGER NOT NULL REFERENCES positions(id) ON DELETE CASCADE,
  parent_accountability_id INTEGER REFERENCES jd_accountabilities(id) ON DELETE SET NULL,
  code TEXT NOT NULL,
  area TEXT NOT NULL,
  statement TEXT NOT NULL,
  output_indicator TEXT,
  weight_pct REAL NOT NULL DEFAULT 0,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE INDEX IF NOT EXISTS idx_ap_req_status ON approval_requests(status, doc_type);
CREATE INDEX IF NOT EXISTS idx_ap_req_entity ON approval_requests(entity_type, entity_id);
CREATE INDEX IF NOT EXISTS idx_ap_steps_req ON approval_steps(request_id, step_order);
CREATE INDEX IF NOT EXISTS idx_ap_steps_pending ON approval_steps(status, approver_role, approver_level);
CREATE INDEX IF NOT EXISTS idx_ap_actions_req ON approval_actions(request_id, id);
CREATE INDEX IF NOT EXISTS idx_rc_pos ON role_charters(position_id, fiscal_year, version);
CREATE INDEX IF NOT EXISTS idx_jd_acc_rc ON jd_accountabilities(role_charter_id);
CREATE INDEX IF NOT EXISTS idx_jd_acc_parent ON jd_accountabilities(parent_accountability_id);

-- ============================================================================
-- FASE 3: M5 KPI MANAGEMENT & CASCADING
-- ============================================================================

CREATE TABLE IF NOT EXISTS kpi_targets (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  code TEXT NOT NULL,
  name TEXT NOT NULL,
  description TEXT,
  position_id INTEGER NOT NULL REFERENCES positions(id) ON DELETE CASCADE,
  org_unit_id INTEGER REFERENCES org_units(id) ON DELETE SET NULL,
  location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  parent_kpi_id INTEGER REFERENCES kpi_targets(id) ON DELETE SET NULL,
  perspective TEXT NOT NULL DEFAULT 'INTERNAL_PROCESS', -- FINANCIAL, STAKEHOLDER, INTERNAL_PROCESS, LEARNING_GROWTH, PLANNING_OPS, FMIS_GIS, WOOD_SUPPLY, FOREST_RESOURCES, PEAT_COMPLIANCE
  unit TEXT NOT NULL DEFAULT '%',
  polarity TEXT NOT NULL DEFAULT 'HIGHER_BETTER' CHECK (polarity IN ('HIGHER_BETTER', 'LOWER_BETTER')),
  frequency TEXT NOT NULL DEFAULT 'MONTHLY' CHECK (frequency IN ('MONTHLY', 'QUARTERLY', 'SEMESTER', 'ANNUAL')),
  aggregation TEXT NOT NULL DEFAULT 'AVG' CHECK (aggregation IN ('SUM', 'AVG', 'LAST')),
  weight_pct REAL NOT NULL DEFAULT 0 CHECK (weight_pct >= 0 AND weight_pct <= 100),
  target_annual REAL NOT NULL DEFAULT 0,
  period_targets_json TEXT NOT NULL DEFAULT '{}', -- JSON map e.g. {"M01": 95, "M02": 95, ...} or {"Q1": 95, ...}
  score_cap REAL NOT NULL DEFAULT 120.0,
  threshold_green REAL NOT NULL DEFAULT 99.9,
  threshold_yellow REAL NOT NULL DEFAULT 80.0,
  status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REVISION', 'APPROVED', 'REJECTED')),
  approval_request_id INTEGER REFERENCES approval_requests(id) ON DELETE SET NULL,
  updated_by TEXT,
  approved_by TEXT,
  approved_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (fiscal_year, code)
);

CREATE TABLE IF NOT EXISTS kpi_actuals (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  kpi_target_id INTEGER NOT NULL REFERENCES kpi_targets(id) ON DELETE CASCADE,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  period_key TEXT NOT NULL,         -- M01..M12, Q1..Q4, S1..S2, FY
  period_no INTEGER NOT NULL,       -- 1..12, 1..4, 1..2, 1
  target_value REAL NOT NULL DEFAULT 0,
  actual_value REAL,
  achievement_pct REAL,
  weighted_score REAL,
  rag_status TEXT,                  -- GREEN, YELLOW, RED
  notes TEXT,
  evidence_url TEXT,
  status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REVISION', 'APPROVED', 'REJECTED')),
  approval_request_id INTEGER REFERENCES approval_requests(id) ON DELETE SET NULL,
  submitted_by TEXT,
  approved_by TEXT,
  approved_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (kpi_target_id, fiscal_year, period_key)
);

CREATE INDEX IF NOT EXISTS idx_kpi_pos_fy ON kpi_targets(position_id, fiscal_year);
CREATE INDEX IF NOT EXISTS idx_kpi_parent ON kpi_targets(parent_kpi_id);
CREATE INDEX IF NOT EXISTS idx_kpi_loc ON kpi_targets(location_id);
CREATE INDEX IF NOT EXISTS idx_kpi_act_target ON kpi_actuals(kpi_target_id, period_no);
CREATE INDEX IF NOT EXISTS idx_kpi_act_fy_per ON kpi_actuals(fiscal_year, period_key);

-- =============================================================================
-- M3+: Standard Manning Calculator (Drivers, Norms, WLA, Roster, Mandah, Microplanning)
-- =============================================================================

CREATE TABLE IF NOT EXISTS location_drivers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  location_id INTEGER NOT NULL REFERENCES locations(id) ON DELETE CASCADE,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  gross_ha REAL NOT NULL DEFAULT 0,
  effective_ha REAL NOT NULL DEFAULT 0,
  compartment_count INTEGER NOT NULL DEFAULT 0,
  annual_planting_ha REAL NOT NULL DEFAULT 0,
  annual_harvest_ha REAL NOT NULL DEFAULT 0,
  peat_ha REAL NOT NULL DEFAULT 0,
  tma_points INTEGER NOT NULL DEFAULT 0,
  psp_plots INTEGER NOT NULL DEFAULT 0,
  district_class TEXT NOT NULL DEFAULT 'C' CHECK (district_class IN ('A', 'B', 'C')),
  roster_system TEXT NOT NULL DEFAULT '22-8' CHECK (roster_system IN ('22-8', '11-4', '5-2')),
  microplanning_mode TEXT NOT NULL DEFAULT 'FULL' CHECK (microplanning_mode IN ('FULL', 'GUIDE_PANCANG')),
  mandah_camp_count INTEGER NOT NULL DEFAULT 0,
  mandah_distance_km REAL NOT NULL DEFAULT 0,
  mandah_surveyor_per_camp REAL NOT NULL DEFAULT 1.0,
  notes TEXT,
  updated_by TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (location_id, fiscal_year)
);

CREATE TABLE IF NOT EXISTS location_mandah_sites (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  location_id INTEGER NOT NULL REFERENCES locations(id) ON DELETE CASCADE,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  site_name TEXT NOT NULL,
  distance_km REAL NOT NULL DEFAULT 0,
  surveyor_hc REAL NOT NULL DEFAULT 1.0,
  notes TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS manning_norms (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  match_type TEXT NOT NULL DEFAULT 'CODE_GLOB' CHECK (match_type IN ('CODE_GLOB', 'TITLE_CONTAINS', 'LEVEL')),
  match_value TEXT NOT NULL,
  priority INTEGER NOT NULL DEFAULT 50,
  method TEXT NOT NULL DEFAULT 'RATIO' CHECK (method IN ('FIXED', 'RATIO', 'WLA', 'TIERED')),
  fixed_hc REAL NOT NULL DEFAULT 1,
  driver_key TEXT,                  -- effective_ha, gross_ha, compartment_count, annual_planting_ha, annual_harvest_ha, annual_ops_ha, peat_ha, tma_points, psp_plots, district_count
  norm_value REAL NOT NULL DEFAULT 1,
  tier_json TEXT DEFAULT '{}',      -- {"A":3,"B":2,"C":1}
  effective_hours_yr REAL NOT NULL DEFAULT 1680,
  allowance_pct REAL NOT NULL DEFAULT 15,
  apply_roster INTEGER NOT NULL DEFAULT 0,
  roster_override TEXT CHECK (roster_override IS NULL OR roster_override IN ('22-8', '11-4', '5-2')),
  apply_mandah INTEGER NOT NULL DEFAULT 0,
  mandah_travel_allowance_pct REAL NOT NULL DEFAULT 0,
  apply_microplanning INTEGER NOT NULL DEFAULT 0,
  micro_full_factor REAL NOT NULL DEFAULT 1.0,
  micro_guide_factor REAL NOT NULL DEFAULT 0.5,
  round_rule TEXT NOT NULL DEFAULT 'THRESHOLD' CHECK (round_rule IN ('THRESHOLD', 'CEIL', 'ROUND')),
  round_threshold REAL NOT NULL DEFAULT 0.3,
  min_hc INTEGER NOT NULL DEFAULT 1,
  max_hc INTEGER,
  is_active INTEGER NOT NULL DEFAULT 1,
  notes TEXT,
  updated_by TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS manning_wla_tasks (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  norm_id INTEGER NOT NULL REFERENCES manning_norms(id) ON DELETE CASCADE,
  task_name TEXT NOT NULL,
  frequency TEXT NOT NULL DEFAULT 'ANNUAL' CHECK (frequency IN ('DAILY', 'WEEKLY', 'MONTHLY', 'QUARTERLY', 'ANNUAL', 'PER_DRIVER')),
  driver_key TEXT,                  -- used when frequency = PER_DRIVER
  volume REAL NOT NULL DEFAULT 1,   -- multiplier or fixed annual volume
  hours_per_unit REAL NOT NULL DEFAULT 1,
  microplanning_scope TEXT NOT NULL DEFAULT 'ALL' CHECK (microplanning_scope IN ('ALL', 'FULL_ONLY', 'GUIDE_ONLY')),
  sort_order INTEGER NOT NULL DEFAULT 0,
  notes TEXT
);

CREATE TABLE IF NOT EXISTS manning_simulations (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  filter_json TEXT DEFAULT '{}',
  status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REVISION', 'APPROVED', 'REJECTED', 'APPLIED')),
  approval_request_id INTEGER REFERENCES approval_requests(id) ON DELETE SET NULL,
  total_positions INTEGER NOT NULL DEFAULT 0,
  total_current_std INTEGER NOT NULL DEFAULT 0,
  total_recommended_hc INTEGER NOT NULL DEFAULT 0,
  total_actual_hc INTEGER NOT NULL DEFAULT 0,
  total_delta_std INTEGER NOT NULL DEFAULT 0,
  notes TEXT,
  created_by TEXT,
  approved_by TEXT,
  approved_at TEXT,
  applied_by TEXT,
  applied_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS manning_sim_lines (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  simulation_id INTEGER NOT NULL REFERENCES manning_simulations(id) ON DELETE CASCADE,
  position_id INTEGER NOT NULL REFERENCES positions(id) ON DELETE CASCADE,
  location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  norm_id INTEGER REFERENCES manning_norms(id) ON DELETE SET NULL,
  norm_code TEXT,
  method TEXT NOT NULL,
  driver_key TEXT,
  driver_value REAL NOT NULL DEFAULT 0,
  district_class TEXT,
  roster_system TEXT,
  microplanning_mode TEXT,
  base_fte REAL NOT NULL DEFAULT 0,
  micro_factor REAL NOT NULL DEFAULT 1.0,
  roster_factor REAL NOT NULL DEFAULT 1.0,
  mandah_add REAL NOT NULL DEFAULT 0,
  fte_final REAL NOT NULL DEFAULT 0,
  recommended_hc INTEGER NOT NULL DEFAULT 0,
  current_std_hc INTEGER NOT NULL DEFAULT 0,
  actual_hc INTEGER NOT NULL DEFAULT 0,
  delta_std INTEGER NOT NULL DEFAULT 0,
  gap_vs_actual INTEGER NOT NULL DEFAULT 0,
  calc_detail TEXT
);

CREATE INDEX IF NOT EXISTS idx_loc_drivers_fy ON location_drivers(fiscal_year, location_id);
CREATE INDEX IF NOT EXISTS idx_mandah_sites_loc ON location_mandah_sites(location_id, fiscal_year);
CREATE INDEX IF NOT EXISTS idx_wla_tasks_norm ON manning_wla_tasks(norm_id);
CREATE INDEX IF NOT EXISTS idx_sim_lines_sim ON manning_sim_lines(simulation_id);

-- =============================================================================
-- Fase 4: M6 Budget Capex/Opex + M7 PR/PO & Pengajuan Khusus
-- =============================================================================

CREATE TABLE IF NOT EXISTS budget_lines (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL UNIQUE,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  budget_type TEXT NOT NULL CHECK (budget_type IN ('OPEX', 'CAPEX')),
  org_unit_id INTEGER NOT NULL REFERENCES org_units(id) ON DELETE RESTRICT,
  location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  coa_code TEXT,
  category TEXT NOT NULL,
  title TEXT NOT NULL,
  description TEXT,
  annual_budget REAL NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REVISION', 'APPROVED', 'REJECTED')),
  approval_request_id INTEGER REFERENCES approval_requests(id) ON DELETE SET NULL,
  created_by TEXT,
  updated_by TEXT,
  approved_by TEXT,
  approved_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS budget_monthly (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  budget_line_id INTEGER NOT NULL REFERENCES budget_lines(id) ON DELETE CASCADE,
  month_no INTEGER NOT NULL CHECK (month_no BETWEEN 1 AND 12),
  plan_amount REAL NOT NULL DEFAULT 0,
  actual_direct REAL NOT NULL DEFAULT 0,
  notes TEXT,
  UNIQUE (budget_line_id, month_no)
);

CREATE TABLE IF NOT EXISTS purchase_requests (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  pr_no TEXT NOT NULL UNIQUE,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  pr_type TEXT NOT NULL DEFAULT 'PR_BUDGETED' CHECK (pr_type IN ('PR_BUDGETED', 'PR_SPECIAL')),
  budget_line_id INTEGER REFERENCES budget_lines(id) ON DELETE SET NULL,
  org_unit_id INTEGER NOT NULL REFERENCES org_units(id) ON DELETE RESTRICT,
  location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  requester_user_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  requester_position_id INTEGER REFERENCES positions(id) ON DELETE SET NULL,
  title TEXT NOT NULL,
  description TEXT,
  needed_date TEXT,
  total_amount REAL NOT NULL DEFAULT 0,
  budget_available_at_submit REAL,
  over_budget_amount REAL NOT NULL DEFAULT 0,
  special_justification TEXT,
  status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REVISION', 'APPROVED', 'REJECTED', 'PO_CREATED', 'CLOSED')),
  approval_request_id INTEGER REFERENCES approval_requests(id) ON DELETE SET NULL,
  created_by TEXT,
  approved_by TEXT,
  approved_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS pr_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  pr_id INTEGER NOT NULL REFERENCES purchase_requests(id) ON DELETE CASCADE,
  line_no INTEGER NOT NULL DEFAULT 1,
  item_name TEXT NOT NULL,
  specification TEXT,
  qty REAL NOT NULL DEFAULT 1,
  unit TEXT NOT NULL DEFAULT 'Unit',
  unit_price REAL NOT NULL DEFAULT 0,
  subtotal REAL NOT NULL DEFAULT 0,
  is_capex INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS purchase_orders (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  po_no TEXT NOT NULL UNIQUE,
  pr_id INTEGER NOT NULL REFERENCES purchase_requests(id) ON DELETE RESTRICT,
  budget_line_id INTEGER REFERENCES budget_lines(id) ON DELETE SET NULL,
  vendor_name TEXT NOT NULL,
  vendor_contact TEXT,
  po_date TEXT NOT NULL,
  expected_delivery_date TEXT,
  received_date TEXT,
  po_amount REAL NOT NULL DEFAULT 0,
  received_amount REAL NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'ISSUED' CHECK (status IN ('ISSUED', 'PARTIAL_RECEIVED', 'RECEIVED', 'CLOSED', 'CANCELLED')),
  gr_notes TEXT,
  created_by TEXT,
  updated_by TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE INDEX IF NOT EXISTS idx_budget_fy_ou ON budget_lines(fiscal_year, org_unit_id);
CREATE INDEX IF NOT EXISTS idx_budget_loc ON budget_lines(location_id);
CREATE INDEX IF NOT EXISTS idx_budget_monthly_line ON budget_monthly(budget_line_id, month_no);
CREATE INDEX IF NOT EXISTS idx_pr_budget ON purchase_requests(budget_line_id, status);
CREATE INDEX IF NOT EXISTS idx_pr_fy_type ON purchase_requests(fiscal_year, pr_type, status);
CREATE INDEX IF NOT EXISTS idx_po_pr ON purchase_orders(pr_id);
CREATE INDEX IF NOT EXISTS idx_po_budget ON purchase_orders(budget_line_id, status);

-- =============================================================================
-- Fase 5: M8 Monitoring Aset Planning (Master Kategori, Register, Kalibrasi, Mutasi)
-- =============================================================================

CREATE TABLE IF NOT EXISTS asset_categories (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  code_prefix TEXT NOT NULL DEFAULT 'AST',
  default_useful_life_yr INTEGER NOT NULL DEFAULT 5,
  requires_calibration INTEGER NOT NULL DEFAULT 0,
  default_calibration_months INTEGER NOT NULL DEFAULT 12,
  sort_order INTEGER NOT NULL DEFAULT 50,
  is_active INTEGER NOT NULL DEFAULT 1,
  notes TEXT,
  updated_by TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS assets (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  asset_code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  category_id INTEGER NOT NULL REFERENCES asset_categories(id) ON DELETE RESTRICT,
  brand_model TEXT,
  serial_no TEXT,
  acquisition_date TEXT,
  acquisition_cost REAL NOT NULL DEFAULT 0,
  useful_life_yr INTEGER NOT NULL DEFAULT 5,
  org_unit_id INTEGER REFERENCES org_units(id) ON DELETE SET NULL,
  location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  pic_employee_id INTEGER REFERENCES employees(id) ON DELETE SET NULL,
  po_id INTEGER REFERENCES purchase_orders(id) ON DELETE SET NULL,
  condition TEXT NOT NULL DEFAULT 'GOOD' CHECK (condition IN ('GOOD', 'MINOR_DAMAGE', 'MAJOR_DAMAGE', 'LOST', 'DISPOSED')),
  status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'IN_MAINTENANCE', 'IDLE', 'IN_TRANSFER', 'DISPOSED')),
  last_calibration_date TEXT,
  next_calibration_date TEXT,
  notes TEXT,
  created_by TEXT,
  updated_by TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS asset_logs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  asset_id INTEGER NOT NULL REFERENCES assets(id) ON DELETE CASCADE,
  log_type TEXT NOT NULL CHECK (log_type IN ('CALIBRATION', 'MAINTENANCE', 'AUDIT', 'TRANSFER', 'NOTE')),
  log_date TEXT NOT NULL,
  vendor_or_pic TEXT,
  cost REAL NOT NULL DEFAULT 0,
  condition_after TEXT,
  next_calibration_date TEXT,
  notes TEXT,
  created_by TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS asset_transfers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  transfer_no TEXT NOT NULL UNIQUE,
  asset_id INTEGER NOT NULL REFERENCES assets(id) ON DELETE CASCADE,
  transfer_type TEXT NOT NULL DEFAULT 'TRANSFER' CHECK (transfer_type IN ('TRANSFER', 'DISPOSAL', 'WRITE_OFF')),
  from_location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  to_location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
  from_org_unit_id INTEGER REFERENCES org_units(id) ON DELETE SET NULL,
  to_org_unit_id INTEGER REFERENCES org_units(id) ON DELETE SET NULL,
  from_pic_id INTEGER REFERENCES employees(id) ON DELETE SET NULL,
  to_pic_id INTEGER REFERENCES employees(id) ON DELETE SET NULL,
  reason TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REVISION', 'APPROVED', 'REJECTED')),
  approval_request_id INTEGER REFERENCES approval_requests(id) ON DELETE SET NULL,
  created_by TEXT,
  approved_by TEXT,
  approved_at TEXT,
  executed_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE INDEX IF NOT EXISTS idx_assets_cat ON assets(category_id);
CREATE INDEX IF NOT EXISTS idx_assets_loc ON assets(location_id);
CREATE INDEX IF NOT EXISTS idx_assets_po ON assets(po_id);
CREATE INDEX IF NOT EXISTS idx_assets_calib ON assets(next_calibration_date);
CREATE INDEX IF NOT EXISTS idx_asset_logs_asset ON asset_logs(asset_id, log_date DESC);
CREATE INDEX IF NOT EXISTS idx_asset_transfers_asset ON asset_transfers(asset_id, status);

-- =============================================================================
-- Fase 6: M10 People Development & Succession (Kompetensi, Assessment, Training, Suksesor)
-- =============================================================================

CREATE TABLE IF NOT EXISTS competencies (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  comp_group TEXT NOT NULL DEFAULT 'TECHNICAL_PLANNING' CHECK (comp_group IN ('CORE', 'LEADERSHIP', 'TECHNICAL_PLANNING')),
  description TEXT,
  level_1_desc TEXT DEFAULT 'Basic / Awareness',
  level_2_desc TEXT DEFAULT 'Developing / Guided',
  level_3_desc TEXT DEFAULT 'Competent / Independent',
  level_4_desc TEXT DEFAULT 'Advanced / Mentor',
  level_5_desc TEXT DEFAULT 'Expert / Thought Leader',
  is_active INTEGER NOT NULL DEFAULT 1,
  sort_order INTEGER NOT NULL DEFAULT 50,
  updated_by TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS position_competencies (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  position_id INTEGER NOT NULL REFERENCES positions(id) ON DELETE CASCADE,
  competency_id INTEGER NOT NULL REFERENCES competencies(id) ON DELETE CASCADE,
  target_level INTEGER NOT NULL DEFAULT 3 CHECK (target_level BETWEEN 1 AND 5),
  is_mandatory INTEGER NOT NULL DEFAULT 1,
  notes TEXT,
  updated_by TEXT,
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (position_id, competency_id)
);

CREATE TABLE IF NOT EXISTS competency_assessments (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  employee_id INTEGER NOT NULL REFERENCES employees(id) ON DELETE CASCADE,
  position_id INTEGER REFERENCES positions(id) ON DELETE SET NULL,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  period_key TEXT NOT NULL DEFAULT 'FY',
  assessor_name TEXT,
  assessed_date TEXT,
  competency_fit_pct REAL NOT NULL DEFAULT 0,
  kpi_score_pct REAL,
  nine_box TEXT,
  notes TEXT,
  created_by TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (employee_id, fiscal_year, period_key)
);

CREATE TABLE IF NOT EXISTS assessment_scores (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  assessment_id INTEGER NOT NULL REFERENCES competency_assessments(id) ON DELETE CASCADE,
  competency_id INTEGER NOT NULL REFERENCES competencies(id) ON DELETE CASCADE,
  target_level INTEGER NOT NULL DEFAULT 3 CHECK (target_level BETWEEN 1 AND 5),
  actual_level INTEGER NOT NULL DEFAULT 1 CHECK (actual_level BETWEEN 1 AND 5),
  gap INTEGER NOT NULL DEFAULT 0,
  notes TEXT,
  UNIQUE (assessment_id, competency_id)
);

CREATE TABLE IF NOT EXISTS training_programs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  competency_id INTEGER REFERENCES competencies(id) ON DELETE SET NULL,
  delivery_method TEXT NOT NULL DEFAULT 'IN_CLASS' CHECK (delivery_method IN ('IN_CLASS', 'ON_THE_JOB', 'CERTIFICATION', 'COACHING', 'E_LEARNING')),
  duration_hours INTEGER NOT NULL DEFAULT 16,
  provider TEXT,
  estimated_cost REAL NOT NULL DEFAULT 0,
  is_active INTEGER NOT NULL DEFAULT 1,
  notes TEXT,
  updated_by TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS employee_trainings (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  employee_id INTEGER NOT NULL REFERENCES employees(id) ON DELETE CASCADE,
  program_id INTEGER REFERENCES training_programs(id) ON DELETE SET NULL,
  competency_id INTEGER REFERENCES competencies(id) ON DELETE SET NULL,
  fiscal_year INTEGER NOT NULL DEFAULT 2026,
  title TEXT NOT NULL,
  delivery_method TEXT NOT NULL DEFAULT 'IN_CLASS',
  target_date TEXT,
  completed_date TEXT,
  estimated_cost REAL NOT NULL DEFAULT 0,
  actual_cost REAL NOT NULL DEFAULT 0,
  budget_line_id INTEGER REFERENCES budget_lines(id) ON DELETE SET NULL,
  post_test_score REAL,
  certificate_no TEXT,
  valid_until TEXT,
  status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REVISION', 'APPROVED', 'IN_PROGRESS', 'COMPLETED', 'REJECTED')),
  approval_request_id INTEGER REFERENCES approval_requests(id) ON DELETE SET NULL,
  notes TEXT,
  created_by TEXT,
  approved_by TEXT,
  approved_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS succession_plans (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  target_position_id INTEGER NOT NULL REFERENCES positions(id) ON DELETE CASCADE,
  candidate_employee_id INTEGER NOT NULL REFERENCES employees(id) ON DELETE CASCADE,
  readiness TEXT NOT NULL DEFAULT 'READY_1_2Y' CHECK (readiness IN ('READY_NOW', 'READY_1_2Y', 'READY_2_3Y', 'EMERGENCY')),
  priority_rank INTEGER NOT NULL DEFAULT 1,
  flight_risk TEXT NOT NULL DEFAULT 'LOW' CHECK (flight_risk IN ('LOW', 'MEDIUM', 'HIGH')),
  development_notes TEXT,
  status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'SUBMITTED', 'IN_REVIEW', 'REVISION', 'APPROVED', 'REJECTED')),
  approval_request_id INTEGER REFERENCES approval_requests(id) ON DELETE SET NULL,
  created_by TEXT,
  approved_by TEXT,
  approved_at TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (target_position_id, candidate_employee_id)
);

CREATE INDEX IF NOT EXISTS idx_pos_comp_pos ON position_competencies(position_id);
CREATE INDEX IF NOT EXISTS idx_assess_emp_fy ON competency_assessments(employee_id, fiscal_year);
CREATE INDEX IF NOT EXISTS idx_emp_trn_emp ON employee_trainings(employee_id, fiscal_year);
CREATE INDEX IF NOT EXISTS idx_succ_pos ON succession_plans(target_position_id, readiness);




