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
