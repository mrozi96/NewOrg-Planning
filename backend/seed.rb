# frozen_string_literal: true
require 'json'
require_relative 'auth'
require_relative 'organization'
require_relative 'workflow'
require_relative 'role_charter'
require_relative 'kpi'
require_relative 'development'

module Seed
  def self.run!(db)
    seed_locations(db)
    seed_grade_bands(db)
    seed_approval_limits(db)
    seed_division_profile(db)
    seed_org_and_positions(db)
    seed_users(db)
    seed_sample_employees(db)
    seed_role_charters(db)
    seed_kpis(db)
    seed_manning_calculator(db)
    seed_budget_and_procurement(db)
    seed_assets(db)
    seed_development(db)
  end

  IOP_LOCATIONS_PATH = File.expand_path('../db/iop_master_locations.json', __dir__)

  def self.seed_locations(db)
    return if db.query_one('SELECT COUNT(*) AS c FROM locations')['c'].to_i > 0
    if File.exist?(IOP_LOCATIONS_PATH)
      payload = JSON.parse(File.read(IOP_LOCATIONS_PATH))
      rows = payload['locations'] || []
      stmts = ['BEGIN TRANSACTION;']
      rows.each do |r|
        stmts << "INSERT INTO locations (code, region, mitra, company, district, is_hq, is_active, notes) VALUES (" \
                 "#{db.sql_val(r['code'])}, #{db.sql_val(r['region'])}, #{db.sql_val(r['mitra'])}, " \
                 "#{db.sql_val(r['company'])}, #{db.sql_val(r['district'])}, #{r['is_hq'].to_i}, 1, #{db.sql_val(r['notes'])});"
      end
      stmts << 'COMMIT;'
      db.exec_script(stmts.join("\n"))
      return
    end

    rows = [
      ['HQ-JKT', 'HQ', 'Corporate', 'HQ Forestry Group', 'Jakarta HQ', 1],
      ['PLG-SIMPANG_TIGA', 'Palembang', 'Rimba', 'PT. Bumi Mekar Hijau', 'D.SIMPANG_TIGA', 0],
      ['RIAU-DURI_II', 'Riau', 'APP', 'PT. Arara Abadi', 'D.DURI_II', 0],
      ['KLT-SEBULU', 'Kaltim', 'APP', 'PT. Surya Hutani Jaya', 'D.SEBULU', 0]
    ]
    rows.each do |code, reg, mitra, comp, dist, is_hq|
      db.insert('locations', {
        code: code, region: reg, mitra: mitra, company: comp, district: dist, is_hq: is_hq, is_active: 1
      })
    end
  end

  def self.seed_grade_bands(db)
    return if db.query_one('SELECT COUNT(*) AS c FROM grade_bands')['c'].to_i > 0
    # Matches user-confirmed mapping:
    # Division Head >=12, Dept Head 10-11, Sub Dept Head 9-10, Section Head 8-9, Officer <8
    bands = [
      ['DIVISION_HEAD', 'Division Head', 12, 20, 1, 'Pimpinan tertinggi divisi Planning (>= 12)'],
      ['DEPT_HEAD', 'Department Head', 10, 11, 2, 'Kepala 5 Department (10-11)'],
      ['SUB_DEPT_HEAD', 'Sub Department Head', 9, 10, 3, 'Kepala Sub Department (9-10)'],
      ['SECTION_HEAD', 'Section Head', 8, 9, 4, 'Kepala Section (8-9)'],
      ['SPECIALIST', 'Specialist', 7, 12, 5, 'Jalur fungsional/specialist (dapat diubah di Master)'],
      ['OFFICER', 'Officer', 1, 7, 6, 'Staf / Officer (< 8)']
    ]
    bands.each do |lvl, label, gmin, gmax, ord, notes|
      db.insert('grade_bands', {
        position_level: lvl, label: label, grade_min: gmin, grade_max: gmax, sort_order: ord, notes: notes
      })
    end
  end

  def self.seed_approval_limits(db)
    if db.query_one('SELECT COUNT(*) AS c FROM approval_limits')['c'].to_i == 0
      limits = [
        ['PR_BUDGETED', 'PR Sesuai Budget', 1, 0, 50_000_000, 'SECTION_HEAD', 'procurement', 0, 24, 'Pembelian rutin sesuai budget line'],
        ['PR_BUDGETED', 'PR Sesuai Budget', 2, 50_000_001, 500_000_000, 'DEPT_HEAD', 'finance', 0, 48, 'Verifikasi ketersediaan budget oleh Finance'],
        ['PR_BUDGETED', 'PR Sesuai Budget', 3, 500_000_001, nil, 'DIVISION_HEAD', 'finance', 0, 72, 'Wajib persetujuan Division Head'],
        ['PR_SPECIAL', 'Pengajuan Khusus (Non-Budget)', 1, 0, 100_000_000, 'DEPT_HEAD', 'finance', 1, 48, 'Wajib justifikasi tertulis'],
        ['PR_SPECIAL', 'Pengajuan Khusus (Non-Budget)', 2, 100_000_001, nil, 'DIVISION_HEAD', 'finance', 1, 72, 'Non-budget / melebihi plafon budget'],
        ['BUDGET_OPEX', 'Penyusunan Budget Opex', 1, 0, nil, 'DIVISION_HEAD', 'finance', 0, 96, 'Approval berjenjang dari Section -> Dept -> Div Head'],
        ['BUDGET_CAPEX', 'Penyusunan Budget Capex', 1, 0, nil, 'DIVISION_HEAD', 'finance', 0, 96, 'Memerlukan kajian ROI/manfaat aset'],
        ['JD', 'Role Charter & Job Description', 1, 0, nil, 'DEPT_HEAD', 'hr_admin', 0, 72, 'Final review oleh HR / Planning Admin'],
        ['KPI_TARGET', 'Target KPI Tahunan', 1, 0, nil, 'DEPT_HEAD', nil, 0, 72, 'Cascading dari Division Head ke Department'],
        ['KPI_ACTUAL', 'Realisasi KPI Periodik', 1, 0, nil, 'SECTION_HEAD', nil, 0, 48, 'Approval atasan langsung'],
        ['ASSET_TRANSFER', 'Mutasi / Penghapusan Aset', 1, 0, nil, 'DEPT_HEAD', 'finance', 0, 48, 'Audit kondisi aset sebelum mutasi']
      ]
      limits.each do |doc_type, label, tier, min_a, max_a, req_lvl, sec_role, spec, sla, notes|
        db.insert('approval_limits', {
          doc_type: doc_type, doc_label: label, tier_order: tier,
          min_amount: min_a, max_amount: max_a, required_level: req_lvl,
          secondary_role: sec_role, requires_special_justification: spec,
          sla_hours: sla, is_active: 1, notes: notes, updated_by: 'system'
        })
      end
    end

    # Ensure MANNING_PLAN, TRAINING_PLAN & SUCCESSION_PLAN limits exist (even on already-seeded DBs)
    [
      ['MANNING_PLAN', 'Penetapan Standard Manning', 'DIVISION_HEAD', 'hr_admin', 72, 'Persetujuan hasil kalkulasi Standard Manning sebelum diterapkan ke master manning_standards'],
      ['TRAINING_PLAN', 'Usulan Training & IDP', 'DEPT_HEAD', 'hr_admin', 48, 'Persetujuan rencana training & pengembangan kompetensi karyawan'],
      ['SUCCESSION_PLAN', 'Penetapan Plan Suksesor', 'DIVISION_HEAD', 'hr_admin', 72, 'Persetujuan kandidat suksesor posisi kritikal Planning Division']
    ].each do |dt, lbl, req_lvl, sec, sla, notes|
      next if db.query_one('SELECT COUNT(*) AS c FROM approval_limits WHERE doc_type = ?', [dt])['c'].to_i > 0
      db.insert('approval_limits', {
        doc_type: dt, doc_label: lbl, tier_order: 1, min_amount: 0, max_amount: nil,
        required_level: req_lvl, secondary_role: sec, requires_special_justification: 0,
        sla_hours: sla, is_active: 1, notes: notes, updated_by: 'system'
      })
    end
  end

  def self.seed_division_profile(db)
    return if db.query_one('SELECT COUNT(*) AS c FROM division_profiles')['c'].to_i > 0
    db.insert('division_profiles', {
      fiscal_year: 2026,
      division_name: 'Planning Division — HTI',
      vision: 'Menjadi pusat keunggulan perencanaan hutan tanaman industri yang presisi, berkelanjutan, dan berbasis data geospasial untuk menjamin pasokan kayu yang stabil.',
      mission_json: JSON.generate([
        'Menyusun rencana strategis dan operasional kehutanan (RKU/RKT/BPC/RO) yang akurat dan terintegrasi.',
        'Mengembangkan Forest Management Information System (FMIS) dan pemetaan presisi untuk mendukung keputusan berbasis data.',
        'Mengoptimalkan sumber daya hutan (Forest Resources) melalui proyeksi Growth & Yield yang kredibel.',
        'Menerapkan praktik terbaik pengelolaan lahan gambut (Peat Land Management Best Practices) sesuai regulasi dan standar keberlanjutan.'
      ]),
      values_json: JSON.generate([
        { 'title' => 'Integritas Data', 'description' => 'Setiap keputusan perencanaan berpijak pada data terverifikasi dan transparan.' },
        { 'title' => 'Sinergi Lintas Fungsi', 'description' => 'Menghubungkan HQ, Regional, Mitra, dan Distrik dalam satu irama rencana.' },
        { 'title' => 'Keberlanjutan', 'description' => 'Menjaga keseimbangan produktivitas hutan, hidrologi gambut, dan kepatuhan lingkungan.' },
        { 'title' => 'Keunggulan Eksekusi', 'description' => 'KPI terukur, anggaran disiplin, dan pengawasan tepat waktu.' }
      ]),
      objectives_json: JSON.generate([
        { 'code' => 'OBJ-1', 'title' => 'Akurasi Wood Supply 10Y', 'description' => 'Meningkatkan akurasi proyeksi pasokan kayu dan keseimbangan mill demand.', 'dept_code' => 'DEPT-STR' },
        { 'code' => 'OBJ-2', 'title' => 'Integrasi FMIS & WebGIS', 'description' => 'Single platform untuk perencanaan petak, inventory, dan tracking RKU/RKT.', 'dept_code' => 'DEPT-FMIS' },
        { 'code' => 'OBJ-3', 'title' => 'Kepatuhan & Kinerja Regional', 'description' => 'Seluruh rencana BPC/RO selaras dengan kesiapan operasional di Region & Distrik.', 'dept_code' => 'DEPT-OP' },
        { 'code' => 'OBJ-4', 'title' => 'Optimalisasi MAI & Inventaris Hutan', 'description' => 'Pembaruan berkala standing stock, PSP, dan model Growth & Yield.', 'dept_code' => 'DEPT-FR' },
        { 'code' => 'OBJ-5', 'title' => 'Tata Kelola Lahan Gambut Berkelanjutan', 'description' => 'Monitoring tinggi muka air (TMA) dan best practices di seluruh konsesi gambut.', 'dept_code' => 'DEPT-PLM' }
      ]),
      status: 'ACTIVE',
      updated_by: 'system'
    })
  end

  def self.seed_org_and_positions(db)
    return if db.query_one('SELECT COUNT(*) AS c FROM org_units')['c'].to_i > 0

    hq = db.query_one("SELECT id FROM locations WHERE code = 'HQ-JKT'")['id']
    sum_bmh = db.query_one("SELECT id FROM locations WHERE code = 'PLG-SIMPANG_TIGA'")['id']
    sum_rpp = db.query_one("SELECT id FROM locations WHERE code = 'RIAU-DURI_II'")['id']

    loc_id_by_code = ->(c) { db.query_one('SELECT id FROM locations WHERE code = ?', [c])&.dig('id') }

    # Division
    div_id = db.insert('org_units', {
      code: 'DIV-PLN', name: 'Planning Division', short_name: 'Planning',
      unit_type: 'DIVISION', parent_id: nil, location_id: hq, sort_order: 1,
      description: 'Divisi Perencanaan Hutan Tanaman Industri terintegrasi HQ & Regional.'
    })

    # 5 Confirmed Departments
    depts = [
      ['DEPT-OP', 'Operational Planning & Regional (OP)', 'OP & Regional', 1, 'Perencanaan operasional tahunan, BPC/RO, dan koordinasi perencanaan di Region/Distrik.'],
      ['DEPT-FMIS', 'Forest Management Information System (FMIS)', 'FMIS', 2, 'Sistem informasi kehutanan, WebGIS, remote sensing, dan otomasi data perencanaan.'],
      ['DEPT-STR', 'Strategic Planning', 'Strategic Planning', 3, 'Perencanaan strategis jangka panjang (SwS 10Y), RKU, anggaran & kinerja divisi.'],
      ['DEPT-FR', 'Forest Resources', 'Forest Resources', 4, 'Inventarisasi hutan, biometrika, Growth & Yield, PSP, dan potensi tegakan.'],
      ['DEPT-PLM', 'Peat Land Management Best Practices', 'Peat Land Mgmt', 5, 'Tata kelola lahan gambut, hidrologi, kepatuhan TMA, dan praktik terbaik keberlanjutan.']
    ]
    dept_ids = {}
    depts.each do |code, name, short, ord, desc|
      dept_ids[code] = db.insert('org_units', {
        code: code, name: name, short_name: short, unit_type: 'DEPARTMENT',
        parent_id: div_id, location_id: hq, sort_order: ord, description: desc
      })
    end

    # Sub-Departments OP HQ (under Head of OP at HQ-JKT)
    sub_op_lm = db.insert('org_units', {
      code: 'SUB-OP-LM', name: 'Land Management HQ', short_name: 'Land Mgmt HQ',
      unit_type: 'SUB_DEPARTMENT', parent_id: dept_ids['DEPT-OP'], location_id: hq, sort_order: 1,
      description: 'Sub Department Land Management tingkat HQ di bawah Operational Planning & Regional.'
    })
    sub_op_hq = db.insert('org_units', {
      code: 'SUB-OP-OPHQ', name: 'Operational Planning HQ', short_name: 'OP HQ',
      unit_type: 'SUB_DEPARTMENT', parent_id: dept_ids['DEPT-OP'], location_id: hq, sort_order: 2,
      description: 'Sub Department Operational Planning tingkat HQ di bawah Operational Planning & Regional.'
    })

    # Sub-Departments OP Region (8 Regions)
    op_regions = [
      ['RIAU', 'Riau',      'SUB-OP-RIAU', 'OP Region Riau',      'OP Riau',      'REG-RIAU-PRW', 3, 'Sub Department Operational Planning Region Riau (Perawang)'],
      ['JMB',  'Jambi',     'SUB-OP-JMB',  'OP Region Jambi',     'OP Jambi',     'REG-JMB-TBT',  4, 'Sub Department Operational Planning Region Jambi (Tebing Tinggi)'],
      ['MUBA', 'Muba',      'SUB-OP-MUBA', 'OP Region Muba',      'OP Muba',      'REG-MUBA-JMB', 5, 'Sub Department Operational Planning Region Muba (Jambi)'],
      ['PLG',  'Palembang', 'SUB-OP-PLG',  'OP Region Palembang', 'OP Palembang', 'REG-PLG-PLG',  6, 'Sub Department Operational Planning Region Palembang (Palembang)'],
      ['BBL',  'Babel',     'SUB-OP-BBL',  'OP Region Babel',     'OP Babel',     'REG-BBL-PGK',  7, 'Sub Department Operational Planning Region Babel (Pangkalpinang)'],
      ['KLB',  'Kalbar',    'SUB-OP-KLB',  'OP Region Kalbar',    'OP Kalbar',    'REG-KLB-PTK',  8, 'Sub Department Operational Planning Region Kalbar (Pontianak)'],
      ['KLT',  'Kaltim',    'SUB-OP-KLT',  'OP Region Kaltim',    'OP Kaltim',    'REG-KLT-SMD',  9, 'Sub Department Operational Planning Region Kaltim (Samarinda)'],
      ['KTG',  'Kalteng',   'SUB-OP-KTG',  'OP Region Kalteng',   'OP Kalteng',   'REG-KTG-SPT', 10, 'Sub Department Operational Planning Region Kalteng (Sampit)']
    ]
    sub_op_ids = {}
    sub_op_locs = {}
    op_regions.each do |_rc, _reg, code, name, short, loc_code, ord, desc|
      lid = loc_id_by_code.call(loc_code)
      sub_op_locs[code] = lid
      sub_op_ids[code] = db.insert('org_units', {
        code: code, name: name, short_name: short, unit_type: 'SUB_DEPARTMENT',
        parent_id: dept_ids['DEPT-OP'], location_id: lid, sort_order: ord, description: desc
      })
    end
    sec_fmis_gis = db.insert('org_units', {
      code: 'SEC-FMIS-GIS', name: 'GIS & Remote Sensing Section', short_name: 'GIS & RS',
      unit_type: 'SECTION', parent_id: dept_ids['DEPT-FMIS'], location_id: hq, sort_order: 1
    })
    sec_str_bpc = db.insert('org_units', {
      code: 'SEC-STR-BPC', name: 'Wood Supply & RKU Section', short_name: 'SwS & RKU',
      unit_type: 'SECTION', parent_id: dept_ids['DEPT-STR'], location_id: hq, sort_order: 1
    })
    sec_fr_gy = db.insert('org_units', {
      code: 'SEC-FR-GY', name: 'Growth & Yield Section', short_name: 'G&Y',
      unit_type: 'SECTION', parent_id: dept_ids['DEPT-FR'], location_id: hq, sort_order: 1
    })
    sec_plm_hyd = db.insert('org_units', {
      code: 'SEC-PLM-HYD', name: 'Peat Hydrology & Compliance Section', short_name: 'Hydrology',
      unit_type: 'SECTION', parent_id: dept_ids['DEPT-PLM'], location_id: sum_bmh, sort_order: 1
    })

    # Positions (single source of truth for OChart, JD, KPI, Manning, Approval)
    add_pos = lambda do |code, title, ou, lvl, gmin, gmax, sup, loc, is_head, is_crit, std_hc|
      pid = db.insert('positions', {
        code: code, title: title, org_unit_id: ou, position_level: lvl,
        grade_min: gmin, grade_max: gmax, reports_to_position_id: sup,
        location_id: loc, is_head: is_head ? 1 : 0, is_critical: is_crit ? 1 : 0, is_active: 1
      })
      db.insert('manning_standards', {
        position_id: pid, location_id: loc, fiscal_year: 2026, standard_hc: std_hc
      })
      pid
    end

    p_div = add_pos.call('POS-DIV-01', 'Corporate Planning Head HQ', div_id, 'DIVISION_HEAD', 12, 20, nil, hq, true, true, 1)

    p_op  = add_pos.call('POS-OP-H', 'Head of Operational Planning & Regional', dept_ids['DEPT-OP'], 'DEPT_HEAD', 10, 11, p_div, hq, true, true, 1)
    p_fms = add_pos.call('POS-FMIS-H', 'Head of FMIS', dept_ids['DEPT-FMIS'], 'DEPT_HEAD', 10, 11, p_div, hq, true, true, 1)
    p_str = add_pos.call('POS-STR-H', 'Head of Strategic Planning', dept_ids['DEPT-STR'], 'DEPT_HEAD', 10, 11, p_div, hq, true, true, 1)
    p_fr  = add_pos.call('POS-FR-H', 'Head of Forest Resources', dept_ids['DEPT-FR'], 'DEPT_HEAD', 10, 11, p_div, hq, true, true, 1)
    p_plm = add_pos.call('POS-PLM-H', 'Head of Peat Land Management', dept_ids['DEPT-PLM'], 'DEPT_HEAD', 10, 11, p_div, hq, true, true, 1)

    # OP HQ subtree (under Head of OP at HQ-JKT)
    p_lm_h = add_pos.call('POS-OP-LM-H', 'Land Management Head', sub_op_lm, 'SUB_DEPT_HEAD', 9, 10, p_op, hq, true, true, 1)
    add_pos.call('POS-OP-LM-SP', 'Land Management Specialist', sub_op_lm, 'SPECIALIST', 7, 12, p_lm_h, hq, false, false, 1)

    p_ophq_h = add_pos.call('POS-OP-HQ-H', 'Operational Planning Head', sub_op_hq, 'SUB_DEPT_HEAD', 9, 10, p_op, hq, true, true, 1)
    add_pos.call('POS-OP-HQ-SSP', 'Operational Planning Senior Specialist', sub_op_hq, 'SPECIALIST', 9, 12, p_ophq_h, hq, false, false, 1)
    add_pos.call('POS-OP-HQ-SP', 'Operational Planning Specialist', sub_op_hq, 'SPECIALIST', 7, 10, p_ophq_h, hq, false, false, 1)

    # OP subtree: 8 Regional Sub Dept Heads -> Tactical Planning, License, & Planning Distrik (per IOP district)
    sub_head_ids = {}
    op_regions.each do |rc, reg, sub_code, _name, _short, _loc_code, _ord, _desc|
      crit = %w[RIAU JMB PLG KLB KLT].include?(rc)
      sub_head_ids[rc] = add_pos.call(
        "POS-OP-#{rc}-H", "Sub Dept Head OP Region #{reg}", sub_op_ids[sub_code],
        'SUB_DEPT_HEAD', 9, 10, p_op, sub_op_locs[sub_code], true, crit, 1
      )
    end

    # Batch-insert all Regional Sections (Tactical Planning, License) and District Sections (Planning Distrik)
    district_locs_by_region = db.query(
      "SELECT id, code, region, district, company FROM locations WHERE is_active = 1 AND is_hq = 0 AND mitra != 'Regional Office' AND district != '-' ORDER BY region, district"
    ).group_by { |l| l['region'] }

    ou_stmts = ['BEGIN TRANSACTION;']
    op_regions.each do |rc, reg, sub_code, _name, _short, _loc_code, _ord, _desc|
      pid = sub_op_ids[sub_code]
      rloc = sub_op_locs[sub_code]
      ou_stmts << "INSERT INTO org_units (code, name, short_name, unit_type, parent_id, location_id, sort_order, description) VALUES (" \
                  "#{db.sql_val("SEC-OP-#{rc}-TAC")}, #{db.sql_val("Tactical Planning #{reg}")}, #{db.sql_val("Tactical #{reg}")}, " \
                  "'SECTION', #{pid}, #{db.sql_val(rloc)}, 1, #{db.sql_val("Section Tactical Planning Region #{reg}")});"
      ou_stmts << "INSERT INTO org_units (code, name, short_name, unit_type, parent_id, location_id, sort_order, description) VALUES (" \
                  "#{db.sql_val("SEC-OP-#{rc}-LIC")}, #{db.sql_val("License #{reg}")}, #{db.sql_val("License #{reg}")}, " \
                  "'SECTION', #{pid}, #{db.sql_val(rloc)}, 2, #{db.sql_val("Section License Region #{reg}")});"
      (district_locs_by_region[reg] || []).each_with_index do |dl, idx|
        ou_stmts << "INSERT INTO org_units (code, name, short_name, unit_type, parent_id, location_id, sort_order, description) VALUES (" \
                    "#{db.sql_val("SEC-DP-#{dl['code']}")}, #{db.sql_val("Planning Distrik #{dl['district']}")}, #{db.sql_val("DP #{dl['district']}")}, " \
                    "'SECTION', #{pid}, #{dl['id'].to_i}, #{idx + 3}, #{db.sql_val("Planning Distrik #{dl['district']} (#{dl['company']})")});"
      end
    end
    ou_stmts << 'COMMIT;'
    db.exec_script(ou_stmts.join("\n"))

    ou_id_by_code = db.query('SELECT id, code FROM org_units').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }

    # Batch-insert Section Head positions first (Tactical Planning Head, License Head, Planning Distrik Head)
    head_stmts = ['BEGIN TRANSACTION;']
    op_regions.each do |rc, reg, sub_code, _name, _short, _loc_code, _ord, _desc|
      sup_id = sub_head_ids[rc]
      rloc = sub_op_locs[sub_code]
      tac_ou = ou_id_by_code["SEC-OP-#{rc}-TAC"]
      lic_ou = ou_id_by_code["SEC-OP-#{rc}-LIC"]
      head_stmts << "INSERT INTO positions (code, title, org_unit_id, position_level, grade_min, grade_max, reports_to_position_id, location_id, is_head, is_critical, is_active) VALUES (" \
                    "#{db.sql_val("POS-OP-#{rc}-TAC-H")}, #{db.sql_val("Tactical Planning Head #{reg}")}, #{tac_ou}, 'SECTION_HEAD', 8, 9, #{sup_id}, #{db.sql_val(rloc)}, 1, 1, 1);"
      head_stmts << "INSERT INTO positions (code, title, org_unit_id, position_level, grade_min, grade_max, reports_to_position_id, location_id, is_head, is_critical, is_active) VALUES (" \
                    "#{db.sql_val("POS-OP-#{rc}-LIC-H")}, #{db.sql_val("License Head #{reg}")}, #{lic_ou}, 'SECTION_HEAD', 8, 9, #{sup_id}, #{db.sql_val(rloc)}, 1, 0, 1);"
      (district_locs_by_region[reg] || []).each do |dl|
        dp_ou = ou_id_by_code["SEC-DP-#{dl['code']}"]
        head_stmts << "INSERT INTO positions (code, title, org_unit_id, position_level, grade_min, grade_max, reports_to_position_id, location_id, is_head, is_critical, is_active) VALUES (" \
                      "#{db.sql_val("POS-DP-#{dl['code']}-H")}, #{db.sql_val("Planning Distrik Head #{dl['district']}")}, #{dp_ou}, 'SECTION_HEAD', 8, 9, #{sup_id}, #{dl['id'].to_i}, 1, 0, 1);"
      end
    end
    head_stmts << 'COMMIT;'
    db.exec_script(head_stmts.join("\n"))

    pos_id_by_code = db.query('SELECT id, code FROM positions').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }

    # Batch-insert Officer positions under each Section Head (Tactical Officer, License Officer, & District Operational Planning / GIS Technician / Forest Surveyor)
    off_stmts = ['BEGIN TRANSACTION;']
    op_regions.each do |rc, reg, sub_code, _name, _short, _loc_code, _ord, _desc|
      rloc = sub_op_locs[sub_code]
      tac_ou = ou_id_by_code["SEC-OP-#{rc}-TAC"]
      lic_ou = ou_id_by_code["SEC-OP-#{rc}-LIC"]
      tac_h  = pos_id_by_code["POS-OP-#{rc}-TAC-H"]
      lic_h  = pos_id_by_code["POS-OP-#{rc}-LIC-H"]
      off_stmts << "INSERT INTO positions (code, title, org_unit_id, position_level, grade_min, grade_max, reports_to_position_id, location_id, is_head, is_critical, is_active) VALUES (" \
                   "#{db.sql_val("POS-OP-#{rc}-TAC-O")}, #{db.sql_val("Tactical Planning Officer #{reg}")}, #{tac_ou}, 'OFFICER', 1, 7, #{tac_h}, #{db.sql_val(rloc)}, 0, 0, 1);"
      off_stmts << "INSERT INTO positions (code, title, org_unit_id, position_level, grade_min, grade_max, reports_to_position_id, location_id, is_head, is_critical, is_active) VALUES (" \
                   "#{db.sql_val("POS-OP-#{rc}-LIC-O")}, #{db.sql_val("License Officer #{reg}")}, #{lic_ou}, 'OFFICER', 1, 7, #{lic_h}, #{db.sql_val(rloc)}, 0, 0, 1);"
      (district_locs_by_region[reg] || []).each do |dl|
        dp_ou = ou_id_by_code["SEC-DP-#{dl['code']}"]
        dp_h  = pos_id_by_code["POS-DP-#{dl['code']}-H"]
        lid   = dl['id'].to_i
        off_stmts << "INSERT INTO positions (code, title, org_unit_id, position_level, grade_min, grade_max, reports_to_position_id, location_id, is_head, is_critical, is_active) VALUES (" \
                     "#{db.sql_val("POS-DP-#{dl['code']}-OP")}, #{db.sql_val("Operational Planning #{dl['district']}")}, #{dp_ou}, 'OFFICER', 1, 7, #{dp_h}, #{lid}, 0, 0, 1);"
        off_stmts << "INSERT INTO positions (code, title, org_unit_id, position_level, grade_min, grade_max, reports_to_position_id, location_id, is_head, is_critical, is_active) VALUES (" \
                     "#{db.sql_val("POS-DP-#{dl['code']}-GIS")}, #{db.sql_val("GIS Technician #{dl['district']}")}, #{dp_ou}, 'OFFICER', 1, 7, #{dp_h}, #{lid}, 0, 0, 1);"
        off_stmts << "INSERT INTO positions (code, title, org_unit_id, position_level, grade_min, grade_max, reports_to_position_id, location_id, is_head, is_critical, is_active) VALUES (" \
                     "#{db.sql_val("POS-DP-#{dl['code']}-FS")}, #{db.sql_val("Forest Surveyor #{dl['district']}")}, #{dp_ou}, 'OFFICER', 1, 7, #{dp_h}, #{lid}, 0, 0, 1);"
      end
    end
    # Ensure every newly inserted OP position has a FY 2026 manning_standards row (default standard_hc = 1)
    off_stmts << "INSERT OR IGNORE INTO manning_standards (position_id, location_id, fiscal_year, standard_hc) " \
                 "SELECT id, location_id, 2026, 1 FROM positions WHERE id NOT IN (SELECT position_id FROM manning_standards WHERE fiscal_year = 2026);"
    off_stmts << 'COMMIT;'
    db.exec_script(off_stmts.join("\n"))

    # FMIS subtree
    p_gis_s = add_pos.call('POS-FMIS-GIS-S', 'Section Head GIS & Remote Sensing', sec_fmis_gis, 'SECTION_HEAD', 8, 9, p_fms, hq, true, true, 1)
    add_pos.call('POS-FMIS-SP', 'GIS & Data Specialist', sec_fmis_gis, 'SPECIALIST', 7, 12, p_gis_s, hq, false, false, 2)
    add_pos.call('POS-FMIS-O', 'FMIS Analyst Officer', sec_fmis_gis, 'OFFICER', 1, 7, p_gis_s, hq, false, false, 2)

    # Strategic Planning subtree
    p_str_s = add_pos.call('POS-STR-S', 'Section Head Wood Supply & RKU', sec_str_bpc, 'SECTION_HEAD', 8, 9, p_str, hq, true, true, 1)
    add_pos.call('POS-STR-SP', 'Strategic Modeling Specialist', sec_str_bpc, 'SPECIALIST', 7, 12, p_str_s, hq, false, false, 2)
    add_pos.call('POS-STR-O', 'Planning & Budget Officer', sec_str_bpc, 'OFFICER', 1, 7, p_str_s, hq, false, false, 2)

    # Forest Resources subtree
    p_fr_s = add_pos.call('POS-FR-GY-S', 'Section Head Growth & Yield', sec_fr_gy, 'SECTION_HEAD', 8, 9, p_fr, hq, true, true, 1)
    add_pos.call('POS-FR-SP', 'Biometrics & Inventory Specialist', sec_fr_gy, 'SPECIALIST', 7, 12, p_fr_s, hq, false, false, 2)

    # Peat Land Management subtree
    p_plm_s = add_pos.call('POS-PLM-HYD-S', 'Section Head Peat Hydrology', sec_plm_hyd, 'SECTION_HEAD', 8, 9, p_plm, sum_bmh, true, true, 1)
    add_pos.call('POS-PLM-O', 'Peat Compliance Officer', sec_plm_hyd, 'OFFICER', 1, 7, p_plm_s, sum_bmh, false, false, 2)

    Organization.rebuild_position_path(db)
  end

  def self.seed_users(db)
    if db.query_one('SELECT COUNT(*) AS c FROM users')['c'].to_i == 0
      pos_div = db.query_one("SELECT id, org_unit_id FROM positions WHERE code = 'POS-DIV-01'")
      pos_op  = db.query_one("SELECT id, org_unit_id FROM positions WHERE code = 'POS-OP-H'")
      pos_bmh = db.query_one("SELECT id, org_unit_id FROM positions WHERE code = 'POS-DP-PLG-SIMPANG_TIGA-H'")

      defaults = [
        ['admin', 'admin123', 'Super Admin NewOrg', 'admin@planning.local', 'super_admin', nil, nil, []],
        ['hradmin', 'hradmin123', 'HR / Planning Admin', 'hr@planning.local', 'hr_admin', nil, nil, []],
        ['divhead', 'divhead123', 'Hendra Wijaya', 'hendra@planning.local', 'division_head', pos_div&.dig('id'), pos_div&.dig('org_unit_id'), []],
        ['ophead', 'ophead123', 'Rina Hartati', 'rina@planning.local', 'dept_head', pos_op&.dig('id'), pos_op&.dig('org_unit_id'), []],
        ['bmhsec', 'bmhsec123', 'Budi Santoso', 'budi@planning.local', 'section_head', pos_bmh&.dig('id'), pos_bmh&.dig('org_unit_id'), [['Palembang', 'Rimba', 'PT. Bumi Mekar Hijau', 'D.SIMPANG_TIGA']]],
        ['viewer', 'viewer123', 'Management Viewer', 'viewer@planning.local', 'viewer', nil, nil, []]
      ]
      defaults.each do |u, pw, name, email, role, pid, ouid, scopes|
        salt = SecureRandom.hex(8)
        uid = db.insert('users', {
          username: u, password_hash: Auth.hash_password(pw, salt), salt: salt,
          full_name: name, email: email, role: role,
          position_id: pid, org_unit_id: ouid, is_active: 1
        })
        scopes.each do |reg, mitra, comp, dist|
          db.insert('user_scopes', {
            user_id: uid, region: reg, mitra: mitra, company: comp, district: dist
          })
        end
      end
    end

    # Ensure Finance & Procurement demo accounts exist (even on existing DBs)
    [
      ['finance', 'finance123', 'Ratna Dewi (Finance)', 'finance@planning.local', 'finance'],
      ['proc', 'proc123', 'Hadi Santoso (Procurement)', 'proc@planning.local', 'procurement']
    ].each do |u, pw, name, email, role|
      next if db.query_one('SELECT id FROM users WHERE username = ?', [u])
      salt = SecureRandom.hex(8)
      db.insert('users', {
        username: u, password_hash: Auth.hash_password(pw, salt), salt: salt,
        full_name: name, email: email, role: role, is_active: 1
      })
    end
  end

  def self.seed_sample_employees(db)
    return if db.query_one('SELECT COUNT(*) AS c FROM employees')['c'].to_i > 0

    pos_map = db.query('SELECT id, code, location_id FROM positions').each_with_object({}) { |p, h| h[p['code']] = p }
    emps = [
      ['PLN-0001', 'Hendra Wijaya', '3171011205750001', 'L', '1975-05-12', 'hendra.w@planning.local', '0812-1000-0001', 'S2', 'Kehutanan', '2004-03-01', 14, 'POS-DIV-01', 'Band E1'],
      ['PLN-0002', 'Rina Hartati', '3171024408810002', 'P', '1981-08-04', 'rina.h@planning.local', '0812-1000-0002', 'S2', 'Manajemen Hutan', '2008-07-15', 11, 'POS-OP-H', 'Band M2'],
      ['PLN-0003', 'Adi Nugroho', '3171031902830003', 'L', '1983-02-19', 'adi.n@planning.local', '0812-1000-0003', 'S2', 'Sistem Informasi / GIS', '2010-01-10', 11, 'POS-FMIS-H', 'Band M2'],
      ['PLN-0004', 'Siti Rahmawati', '3171045511820004', 'P', '1982-11-15', 'siti.r@planning.local', '0812-1000-0004', 'S2', 'Ekonomi Sumber Daya Hutan', '2009-09-01', 11, 'POS-STR-H', 'Band M2'],
      ['PLN-0005', 'Darmawan Putra', '3171052306800005', 'L', '1980-06-23', 'darmawan.p@planning.local', '0812-1000-0005', 'S2', 'Silvikultur', '2007-04-02', 11, 'POS-FR-H', 'Band M2'],
      ['PLN-0006', 'Maya Kusuma', '3171066709840006', 'P', '1984-09-27', 'maya.k@planning.local', '0812-1000-0006', 'S2', 'Hidrologi / Ilmu Tanah', '2011-05-12', 10, 'POS-PLM-H', 'Band M1'],
      ['PLN-0007', 'Fajar Prasetyo', '1671011404860007', 'L', '1986-04-14', 'fajar.p@planning.local', '0812-1000-0007', 'S1', 'Kehutanan', '2012-08-01', 9, 'POS-OP-PLG-H', 'Band S3'],
      ['PLN-0008', 'Budi Santoso', '1671022103890008', 'L', '1989-03-21', 'budi.s@planning.local', '0812-1000-0008', 'S1', 'Manajemen Hutan', '2015-02-01', 8, 'POS-DP-PLG-SIMPANG_TIGA-H', 'Band S2'],
      ['PLN-0009', 'Riko Saputra', '1671031005950009', 'L', '1995-05-10', 'riko.s@planning.local', '0812-1000-0009', 'S1', 'Kehutanan', '2021-01-15', 6, 'POS-DP-PLG-SIMPANG_TIGA-OP', 'Band O3'],
      ['PLN-0010', 'Nadia Lestari', '1671044807960010', 'P', '1996-07-08', 'nadia.l@planning.local', '0812-1000-0010', 'S1', 'Perencanaan Wilayah', '2022-03-01', 5, 'POS-DP-PLG-SIMPANG_TIGA-GIS', 'Band O2'],
      ['PLN-0011', 'Agus Setiawan', '1471010901880011', 'L', '1988-01-09', 'agus.s@planning.local', '0812-1000-0011', 'S1', 'Kehutanan', '2014-06-01', 8, 'POS-DP-RIAU-DURI_II-H', 'Band S2'],
      ['PLN-0012', 'Dewi Anggraini', '3171075102900012', 'P', '1990-02-11', 'dewi.a@planning.local', '0812-1000-0012', 'S1', 'Geografi / Penginderaan Jauh', '2016-04-01', 9, 'POS-FMIS-GIS-S', 'Band S3'],
      ['PLN-0013', 'Kevin Pratama', '3171082808920013', 'L', '1992-08-28', 'kevin.p@planning.local', '0812-1000-0013', 'S1', 'Geodesi', '2018-09-10', 8, 'POS-FMIS-SP', 'Band SP2'],
      ['PLN-0014', 'Tari Wulandari', '3171096012970014', 'P', '1997-12-20', 'tari.w@planning.local', '0812-1000-0014', 'S1', 'Informatika', '2023-02-01', 5, 'POS-FMIS-O', 'Band O2'],
      ['PLN-0015', 'Arif Hidayat', '3171101503870015', 'L', '1987-03-15', 'arif.h@planning.local', '0812-1000-0015', 'S2', 'Kehutanan', '2013-11-01', 9, 'POS-STR-S', 'Band S3'],
      ['PLN-0016', 'Lina Marlina', '3171115206930016', 'P', '1993-06-12', 'lina.m@planning.local', '0812-1000-0016', 'S1', 'Riset Operasi / Matematika', '2019-07-01', 8, 'POS-STR-SP', 'Band SP2'],
      ['PLN-0017', 'Bagus Mahendra', '3171120411950017', 'L', '1995-11-04', 'bagus.m@planning.local', '0812-1000-0017', 'S1', 'Akuntansi', '2021-08-01', 6, 'POS-STR-O', 'Band O3'],
      ['PLN-0018', 'Yusuf Kurniawan', '3171131907890018', 'L', '1989-07-19', 'yusuf.k@planning.local', '0812-1000-0018', 'S1', 'Biometrika Hutan', '2015-10-01', 8, 'POS-FR-GY-S', 'Band S2'],
      ['PLN-0019', 'Fitri Handayani', '3171144304920019', 'P', '1992-04-03', 'fitri.h@planning.local', '0812-1000-0019', 'S2', 'Statistika Kehutanan', '2018-05-01', 8, 'POS-FR-SP', 'Band SP2'],
      ['PLN-0020', 'Teguh Widodo', '1671051608900020', 'L', '1990-08-16', 'teguh.w@planning.local', '0812-1000-0020', 'S1', 'Teknik Pengairan', '2016-11-01', 8, 'POS-PLM-HYD-S', 'Band S2'],
      ['PLN-0021', 'Indah Permata', '1671065909960021', 'P', '1996-09-19', 'indah.p@planning.local', '0812-1000-0021', 'S1', 'Ilmu Tanah', '2022-06-01', 5, 'POS-PLM-O', 'Band O2']
    ]

    emps.each do |no, name, nik, gender, bdate, email, phone, edu, major, join_d, grade, pos_code, sal|
      pos = pos_map[pos_code]
      loc_id = pos ? pos['location_id'] : nil
      eid = db.insert('employees', {
        emp_no: no, full_name: name, nik: nik, gender: gender, birth_date: bdate,
        email: email, phone: phone, education: edu, major: major, join_date: join_d,
        employment_status: 'PERMANENT', grade: grade, base_location_id: loc_id,
        salary_band: sal, is_active: 1
      })
      if pos
        db.insert('assignments', {
          employee_id: eid, position_id: pos['id'], location_id: loc_id,
          assignment_type: 'PRIMARY', start_date: join_d, is_current: 1
        })
      end
    end
  end

  def self.seed_role_charters(db)
    return if db.query_one('SELECT COUNT(*) AS c FROM role_charters')['c'].to_i > 0

    pos_map = db.query('SELECT id, code, title, location_id FROM positions').each_with_object({}) { |p, h| h[p['code']] = p }
    add_rc = lambda do |pos_code, status, purpose, auth_notes, qual, comps, kpis, rels|
      p = pos_map[pos_code]
      return nil unless p
      db.insert('role_charters', {
        position_id: p['id'],
        version: 1,
        fiscal_year: 2026,
        status: status,
        job_purpose: purpose,
        authority_notes: auth_notes,
        qualifications: qual,
        competencies_json: JSON.generate(comps),
        kpi_highlights_json: JSON.generate(kpis),
        working_relationships_json: JSON.generate(rels),
        updated_by: 'system',
        approved_by: status == 'APPROVED' ? 'system' : nil,
        approved_at: status == 'APPROVED' ? Time.now.utc.strftime('%Y-%m-%d %H:%M:%S') : nil
      })
    end

    add_acc = lambda do |rc_id, pos_code, parent_id, code, area, statement, output, weight, ord|
      p = pos_map[pos_code]
      return nil unless rc_id && p
      db.insert('jd_accountabilities', {
        role_charter_id: rc_id,
        position_id: p['id'],
        parent_accountability_id: parent_id,
        code: code, area: area, statement: statement,
        output_indicator: output, weight_pct: weight, sort_order: ord
      })
    end

    # 1. Division Head (Top / Root)
    rc_div = add_rc.call(
      'POS-DIV-01', 'APPROVED',
      'Memimpin seluruh strategi, tata kelola, dan eksekusi Divisi Planning HTI untuk memastikan kesinambungan pasokan kayu (Wood Supply 10Y), akurasi sistem FMIS, produktivitas tegakan, dan kepatuhan pengelolaan lahan gambut.',
      'Menyetujui RKU/RKT/BPC/RO divisi, anggaran Capex/Opex divisi, PR >= Rp 500 jt, dan Role Charter seluruh kepala departemen.',
      'S2 Kehutanan / Manajemen; min. 12 tahun pengalaman di HTI & perencanaan strategis.',
      ['Strategic Leadership', 'Forestry Planning', 'Financial Acumen', 'Stakeholder Management'],
      ['Akurasi Wood Supply 10Y >= 95%', 'Fill Rate Manpower Planning >= 92%', 'Kepatuhan RKU/RKT 100%'],
      ['Internal: COO, Mill Supply, Operations, Finance', 'External: KLHK, BRGM, Mitra Kehutanan']
    )
    a_div_op  = add_acc.call(rc_div, 'POS-DIV-01', nil, 'DIV-A1', 'Operational Alignment', 'Memastikan seluruh rencana operasional tahunan (BPC/RO) di Region & Distrik selaras dengan kapasitas mill dan target divisi.', 'Rencana BPC/RO disahkan tepat waktu & deviasi < 5%', 25, 1)
    a_div_fms = add_acc.call(rc_div, 'POS-DIV-01', nil, 'DIV-A2', 'FMIS & Digitalisasi', 'Mengawal integrasi Forest Management Information System (FMIS) dan WebGIS sebagai single source of truth.', 'Adopsi sistem 100% di seluruh Region/Distrik', 20, 2)
    a_div_str = add_acc.call(rc_div, 'POS-DIV-01', nil, 'DIV-A3', 'Strategic Wood Supply', 'Menjamin ketahanan pasokan kayu jangka panjang 10 tahun dan pengendalian anggaran divisi.', 'Dokumen SwS 10Y & Budget Tahunan tercapai', 25, 3)
    a_div_fr  = add_acc.call(rc_div, 'POS-DIV-01', nil, 'DIV-A4', 'Forest Resources & Yield', 'Memastikan validitas data inventaris hutan, biometrika, dan proyeksi Growth & Yield.', 'Akurasi model MAI & standing stock >= 92%', 15, 4)
    a_div_plm = add_acc.call(rc_div, 'POS-DIV-01', nil, 'DIV-A5', 'Peat Land Sustainability', 'Menjamin kepatuhan praktik terbaik pengelolaan lahan gambut & hidrologi di seluruh konsesi.', 'Kepatuhan TMA & regulasi gambut 100%', 15, 5)

    # 2. 5 Department Heads (each linked to Division Head's accountabilities)
    rc_op = add_rc.call(
      'POS-OP-H', 'APPROVED',
      'Mengkoordinasikan penyusunan dan pengendalian rencana operasional tahunan (BPC/RO) di seluruh Region, Mitra, Company, dan Distrik.',
      'Menyetujui PR sesuai budget Rp 50–500 jt, JD Section/Sub Dept OP, dan revisi RO regional.',
      'S1/S2 Kehutanan; min. 8 tahun pengalaman perencanaan operasional HTI.',
      ['Operational Planning', 'Regional Coordination', 'Problem Solving', 'Leadership'],
      ['Ketepatan waktu submit BPC/RO 100%', 'Realisasi tanam & panen vs rencana >= 95%'],
      ['Internal: Region Heads, District Planners, Strategic Planning', 'External: Mitra HTI']
    )
    a_op_1 = add_acc.call(rc_op, 'POS-OP-H', a_div_op, 'OP-A1', 'BPC & RO Regional', 'Menyusun dan memvalidasi rencana operasional tanam/panen tahunan dan bulanan seluruh wilayah.', 'Dokumen BPC/RO disetujui sebelum cut-off', 50, 1)
    add_acc.call(rc_op, 'POS-OP-H', a_div_op, 'OP-A2', 'Monitoring Kinerja Distrik', 'Melakukan evaluasi deviasi rencana vs aktual di lapangan serta eskalasi bottleneck.', 'Laporan closing bulanan & action plan', 50, 2)

    rc_fmis = add_rc.call(
      'POS-FMIS-H', 'APPROVED',
      'Mengelola arsitektur, kualitas data, dan pengembangan FMIS serta WebGIS untuk mendukung keputusan perencanaan.',
      'Menyetujui spesifikasi data geospasial & akses sistem FMIS.',
      'S1/S2 GIS / Sistem Informasi; min. 7 tahun pengalaman.',
      ['GIS & Remote Sensing', 'Data Governance', 'System Architecture'],
      ['Uptime FMIS >= 99.5%', 'Update citra & peta petak sesuai SLA'],
      ['Internal: IT, All Planning Depts, Field Teams']
    )
    add_acc.call(rc_fmis, 'POS-FMIS-H', a_div_fms, 'FMIS-A1', 'Platform FMIS & WebGIS', 'Mengembangkan dan memelihara platform WebGIS & database petak terintegrasi.', 'Release fitur tepat waktu & data konsisten', 60, 1)
    add_acc.call(rc_fmis, 'POS-FMIS-H', a_div_fms, 'FMIS-A2', 'Remote Sensing & Audit Peta', 'Menjamin akurasi batas konsesi, RKU/RKT, dan hasil interpretasi citra satelit.', 'Error topologi < 1%', 40, 2)

    rc_str = add_rc.call(
      'POS-STR-H', 'APPROVED',
      'Memimpin perencanaan jangka panjang (SwS 10Y), penyusunan RKU, dan kontrol anggaran Capex/Opex divisi.',
      'Merekomendasikan skenario SwS 10Y dan pagu budget tahunan ke Division Head.',
      'S1/S2 Kehutanan / Ekonomi Hutan; min. 8 tahun pengalaman.',
      ['Long-Term Modeling', 'Budgeting & Control', 'Policy Analysis'],
      ['Simulasi skenario SwS selesai tepat waktu', 'Varians budget divisi <= 5%'],
      ['Internal: Finance, Mill Planning, Top Management']
    )
    add_acc.call(rc_str, 'POS-STR-H', a_div_str, 'STR-A1', 'Wood Supply 10Y & RKU', 'Menjalankan simulasi optimasi pasokan kayu dan kesesuaian terhadap RKU.', 'Skenario baseline & alternatif disahkan', 60, 1)
    add_acc.call(rc_str, 'POS-STR-H', a_div_str, 'STR-A2', 'Budget & Performance Control', 'Mengkoordinasikan penyusunan budget tahunan dan tracking KPI lintas departemen.', 'Laporan KPI & budget bulanan', 40, 2)

    rc_fr = add_rc.call(
      'POS-FR-H', 'APPROVED',
      'Bertanggung jawab atas inventarisasi tegakan, pengelolaan PSP, dan keandalan model Growth & Yield.',
      'Mengesahkan kurva MAI/TRV standar perencanaan.',
      'S1/S2 Silvikultur / Biometrika; min. 7 tahun pengalaman.',
      ['Biometrics', 'Forest Inventory', 'Statistical Modeling'],
      ['Pembaruan PSP >= 95%', 'MAPE proyeksi volume <= 8%'],
      ['Internal: R&D, Strategic Planning, Field Inventory']
    )
    add_acc.call(rc_fr, 'POS-FR-H', a_div_fr, 'FR-A1', 'Growth & Yield Modeling', 'Memperbarui tabel hasil, kurva MAI, dan proyeksi volume tegakan.', 'Model G&Y tervalidasi per spesies/site', 100, 1)

    rc_plm = add_rc.call(
      'POS-PLM-H', 'APPROVED',
      'Memastikan penerapan praktik terbaik pengelolaan lahan gambut, hidrologi, dan kepatuhan regulasi.',
      'Menyetujui SOP pemantauan TMA dan rekomendasi tata air gambut.',
      'S1/S2 Ilmu Tanah / Hidrologi; min. 7 tahun pengalaman.',
      ['Peat Hydrology', 'Environmental Compliance', 'SOP Development'],
      ['Kepatuhan titik TMA 100%', 'Zero sanksi lingkungan terkait gambut'],
      ['Internal: Sustainability, Operations', 'External: KLHK, BRGM']
    )
    add_acc.call(rc_plm, 'POS-PLM-H', a_div_plm, 'PLM-A1', 'Hidrologi & Kepatuhan Gambut', 'Memantau kepatuhan TMA dan merumuskan best practices tata air.', 'Laporan kepatuhan TMA bulanan 100%', 100, 1)

    # 3. Cascading below OP Head -> Sub Dept OP Region Palembang -> Section BMH -> Officer BMH
    rc_op_plg = add_rc.call(
      'POS-OP-PLG-H', 'APPROVED',
      'Mengawal perencanaan operasional Region Palembang dan memastikan konsolidasi BPC/RO semua company & distrik Palembang.',
      'Mereview BPC/RO distrik Region Palembang sebelum naik ke Dept Head OP.',
      'S1 Kehutanan; min. 6 tahun pengalaman.',
      ['Regional Planning', 'Team Coaching', 'Data Accuracy'],
      ['Seluruh distrik Region Palembang submit tepat waktu'],
      ['Internal: District Planners Palembang, Dept Head OP']
    )
    a_op_sum_1 = add_acc.call(rc_op_plg, 'POS-OP-PLG-H', a_op_1, 'OPPLG-A1', 'Konsolidasi BPC/RO Palembang', 'Mengkonsolidasi dan mengevaluasi rencana tanam/panen seluruh distrik di Region Palembang.', 'Rekap BPC/RO Palembang tervalidasi', 100, 1)

    rc_op_bmh = add_rc.call(
      'POS-DP-PLG-SIMPANG_TIGA-H', 'DRAFT',
      'Memimpin penyusunan rencana operasional detail petak (planting, maintenance, harvesting) di Distrik D.SIMPANG_TIGA (PT. Bumi Mekar Hijau).',
      'Menyetujui PR rutin <= Rp 50 jt dan jadwal kerja tim planning distrik.',
      'S1 Kehutanan; min. 4 tahun pengalaman.',
      ['Petak Planning', 'GIS Dasar', 'Leadership'],
      ['Akurasi rencana petak BMH >= 95%', 'Closing bulanan <= H+3'],
      ['Internal: District Manager BMH, Sub Dept OP Region Palembang']
    )
    a_bmh_1 = add_acc.call(rc_op_bmh, 'POS-DP-PLG-SIMPANG_TIGA-H', a_op_sum_1, 'BMH-A1', 'Rencana Petak BMH', 'Menyusun peta & jadwal operasional tahunan/bulanan seluruh kompartemen BMH.', 'Rencana petak BMH terverifikasi', 100, 1)

    rc_bmh_o = add_rc.call(
      'POS-DP-PLG-SIMPANG_TIGA-OP', 'DRAFT',
      'Membantu pengumpulan data lapangan, verifikasi peta petak, dan penyusunan laporan progres mingguan Distrik D.SIMPANG_TIGA.',
      'Tidak memiliki otoritas approval finansial.',
      'D3/S1 Kehutanan / Geografi.',
      ['Data Entry', 'GPS & Mapping', 'Reporting'],
      ['Ketepatan input data mingguan 100%'],
      ['Internal: Planning Distrik Head D.SIMPANG_TIGA, Mandor Lapangan']
    )
    add_acc.call(rc_bmh_o, 'POS-DP-PLG-SIMPANG_TIGA-OP', a_bmh_1, 'BMHO-A1', 'Input & Verifikasi Data Petak', 'Melakukan pengecekan lapangan dan pembaruan data petak pada sistem.', 'Laporan progres mingguan tepat waktu', 100, 1)

    # Submit BMH Section Head's Role Charter so the Approval Inbox has a live example immediately
    bmh_user = db.query_one("SELECT id, full_name, username, role, position_id FROM users WHERE username = 'bmhsec'")
    if bmh_user && rc_op_bmh
      RoleCharter.submit_for_approval(db, rc_op_bmh, actor: bmh_user, comment: 'Mohon review & persetujuan Role Charter Section Head Planning BMH FY 2026.')
    end
  end

  def self.seed_kpis(db)
    return if db.query_one('SELECT COUNT(*) AS c FROM kpi_targets')['c'].to_i > 0

    pos_map = db.query('SELECT id, code, org_unit_id, location_id FROM positions WHERE is_active = 1').each_with_object({}) { |p, h| h[p['code']] = p }
    add_kpi = lambda do |code, name, pos_code, parent_id, persp, unit, pol, freq, agg, weight, target, status|
      p = pos_map[pos_code]
      return nil unless p
      db.insert('kpi_targets', {
        fiscal_year: 2026,
        code: code, name: name, position_id: p['id'], org_unit_id: p['org_unit_id'],
        location_id: p['location_id'], parent_kpi_id: parent_id,
        perspective: persp, unit: unit, polarity: pol, frequency: freq, aggregation: agg,
        weight_pct: weight, target_annual: target,
        score_cap: Kpi::DEFAULT_CAP, threshold_green: Kpi::DEFAULT_GREEN, threshold_yellow: Kpi::DEFAULT_YELLOW,
        status: status, updated_by: 'system',
        approved_by: status == 'APPROVED' ? 'system' : nil,
        approved_at: status == 'APPROVED' ? Time.now.utc.strftime('%Y-%m-%d %H:%M:%S') : nil
      })
    end

    add_act = lambda do |kpi_id, period_key, target_val, actual_val, status, notes|
      return unless kpi_id
      kpi = db.query_one('SELECT * FROM kpi_targets WHERE id = ?', [kpi_id])
      return unless kpi
      sc = Kpi.compute_score(target_val, actual_val, polarity: kpi['polarity'], weight_pct: kpi['weight_pct'],
                             score_cap: kpi['score_cap'], threshold_green: kpi['threshold_green'], threshold_yellow: kpi['threshold_yellow'])
      db.insert('kpi_actuals', {
        kpi_target_id: kpi_id, fiscal_year: 2026, period_key: period_key,
        period_no: Kpi.period_no_for(period_key), target_value: target_val, actual_value: actual_val,
        achievement_pct: sc['achievement_pct'], weighted_score: sc['weighted_score'], rag_status: sc['rag_status'],
        notes: notes, status: status, submitted_by: 'system',
        approved_by: status == 'APPROVED' ? 'system' : nil,
        approved_at: status == 'APPROVED' ? Time.now.utc.strftime('%Y-%m-%d %H:%M:%S') : nil
      })
    end

    # Division Head KPIs (Total Weight = 100%)
    k_div_ws  = add_kpi.call('KPI-DIV-01', 'Akurasi Wood Supply 10Y vs Mill Demand', 'POS-DIV-01', nil, 'WOOD_SUPPLY', '%', 'HIGHER_BETTER', 'QUARTERLY', 'AVG', 30, 95.0, 'APPROVED')
    k_div_op  = add_kpi.call('KPI-DIV-02', 'Realisasi BPC/RO Tanam & Panen Divisi', 'POS-DIV-01', nil, 'PLANNING_OPS', '%', 'HIGHER_BETTER', 'MONTHLY', 'AVG', 25, 95.0, 'APPROVED')
    k_div_fms = add_kpi.call('KPI-DIV-03', 'Uptime & Adopsi FMIS / WebGIS', 'POS-DIV-01', nil, 'FMIS_GIS', '%', 'HIGHER_BETTER', 'MONTHLY', 'AVG', 15, 99.0, 'APPROVED')
    k_div_fr  = add_kpi.call('KPI-DIV-04', 'Akurasi Proyeksi Growth & Yield (MAPE)', 'POS-DIV-01', nil, 'FOREST_RESOURCES', '%', 'LOWER_BETTER', 'QUARTERLY', 'AVG', 15, 8.0, 'APPROVED')
    k_div_plm = add_kpi.call('KPI-DIV-05', 'Kepatuhan Tinggi Muka Air (TMA) Gambut', 'POS-DIV-01', nil, 'PEAT_COMPLIANCE', '%', 'HIGHER_BETTER', 'MONTHLY', 'AVG', 15, 100.0, 'APPROVED')

    add_act.call(k_div_ws, 'Q1', 95.0, 96.2, 'APPROVED', 'Skenario SwS Q1 selaras dengan mill demand.')
    add_act.call(k_div_op, 'M01', 95.0, 95.5, 'APPROVED', 'Closing Jan on-track.')
    add_act.call(k_div_op, 'M02', 95.0, 91.2, 'APPROVED', 'Curah hujan tinggi di Sumatra.')
    add_act.call(k_div_op, 'M03', 95.0, 94.8, 'APPROVED', 'Recovery tanam di Maret.')
    add_act.call(k_div_fms, 'M01', 99.0, 99.6, 'APPROVED', 'Uptime stabil.')
    add_act.call(k_div_fms, 'M02', 99.0, 99.4, 'APPROVED', 'Release update layer RKU.')
    add_act.call(k_div_fr, 'Q1', 8.0, 7.2, 'APPROVED', 'Error proyeksi lebih rendah dari batas 8%.')
    add_act.call(k_div_plm, 'M01', 100.0, 100.0, 'APPROVED', 'Seluruh titik TMA patuh.')
    add_act.call(k_div_plm, 'M02', 100.0, 98.5, 'APPROVED', '2 blok memerlukan perbaikan sekat kanal.')

    # 5 Department Head KPIs (cascaded from Division Head)
    k_op_1 = add_kpi.call('KPI-OP-01', 'Ketepatan Waktu Submit BPC/RO Regional', 'POS-OP-H', k_div_op, 'PLANNING_OPS', '%', 'HIGHER_BETTER', 'MONTHLY', 'AVG', 50, 100.0, 'APPROVED')
    k_op_2 = add_kpi.call('KPI-OP-02', 'Deviasi Rencana vs Aktual Tanam/Panen', 'POS-OP-H', k_div_op, 'PLANNING_OPS', '%', 'LOWER_BETTER', 'MONTHLY', 'AVG', 50, 5.0, 'APPROVED')
    add_act.call(k_op_1, 'M01', 100.0, 100.0, 'APPROVED', 'Semua 8 region tepat waktu.')
    add_act.call(k_op_1, 'M02', 100.0, 92.0, 'APPROVED', 'Keterlambatan di 1 region.')
    add_act.call(k_op_2, 'M01', 5.0, 4.4, 'APPROVED', 'Deviasi terkendali.')
    add_act.call(k_op_2, 'M02', 5.0, 6.8, 'APPROVED', 'Perlu evaluasi kontraktor panen.')

    k_fmis_1 = add_kpi.call('KPI-FMIS-01', 'Uptime Server & WebGIS FMIS', 'POS-FMIS-H', k_div_fms, 'FMIS_GIS', '%', 'HIGHER_BETTER', 'MONTHLY', 'AVG', 60, 99.5, 'APPROVED')
    k_fmis_2 = add_kpi.call('KPI-FMIS-02', 'Error Topologi Peta Petak', 'POS-FMIS-H', k_div_fms, 'FMIS_GIS', '%', 'LOWER_BETTER', 'MONTHLY', 'AVG', 40, 1.0, 'APPROVED')
    add_act.call(k_fmis_1, 'M01', 99.5, 99.8, 'APPROVED', 'Zero unplanned downtime.')
    add_act.call(k_fmis_2, 'M01', 1.0, 0.85, 'APPROVED', 'Audit QA peta selesai.')

    k_str_1 = add_kpi.call('KPI-STR-01', 'Penyelesaian Skenario SwS 10Y & RKU', 'POS-STR-H', k_div_ws, 'WOOD_SUPPLY', '%', 'HIGHER_BETTER', 'QUARTERLY', 'AVG', 60, 100.0, 'APPROVED')
    k_str_2 = add_kpi.call('KPI-STR-02', 'Varians Realisasi Budget Divisi', 'POS-STR-H', k_div_ws, 'FINANCIAL', '%', 'LOWER_BETTER', 'QUARTERLY', 'AVG', 40, 5.0, 'APPROVED')
    add_act.call(k_str_1, 'Q1', 100.0, 100.0, 'APPROVED', 'Skenario baseline & 2 alternatif selesai.')
    add_act.call(k_str_2, 'Q1', 5.0, 4.1, 'APPROVED', 'Realisasi sesuai pagu.')

    k_fr_1 = add_kpi.call('KPI-FR-01', 'Pembaruan Pengukuran PSP Tahunan', 'POS-FR-H', k_div_fr, 'FOREST_RESOURCES', '%', 'HIGHER_BETTER', 'QUARTERLY', 'AVG', 100, 95.0, 'APPROVED')
    add_act.call(k_fr_1, 'Q1', 95.0, 96.0, 'APPROVED', 'Plot sampling Q1 selesai diukur.')

    k_plm_1 = add_kpi.call('KPI-PLM-01', 'Kepatuhan Monitoring Titik TMA Gambut', 'POS-PLM-H', k_div_plm, 'PEAT_COMPLIANCE', '%', 'HIGHER_BETTER', 'MONTHLY', 'AVG', 100, 100.0, 'APPROVED')
    add_act.call(k_plm_1, 'M01', 100.0, 100.0, 'APPROVED', 'Data sensor & manual lengkap.')
    add_act.call(k_plm_1, 'M02', 100.0, 98.5, 'APPROVED', 'Tindak lanjut blok rawan kering.')

    # Cascading down to OP Region Palembang -> District D.SIMPANG_TIGA (PT BMH)
    k_plg = add_kpi.call('KPI-PLG-01', 'Ketepatan Closing Bulanan Distrik Region Palembang', 'POS-OP-PLG-H', k_op_1, 'PLANNING_OPS', '%', 'HIGHER_BETTER', 'MONTHLY', 'AVG', 100, 100.0, 'APPROVED')
    add_act.call(k_plg, 'M01', 100.0, 100.0, 'APPROVED', 'Semua distrik Palembang on-time.')
    add_act.call(k_plg, 'M02', 100.0, 95.0, 'APPROVED', '1 distrik terlambat H+4.')

    k_bmh = add_kpi.call('KPI-BMH-01', 'Akurasi Rencana Petak D.SIMPANG_TIGA', 'POS-DP-PLG-SIMPANG_TIGA-H', k_plg, 'PLANNING_OPS', '%', 'HIGHER_BETTER', 'MONTHLY', 'AVG', 60, 95.0, 'APPROVED')
    k_bmh_2 = add_kpi.call('KPI-BMH-02', 'Waktu Penyelesaian Closing Bulanan (Hari)', 'POS-DP-PLG-SIMPANG_TIGA-H', k_plg, 'PLANNING_OPS', 'Hari', 'LOWER_BETTER', 'MONTHLY', 'AVG', 40, 3.0, 'DRAFT')
    add_act.call(k_bmh, 'M01', 95.0, 96.0, 'APPROVED', 'Verifikasi petak selesai.')
    add_act.call(k_bmh, 'M02', 95.0, 74.0, 'DRAFT', 'Kendala akses lapangan saat hujan deras.')
  end

  def self.seed_manning_calculator(db)
    # 1. Seed Location Drivers for all active district locations (deterministic sample values)
    if db.query_one('SELECT COUNT(*) AS c FROM location_drivers')['c'].to_i == 0
      locs = db.query("SELECT id, code, region, district, is_hq, mitra FROM locations WHERE is_active = 1 AND is_hq = 0 AND mitra != 'Regional Office' AND district != '-' ORDER BY id")
      rosters = %w[22-8 11-4 5-2]
      stmts = ['BEGIN TRANSACTION;']
      locs.each_with_index do |l, idx|
        h = l['code'].bytes.sum + idx * 17
        eff_ha = case l['code']
                 when 'PLG-SIMPANG_TIGA' then 24_500.0
                 when 'RIAU-DURI_II'     then 18_200.0
                 when 'KLT-SEBULU'       then 12_800.0
                 else (6_000 + (h % 21) * 1_100).to_f
                 end
        gross_ha = (eff_ha * 1.28).round(0)
        comp = (eff_ha / 38.0).round
        plant_ha = (eff_ha * 0.19).round(0)
        harv_ha = (eff_ha * 0.17).round(0)
        is_peat = %w[Palembang Riau Jambi Muba Kalteng].include?(l['region'])
        peat_ha = is_peat ? (eff_ha * 0.55).round(0) : (eff_ha * 0.10).round(0)
        tma = is_peat ? [(peat_ha / 320.0).round, 8].max : 4
        psp = [(eff_ha / 450.0).round, 10].max
        dclass = eff_ha > 20_000 ? 'A' : (eff_ha >= 10_000 ? 'B' : 'C')
        roster = l['code'] == 'PLG-SIMPANG_TIGA' ? '22-8' : rosters[h % 3]
        micro = (h % 3 == 0) ? 'GUIDE_PANCANG' : 'FULL'
        micro = 'FULL' if l['code'] == 'PLG-SIMPANG_TIGA'
        mandah_camps = l['code'] == 'PLG-SIMPANG_TIGA' ? 2 : (eff_ha > 18_000 ? 2 : (eff_ha > 12_000 ? 1 : 0))
        mandah_km = mandah_camps > 0 ? (25 + (h % 40)).to_f : 0.0
        stmts << "INSERT INTO location_drivers (location_id, fiscal_year, gross_ha, effective_ha, compartment_count, annual_planting_ha, annual_harvest_ha, peat_ha, tma_points, psp_plots, district_class, roster_system, microplanning_mode, mandah_camp_count, mandah_distance_km, mandah_surveyor_per_camp, updated_by) VALUES (" \
                 "#{l['id'].to_i}, 2026, #{gross_ha}, #{eff_ha}, #{comp}, #{plant_ha}, #{harv_ha}, #{peat_ha}, #{tma}, #{psp}, " \
                 "#{db.sql_val(dclass)}, #{db.sql_val(roster)}, #{db.sql_val(micro)}, #{mandah_camps}, #{mandah_km}, 1.0, 'system');"
      end
      stmts << 'COMMIT;'
      db.exec_script(stmts.join("\n"))

      # Seed named mandah sites for PLG-SIMPANG_TIGA as example
      bmh = db.query_one("SELECT id FROM locations WHERE code = 'PLG-SIMPANG_TIGA'")
      if bmh
        db.insert('location_mandah_sites', {
          location_id: bmh['id'], fiscal_year: 2026, site_name: 'Camp Mandah Sektor Utara (Air Sugihan)',
          distance_km: 38, surveyor_hc: 1.0, notes: 'Akses kanal/speed boat terpisah dari kantor distrik'
        })
        db.insert('location_mandah_sites', {
          location_id: bmh['id'], fiscal_year: 2026, site_name: 'Camp Mandah Sektor Timur (Sungai Lumpur)',
          distance_km: 45, surveyor_hc: 1.0, notes: 'Tim surveyor menetap di camp lapangan'
        })
      end
    end

    # 2. Seed Default Manning Norms & WLA Tasks
    if db.query_one('SELECT COUNT(*) AS c FROM manning_norms')['c'].to_i == 0
      norms = [
        {
          code: 'NORM-DP-HEAD', name: 'Planning Distrik Head (Fixed 1/Distrik)',
          match_type: 'CODE_GLOB', match_value: 'POS-DP-*-H', priority: 10,
          method: 'FIXED', fixed_hc: 1, driver_key: nil, norm_value: 1,
          apply_roster: 0, apply_mandah: 0, apply_microplanning: 0,
          round_rule: 'THRESHOLD', round_threshold: 0.3, min_hc: 1, max_hc: 1,
          notes: 'Setiap distrik dipimpin 1 orang Planning Distrik Head.'
        },
        {
          code: 'NORM-DP-OP', name: 'Operational Planning Distrik (Rasio Luas Efektif)',
          match_type: 'CODE_GLOB', match_value: 'POS-DP-*-OP', priority: 15,
          method: 'RATIO', fixed_hc: 1, driver_key: 'effective_ha', norm_value: 12_000,
          apply_roster: 1, apply_mandah: 0, apply_microplanning: 1,
          micro_full_factor: 1.0, micro_guide_factor: 0.65,
          round_rule: 'THRESHOLD', round_threshold: 0.3, min_hc: 1, max_hc: 6,
          notes: '1 FTE Operational Planning per 12.000 Ha efektif, disesuaikan sistem mikroplanning & roster.'
        },
        {
          code: 'NORM-DP-GIS', name: 'GIS Technician Distrik (Workload Analysis / WLA)',
          match_type: 'CODE_GLOB', match_value: 'POS-DP-*-GIS', priority: 16,
          method: 'WLA', fixed_hc: 1, driver_key: 'compartment_count', norm_value: 1,
          effective_hours_yr: 1680, allowance_pct: 10,
          apply_roster: 0, apply_mandah: 0, apply_microplanning: 1,
          micro_full_factor: 1.0, micro_guide_factor: 1.0,
          round_rule: 'THRESHOLD', round_threshold: 0.3, min_hc: 1, max_hc: 5,
          notes: 'Berbasis jam kerja efektif 1.680 jam/tahun + 10% allowance; task FULL_ONLY tidak dihitung pada mode Guide Pancang.'
        },
        {
          code: 'NORM-DP-FS', name: 'Forest Surveyor Distrik (Rasio Ha Tanam+Panen + Mandah + Roster)',
          match_type: 'CODE_GLOB', match_value: 'POS-DP-*-FS', priority: 17,
          method: 'RATIO', fixed_hc: 1, driver_key: 'annual_ops_ha', norm_value: 3_000,
          apply_roster: 1, apply_mandah: 1, mandah_travel_allowance_pct: 10,
          apply_microplanning: 1, micro_full_factor: 1.0, micro_guide_factor: 0.5,
          round_rule: 'THRESHOLD', round_threshold: 0.3, min_hc: 1, max_hc: 15,
          notes: '1 FTE Forest Surveyor per 3.000 Ha (tanam+panen)/tahun, dikali faktor mikroplanning & roster, ditambah tim mandah terpisah.'
        },
        {
          code: 'NORM-REG-TAC-O', name: 'Tactical Planning Officer Region (Rasio Jumlah Distrik)',
          match_type: 'CODE_GLOB', match_value: 'POS-OP-*-TAC-O', priority: 20,
          method: 'RATIO', fixed_hc: 1, driver_key: 'district_count', norm_value: 6,
          apply_roster: 0, apply_mandah: 0, apply_microplanning: 0,
          round_rule: 'THRESHOLD', round_threshold: 0.3, min_hc: 1, max_hc: 6,
          notes: '1 Tactical Planning Officer melayani 6 distrik dalam region.'
        },
        {
          code: 'NORM-REG-LIC-O', name: 'License Officer Region (Rasio Jumlah Distrik)',
          match_type: 'CODE_GLOB', match_value: 'POS-OP-*-LIC-O', priority: 21,
          method: 'RATIO', fixed_hc: 1, driver_key: 'district_count', norm_value: 8,
          apply_roster: 0, apply_mandah: 0, apply_microplanning: 0,
          round_rule: 'THRESHOLD', round_threshold: 0.3, min_hc: 1, max_hc: 4,
          notes: '1 License Officer melayani 8 distrik dalam region.'
        },
        {
          code: 'NORM-PLM-O', name: 'Peat Compliance Officer (Rasio Titik TMA Gambut)',
          match_type: 'CODE_GLOB', match_value: 'POS-PLM-O', priority: 25,
          method: 'RATIO', fixed_hc: 1, driver_key: 'tma_points', norm_value: 35,
          apply_roster: 1, apply_mandah: 0, apply_microplanning: 0,
          round_rule: 'THRESHOLD', round_threshold: 0.3, min_hc: 1, max_hc: 6,
          notes: '1 Peat Compliance Officer per 35 titik TMA gambut.'
        },
        {
          code: 'NORM-HEAD-FIXED', name: 'Default Pimpinan (Div/Dept/SubDept/Section Head = Fixed 1)',
          match_type: 'LEVEL', match_value: 'DIVISION_HEAD,DEPT_HEAD,SUB_DEPT_HEAD,SECTION_HEAD', priority: 90,
          method: 'FIXED', fixed_hc: 1, driver_key: nil, norm_value: 1,
          apply_roster: 0, apply_mandah: 0, apply_microplanning: 0,
          round_rule: 'THRESHOLD', round_threshold: 0.3, min_hc: 1, max_hc: 1,
          notes: 'Fallback default untuk seluruh posisi pimpinan.'
        },
        {
          code: 'NORM-SPEC-FIXED', name: 'Default Specialist & Officer HQ (Fixed 2)',
          match_type: 'LEVEL', match_value: 'SPECIALIST,OFFICER', priority: 95,
          method: 'FIXED', fixed_hc: 2, driver_key: nil, norm_value: 1,
          apply_roster: 0, apply_mandah: 0, apply_microplanning: 0,
          round_rule: 'THRESHOLD', round_threshold: 0.3, min_hc: 1, max_hc: 10,
          notes: 'Fallback default untuk posisi Specialist/Officer HQ.'
        }
      ]

      norm_ids = {}
      norms.each do |n|
        norm_ids[n[:code]] = db.insert('manning_norms', n.merge(updated_by: 'system', is_active: 1))
      end

      # Seed WLA Tasks for GIS Technician
      gis_id = norm_ids['NORM-DP-GIS']
      if gis_id
        tasks = [
          ['Update & QA Peta Petak (Compartment)', 'PER_DRIVER', 'compartment_count', 1.0, 1.5, 'ALL', 1, '1.5 jam/petak/tahun'],
          ['Pemetaan & Layout Mikroplanning Full', 'PER_DRIVER', 'compartment_count', 0.35, 3.0, 'FULL_ONLY', 2, 'Hanya berlaku bila distrik memakai Mikroplanning Full'],
          ['Pembuatan Peta Guide Pancang', 'PER_DRIVER', 'compartment_count', 0.35, 1.0, 'GUIDE_ONLY', 3, 'Berlaku bila distrik memakai Guide Pancang saja'],
          ['Digitasi Realisasi Tanam & Panen (BPC/RO)', 'MONTHLY', nil, 12, 24.0, 'ALL', 4, '24 jam/bulan closing peta'],
          ['Sinkronisasi WebGIS & Audit Topologi', 'QUARTERLY', nil, 4, 20.0, 'ALL', 5, '20 jam/kuartal']
        ]
        tasks.each do |tname, freq, dkey, vol, hrs, scope, ord, notes|
          db.insert('manning_wla_tasks', {
            norm_id: gis_id, task_name: tname, frequency: freq, driver_key: dkey,
            volume: vol, hours_per_unit: hrs, microplanning_scope: scope, sort_order: ord, notes: notes
          })
        end
      end
    end
  end

  def self.seed_budget_and_procurement(db)
    return if db.query_one('SELECT COUNT(*) AS c FROM budget_lines')['c'].to_i > 0

    ou_map = db.query('SELECT id, code FROM org_units').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }
    loc_map = db.query('SELECT id, code FROM locations').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }
    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')

    lines = [
      ['BDG-2026-OP-001', 'OPEX', 'DEPT-OP', 'PLG-SIMPANG_TIGA', '5101-SURV', 'Survei & Pemetaan', 'Operasional Survei & Mandah Distrik D.SIMPANG_TIGA', 480_000_000, 'APPROVED'],
      ['BDG-2026-OP-002', 'CAPEX', 'DEPT-OP', 'PLG-SIMPANG_TIGA', '1502-GPS', 'Hardware GIS/GPS/Drone', 'Pengadaan GPS Geodetik RTK & Drone Pemetaan BMH', 360_000_000, 'APPROVED'],
      ['BDG-2026-OP-003', 'OPEX', 'SUB-OP-RIAU', 'RIAU-DURI_II', '5101-SURV', 'Survei & Pemetaan', 'Operasional Mikroplanning & Guide Pancang Riau', 420_000_000, 'APPROVED'],
      ['BDG-2026-FMIS-001', 'OPEX', 'DEPT-FMIS', 'HQ-JKT', '5201-LIC', 'Lisensi FMIS/Software', 'Langganan Lisensi GIS Enterprise, Cloud Server & Citra Satelit', 850_000_000, 'APPROVED'],
      ['BDG-2026-FMIS-002', 'CAPEX', 'DEPT-FMIS', 'HQ-JKT', '1503-SRV', 'Hardware GIS/GPS/Drone', 'Upgrade Workstation GIS & Server Spasial HQ', 520_000_000, 'APPROVED'],
      ['BDG-2026-STR-001', 'OPEX', 'DEPT-STR', 'HQ-JKT', '5301-MOD', 'Konsultansi & Modeling', 'Pembaruan Software Optimasi Wood Supply 10Y & Audit RKU', 300_000_000, 'APPROVED'],
      ['BDG-2026-FR-001', 'OPEX', 'DEPT-FR', 'HQ-JKT', '5401-PSP', 'Inventarisasi & PSP', 'Pengukuran Plot Sampling Permanen (PSP) & Biometrika', 390_000_000, 'APPROVED'],
      ['BDG-2026-PLM-001', 'CAPEX', 'DEPT-PLM', 'PLG-SIMPANG_TIGA', '1504-TMA', 'Monitoring TMA Gambut', 'Pengadaan Sensor Logger TMA Otomatis & Papan Skala', 280_000_000, 'APPROVED'],
      ['BDG-2026-PLM-002', 'OPEX', 'DEPT-PLM', 'PLG-SIMPANG_TIGA', '5501-PEAT', 'Monitoring TMA Gambut', 'Biaya Kalibrasi & Pemeliharaan Titik TMA Gambut', 180_000_000, 'DRAFT']
    ]

    bdg_ids = {}
    lines.each do |code, btype, ouc, locc, coa, cat, title, amt, st|
      ou_id = ou_map[ouc] || ou_map['DIV-PLN']
      loc_id = loc_map[locc] || loc_map['HQ-JKT']
      bid = db.insert('budget_lines', {
        code: code, fiscal_year: 2026, budget_type: btype, org_unit_id: ou_id, location_id: loc_id,
        coa_code: coa, category: cat, title: title, annual_budget: amt, status: st,
        created_by: 'system', updated_by: 'system',
        approved_by: st == 'APPROVED' ? 'Hendra Wijaya' : nil,
        approved_at: st == 'APPROVED' ? now_s : nil
      })
      bdg_ids[code] = bid
      # Distribute evenly across 12 months
      per_mo = (amt / 12.0).round(0)
      (1..12).each do |m|
        val = m == 12 ? (amt - per_mo * 11) : per_mo
        db.insert('budget_monthly', { budget_line_id: bid, month_no: m, plan_amount: val, actual_direct: 0 })
      end
    end

    # Seed sample PRs & PO
    bmh_u = db.query_one("SELECT id, position_id FROM users WHERE username = 'bmhsec'")
    op_u  = db.query_one("SELECT id, position_id FROM users WHERE username = 'ophead'")

    # 1. Approved Budgeted PR + Received PO (shows Actual realization on BDG-2026-OP-002)
    pr1 = db.insert('purchase_requests', {
      pr_no: 'PR-2026-0001', fiscal_year: 2026, pr_type: 'PR_BUDGETED',
      budget_line_id: bdg_ids['BDG-2026-OP-002'], org_unit_id: ou_map['DEPT-OP'] || ou_map['DIV-PLN'],
      location_id: loc_map['PLG-SIMPANG_TIGA'], requester_user_id: bmh_u&.dig('id'), requester_position_id: bmh_u&.dig('position_id'),
      title: 'Pembelian 2 Unit GPS Geodetik RTK untuk Tim Surveyor BMH',
      description: 'Penggantian GPS lama untuk akurasi mikroplanning & batas petak.',
      needed_date: '2026-02-15', total_amount: 145_000_000, budget_available_at_submit: 360_000_000,
      over_budget_amount: 0, status: 'PO_CREATED', created_by: 'bmhsec',
      approved_by: 'Ratna Dewi (Finance)', approved_at: now_s
    })
    db.insert('pr_items', { pr_id: pr1, line_no: 1, item_name: 'GPS Geodetik RTK Dual Frequency + Pole', specification: 'Akurasi RTK < 2cm, IP67', qty: 2, unit: 'Unit', unit_price: 72_500_000, subtotal: 145_000_000, is_capex: 1 })
    db.insert('purchase_orders', {
      po_no: 'PO-2026-0001', pr_id: pr1, budget_line_id: bdg_ids['BDG-2026-OP-002'],
      vendor_name: 'PT. Geomatika Nusantara', vendor_contact: 'sales@geomatika.id',
      po_date: '2026-02-01', expected_delivery_date: '2026-02-14', received_date: '2026-02-12',
      po_amount: 145_000_000, received_amount: 145_000_000, status: 'RECEIVED',
      gr_notes: '2 unit diterima lengkap & sudah kalibrasi di Distrik D.SIMPANG_TIGA.',
      created_by: 'proc', updated_by: 'proc'
    })

    # 2. Approved Budgeted PR (Committed, ready to issue PO)
    pr2 = db.insert('purchase_requests', {
      pr_no: 'PR-2026-0002', fiscal_year: 2026, pr_type: 'PR_BUDGETED',
      budget_line_id: bdg_ids['BDG-2026-OP-001'], org_unit_id: ou_map['DEPT-OP'] || ou_map['DIV-PLN'],
      location_id: loc_map['PLG-SIMPANG_TIGA'], requester_user_id: bmh_u&.dig('id'), requester_position_id: bmh_u&.dig('position_id'),
      title: 'Sewa Speedboat & Perlengkapan Camp Mandah Q1',
      description: 'Dukungan logistik 2 camp mandah surveyor Air Sugihan & Sungai Lumpur.',
      needed_date: '2026-03-01', total_amount: 42_000_000, budget_available_at_submit: 480_000_000,
      over_budget_amount: 0, status: 'APPROVED', created_by: 'bmhsec',
      approved_by: 'Hadi Santoso (Procurement)', approved_at: now_s
    })
    db.insert('pr_items', { pr_id: pr2, line_no: 1, item_name: 'Sewa Speedboat Operasional Mandah', specification: '40 PK + BBM 3 bulan', qty: 3, unit: 'Bulan', unit_price: 11_000_000, subtotal: 33_000_000, is_capex: 0 })
    db.insert('pr_items', { pr_id: pr2, line_no: 2, item_name: 'Tenda & Perlengkapan Lapangan Surveyor', specification: 'Tahan hujan kelas HTI', qty: 2, unit: 'Set', unit_price: 4_500_000, subtotal: 9_000_000, is_capex: 0 })

    # 3. Pengajuan Khusus (Non-Budget) in DRAFT ready for demo/submission
    pr3 = db.insert('purchase_requests', {
      pr_no: 'PR-2026-0003', fiscal_year: 2026, pr_type: 'PR_SPECIAL',
      budget_line_id: nil, org_unit_id: ou_map['DEPT-OP'] || ou_map['DIV-PLN'],
      location_id: loc_map['PLG-SIMPANG_TIGA'], requester_user_id: op_u&.dig('id'), requester_position_id: op_u&.dig('position_id'),
      title: 'Pengadaan Darurat Drone LiDAR Pemetaan Ulang Area Terdampak Banjir',
      description: 'Diperlukan pemetaan cepat 3.500 Ha terdampak genangan untuk revisi RO Q2.',
      needed_date: '2026-03-20', total_amount: 165_000_000, budget_available_at_submit: 0,
      over_budget_amount: 165_000_000,
      special_justification: 'Kejadian luar biasa banjir musiman mengubah akses jalan sarad; tidak tercantum di RKA awal 2026 dan mendesak untuk menjaga pasokan kayu Q2.',
      status: 'DRAFT', created_by: 'ophead'
    })
    db.insert('pr_items', { pr_id: pr3, line_no: 1, item_name: 'Jasa / Unit Drone Pemetaan RGB + LiDAR Ringan', specification: 'Coverage 3.500 Ha + orthomosaic', qty: 1, unit: 'Paket', unit_price: 165_000_000, subtotal: 165_000_000, is_capex: 1 })
  end

  def self.seed_assets(db)
    # 1. Seed Master Asset Categories (editable in Master Data, zero hardcoding)
    if db.query_one('SELECT COUNT(*) AS c FROM asset_categories')['c'].to_i == 0
      cats = [
        ['GPS_RTK',          'GPS Geodetik / RTK & Handheld',    'GPS', 5, 1, 12, 10, 'Perangkat navigasi & pemetaan presisi untuk surveyor'],
        ['DRONE_UAV',        'Drone Pemetaan / UAV & LiDAR',     'DRN', 4, 1, 6,  20, 'Drone pemetaan ortofoto, LiDAR, dan pemantauan petak'],
        ['TMA_LOGGER',       'Sensor Logger TMA & Hidrologi',    'TMA', 5, 1, 6,  30, 'Logger otomatis tinggi muka air gambut & alat hidrologi'],
        ['GIS_WORKSTATION',  'Workstation GIS & Server Spasial', 'GIS', 4, 0, 12, 40, 'Laptop/PC spesifikasi tinggi untuk ArcGIS/QGIS & server FMIS'],
        ['SURVEY_GEAR',      'Alat Survei & Pengukuran PSP',     'SRV', 5, 1, 12, 50, 'Laser rangefinder, clinometer, kompas, pita ukur biometrika'],
        ['FIELD_VEHICLE',    'Kendaraan & Speedboat Mandah',     'VEH', 6, 0, 12, 60, 'Motor trail, kendaraan operasional, dan speedboat camp mandah'],
        ['SOFTWARE_LICENSE', 'Lisensi Software GIS / FMIS',      'LIC', 3, 0, 12, 70, 'Lisensi permanen/multi-tahun software pemetaan & optimasi']
      ]
      cats.each do |code, name, prefix, life, req_cal, cal_mo, ord, notes|
        db.insert('asset_categories', {
          code: code, name: name, code_prefix: prefix, default_useful_life_yr: life,
          requires_calibration: req_cal, default_calibration_months: cal_mo,
          sort_order: ord, is_active: 1, notes: notes, updated_by: 'system'
        })
      end
    end

    # 2. Seed sample assets
    return if db.query_one('SELECT COUNT(*) AS c FROM assets')['c'].to_i > 0

    cat_map = db.query('SELECT id, code FROM asset_categories').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }
    ou_map  = db.query('SELECT id, code FROM org_units').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }
    loc_map = db.query('SELECT id, code FROM locations').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }
    emp_map = db.query('SELECT id, emp_no FROM employees').each_with_object({}) { |r, h| h[r['emp_no']] = r['id'].to_i }
    po1 = db.query_one("SELECT id FROM purchase_orders WHERE po_no = 'PO-2026-0001'")

    samples = [
      ['AST-GPS-2026-0001', 'GPS Geodetik RTK Dual Freq #1', 'GPS_RTK', 'CHCNAV i83 RTK', 'SN-RTK-2601', '2026-02-12', 72_500_000, 5, 'DEPT-OP', 'PLG-SIMPANG_TIGA', 'PLN-0008', po1&.dig('id'), 'GOOD', 'ACTIVE', '2026-02-12', '2027-02-12', 'Unit 1 dari PO-2026-0001'],
      ['AST-GPS-2026-0002', 'GPS Geodetik RTK Dual Freq #2', 'GPS_RTK', 'CHCNAV i83 RTK', 'SN-RTK-2602', '2026-02-12', 72_500_000, 5, 'DEPT-OP', 'PLG-SIMPANG_TIGA', 'PLN-0009', po1&.dig('id'), 'GOOD', 'ACTIVE', '2026-02-12', '2027-02-12', 'Unit 2 dari PO-2026-0001 (Camp Mandah)'],
      ['AST-DRN-2025-0001', 'Drone Pemetaan RTK WingtraOne', 'DRONE_UAV', 'WingtraOne Gen II', 'SN-DRN-2509', '2025-05-10', 310_000_000, 4, 'DEPT-FMIS', 'HQ-JKT', 'PLN-0013', nil, 'GOOD', 'ACTIVE', '2026-06-15', '2026-12-15', 'Kalibrasi semesteran overdue — segera jadwalkan'],
      ['AST-TMA-2025-0001', 'Sensor Logger TMA Otomatis Blok Utara', 'TMA_LOGGER', 'Diver Mini-Diver', 'SN-TMA-8812', '2025-03-01', 28_000_000, 5, 'DEPT-PLM', 'PLG-SIMPANG_TIGA', 'PLN-0020', nil, 'GOOD', 'ACTIVE', '2026-07-10', '2027-01-10', 'Jatuh tempo kalibrasi < 30 hari'],
      ['AST-GIS-2025-0001', 'Workstation GIS Enterprise HQ #1', 'GIS_WORKSTATION', 'Dell Precision 7680', 'SN-DEL-9941', '2025-01-20', 58_000_000, 4, 'DEPT-FMIS', 'HQ-JKT', 'PLN-0012', nil, 'GOOD', 'ACTIVE', nil, nil, 'Untuk pemrosesan citra satelit & WebGIS'],
      ['AST-VEH-2024-0001', 'Speedboat Operasional Mandah 40 PK', 'FIELD_VEHICLE', 'Yamaha 40PK Fiber', 'SN-SB-4410', '2024-08-15', 95_000_000, 6, 'DEPT-OP', 'PLG-SIMPANG_TIGA', 'PLN-0008', nil, 'MINOR_DAMAGE', 'IN_MAINTENANCE', nil, nil, 'Servis berkala mesin tempel di camp Air Sugihan']
    ]

    samples.each do |code, name, cat_c, bm, sn, acq_d, cost, life, ouc, locc, emp_no, po_id, cond, st, last_c, next_c, notes|
      cid = cat_map[cat_c]
      next unless cid
      aid = db.insert('assets', {
        asset_code: code, name: name, category_id: cid, brand_model: bm, serial_no: sn,
        acquisition_date: acq_d, acquisition_cost: cost, useful_life_yr: life,
        org_unit_id: ou_map[ouc], location_id: loc_map[locc], pic_employee_id: emp_map[emp_no],
        po_id: po_id, condition: cond, status: st,
        last_calibration_date: last_c, next_calibration_date: next_c,
        notes: notes, created_by: 'system', updated_by: 'system'
      })
      if last_c
        db.insert('asset_logs', {
          asset_id: aid, log_type: 'CALIBRATION', log_date: last_c,
          vendor_or_pic: 'PT. Geomatika Nusantara', cost: 2_500_000,
          condition_after: cond, next_calibration_date: next_c,
          notes: 'Kalibrasi berkala & sertifikat akurasi terbit.', created_by: 'system'
        })
      end
    end
  end

  def self.seed_development(db)
    # 1. Master Competency Dictionary (Scale 1-5)
    if db.query_one('SELECT COUNT(*) AS c FROM competencies')['c'].to_i == 0
      comps = [
        ['COMP-GIS',  'GIS, WebGIS & Remote Sensing',         'TECHNICAL_PLANNING', 10, 'Pemetaan digital, analisis spasial, topologi petak, dan interpretasi citra'],
        ['COMP-MKP',  'Mikroplanning & BPC/RO Kehutanan',     'TECHNICAL_PLANNING', 20, 'Penyusunan rencana petak, blok tebangan/tanam, jalan sarad, dan BPC/RO'],
        ['COMP-SWS',  'Wood Supply 10Y & RKU Modeling',       'TECHNICAL_PLANNING', 30, 'Optimasi pasokan kayu jangka panjang, RKU/RKT, dan keseimbangan mill demand'],
        ['COMP-GY',   'Biometrika, PSP & Growth and Yield',   'TECHNICAL_PLANNING', 40, 'Pengukuran PSP, pemodelan MAI/TRV, dan inventarisasi tegakan'],
        ['COMP-PEAT', 'Peat Hydrology & TMA Compliance',      'TECHNICAL_PLANNING', 50, 'Tata kelola air lahan gambut, pemantauan TMA, dan kepatuhan regulasi KLHK/BRGM'],
        ['COMP-LDR',  'Strategic Leadership & Coaching',      'LEADERSHIP',         60, 'Memimpin tim lintas region/distrik, pengambilan keputusan, dan pembinaan bawahan'],
        ['COMP-DATA', 'Data Integrity & Analytical Thinking', 'CORE',               70, 'Akurasi data lapangan, analisis deviasi rencana vs aktual, dan problem solving']
      ]
      comps.each do |code, name, grp, ord, desc|
        db.insert('competencies', {
          code: code, name: name, comp_group: grp, sort_order: ord, description: desc,
          is_active: 1, updated_by: 'system'
        })
      end
    end

    # 2. Position Competency Standards
    if db.query_one('SELECT COUNT(*) AS c FROM position_competencies')['c'].to_i == 0
      comp_map = db.query('SELECT id, code FROM competencies').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }
      admin_actor = { 'username' => 'system' }
      bulk = [
        ['LEVEL', 'DIVISION_HEAD', 'COMP-LDR', 5], ['LEVEL', 'DIVISION_HEAD', 'COMP-SWS', 5], ['LEVEL', 'DIVISION_HEAD', 'COMP-DATA', 5],
        ['LEVEL', 'DEPT_HEAD',     'COMP-LDR', 4], ['LEVEL', 'DEPT_HEAD',     'COMP-DATA', 4],
        ['LEVEL', 'SUB_DEPT_HEAD', 'COMP-LDR', 4], ['LEVEL', 'SUB_DEPT_HEAD', 'COMP-MKP', 4],
        ['LEVEL', 'SECTION_HEAD',  'COMP-LDR', 3], ['LEVEL', 'SECTION_HEAD',  'COMP-DATA', 4],
        ['CODE_GLOB', 'POS-DP-*-H',   'COMP-MKP', 4], ['CODE_GLOB', 'POS-DP-*-H',   'COMP-GIS', 3],
        ['CODE_GLOB', 'POS-DP-*-OP',  'COMP-MKP', 3], ['CODE_GLOB', 'POS-DP-*-OP',  'COMP-DATA', 3],
        ['CODE_GLOB', 'POS-DP-*-GIS', 'COMP-GIS', 4], ['CODE_GLOB', 'POS-DP-*-GIS', 'COMP-DATA', 3],
        ['CODE_GLOB', 'POS-DP-*-FS',  'COMP-MKP', 3], ['CODE_GLOB', 'POS-DP-*-FS',  'COMP-DATA', 3],
        ['CODE_GLOB', 'POS-FMIS-*',   'COMP-GIS', 4], ['CODE_GLOB', 'POS-STR-*',    'COMP-SWS', 4],
        ['CODE_GLOB', 'POS-FR-*',     'COMP-GY',  4], ['CODE_GLOB', 'POS-PLM-*',    'COMP-PEAT', 4]
      ]
      bulk.each do |mt, mv, cc, lvl|
        cid = comp_map[cc]
        next unless cid
        Development.apply_standard_bulk(db, {
          'competency_id' => cid, 'target_level' => lvl, 'match_type' => mt, 'match_value' => mv, 'is_mandatory' => 1
        }, actor: admin_actor)
      end
    end

    # 3. Training Programs Catalog
    if db.query_one('SELECT COUNT(*) AS c FROM training_programs')['c'].to_i == 0
      comp_map = db.query('SELECT id, code FROM competencies').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }
      progs = [
        ['TRN-GIS-01',  'ArcGIS Pro & WebGIS Enterprise untuk Planning HTI', 'COMP-GIS',  'IN_CLASS',      24, 'ESRI Indonesia / FMIS',   12_000_000],
        ['TRN-DRN-01',  'Sertifikasi Pilot Drone Pemetaan & LiDAR',          'COMP-GIS',  'CERTIFICATION', 32, 'APDI / GeoSurvey',        18_500_000],
        ['TRN-MKP-01',  'Workshop Mikroplanning Presisi & BPC/RO Lapangan',  'COMP-MKP',  'ON_THE_JOB',    24, 'OP Regional Academy',      6_500_000],
        ['TRN-SWS-01',  'Wood Supply Optimization & Linear Programming',     'COMP-SWS',  'IN_CLASS',      20, 'Strategic Planning Inst.', 15_000_000],
        ['TRN-GY-01',   'Biometrika Hutan & Pemodelan Growth & Yield',       'COMP-GY',   'IN_CLASS',      24, 'IPB / R&D Forestry',      11_000_000],
        ['TRN-PEAT-01', 'Best Practices Tata Air Gambut & Monitoring TMA',   'COMP-PEAT', 'CERTIFICATION', 16, 'BRGM / PLM Expert',        8_500_000],
        ['TRN-LDR-01',  'Forestry Leadership & Coaching for Section/Dept Head', 'COMP-LDR', 'COACHING',    16, 'Corporate Learning Ctr',  10_000_000],
        ['TRN-DATA-01', 'Data Analytics & QA Planning Verification',         'COMP-DATA', 'E_LEARNING',    12, 'Internal FMIS',            2_500_000]
      ]
      progs.each do |code, name, cc, meth, hrs, prov, cost|
        db.insert('training_programs', {
          code: code, name: name, competency_id: comp_map[cc], delivery_method: meth,
          duration_hours: hrs, provider: prov, estimated_cost: cost, is_active: 1, updated_by: 'system'
        })
      end
    end

    # 4. Sample Competency Assessments, Trainings & Succession Plans
    return if db.query_one('SELECT COUNT(*) AS c FROM competency_assessments')['c'].to_i > 0

    emp_map = db.query('SELECT id, emp_no FROM employees').each_with_object({}) { |r, h| h[r['emp_no']] = r['id'].to_i }
    pos_map = db.query('SELECT id, code FROM positions').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }
    comp_map = db.query('SELECT id, code FROM competencies').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }
    prog_map = db.query('SELECT id, code FROM training_programs').each_with_object({}) { |r, h| h[r['code']] = r['id'].to_i }
    actor = { 'username' => 'system', 'full_name' => 'Hendra Wijaya' }

    # Assess key Planning employees
    samples = [
      ['PLN-0002', [['COMP-LDR', 5, 4], ['COMP-DATA', 5, 4], ['COMP-MKP', 5, 4]], 96.0],
      ['PLN-0003', [['COMP-LDR', 4, 4], ['COMP-GIS', 5, 5], ['COMP-DATA', 5, 4]], 100.3],
      ['PLN-0007', [['COMP-LDR', 4, 4], ['COMP-MKP', 5, 4]], 95.0],
      ['PLN-0008', [['COMP-LDR', 4, 3], ['COMP-MKP', 4, 4], ['COMP-GIS', 3, 3], ['COMP-DATA', 4, 4]], 89.5],
      ['PLN-0009', [['COMP-MKP', 3, 3], ['COMP-DATA', 2, 3]], 88.0],
      ['PLN-0010', [['COMP-GIS', 3, 4], ['COMP-DATA', 3, 3]], 94.0],
      ['PLN-0012', [['COMP-GIS', 4, 4], ['COMP-LDR', 4, 3], ['COMP-DATA', 4, 4]], 98.0],
      ['PLN-0015', [['COMP-SWS', 5, 4], ['COMP-LDR', 4, 3], ['COMP-DATA', 4, 4]], 100.0]
    ]
    samples.each do |eno, sc_list, kpi|
      eid = emp_map[eno]
      next unless eid
      scores = sc_list.map do |cc, act, tgt|
        cid = comp_map[cc]
        next unless cid
        { 'competency_id' => cid, 'actual_level' => act, 'target_level' => tgt }
      end.compact
      Development.upsert_assessment(db, {
        'employee_id' => eid, 'fiscal_year' => 2026, 'period_key' => 'FY',
        'assessor_name' => 'Hendra Wijaya', 'kpi_score_pct' => kpi, 'scores' => scores
      }, actor: actor)
    end

    # Sample Trainings (1 Completed with cert, 1 Draft IDP from gap)
    if emp_map['PLN-0009'] && prog_map['TRN-DATA-01']
      db.insert('employee_trainings', {
        employee_id: emp_map['PLN-0009'], program_id: prog_map['TRN-DATA-01'], competency_id: comp_map['COMP-DATA'],
        fiscal_year: 2026, title: 'Data Analytics & QA Planning Verification', delivery_method: 'E_LEARNING',
        target_date: '2026-06-30', estimated_cost: 2_500_000, status: 'DRAFT',
        notes: 'Rekomendasi dari gap COMP-DATA (actual 2 vs target 3).', created_by: 'bmhsec'
      })
    end
    if emp_map['PLN-0013'] && prog_map['TRN-DRN-01']
      db.insert('employee_trainings', {
        employee_id: emp_map['PLN-0013'], program_id: prog_map['TRN-DRN-01'], competency_id: comp_map['COMP-GIS'],
        fiscal_year: 2026, title: 'Sertifikasi Pilot Drone Pemetaan & LiDAR', delivery_method: 'CERTIFICATION',
        target_date: '2026-03-15', completed_date: '2026-03-14', estimated_cost: 18_500_000, actual_cost: 18_000_000,
        post_test_score: 92.5, certificate_no: 'CERT-APDI-2026-088', valid_until: '2028-03-14',
        status: 'COMPLETED', approved_by: 'Adi Nugroho', created_by: 'system'
      })
    end

    # Sample Succession Plans for Critical Positions
    succ_rows = [
      ['POS-DIV-01', 'PLN-0002', 'READY_NOW',  1, 'LOW',    'APPROVED', 'Rina Hartati (OP Head) siap naik ke Division Head'],
      ['POS-DIV-01', 'PLN-0003', 'READY_1_2Y', 2, 'LOW',    'APPROVED', 'Adi Nugroho (FMIS Head) perlu penguatan SwS & Leadership'],
      ['POS-OP-H',   'PLN-0007', 'READY_NOW',  1, 'LOW',    'APPROVED', 'Fajar Prasetyo (Sub Dept OP PLG) menguasai seluruh region'],
      ['POS-FMIS-H', 'PLN-0012', 'READY_1_2Y', 1, 'MEDIUM', 'DRAFT',    'Dewi Anggraini perlu coaching kepemimpinan'],
      ['POS-STR-H',  'PLN-0015', 'READY_1_2Y', 1, 'LOW',    'APPROVED', 'Arif Hidayat kuat di pemodelan SwS 10Y']
    ]
    succ_rows.each do |pcode, eno, ready, rank, risk, st, notes|
      pid = pos_map[pcode]
      eid = emp_map[eno]
      next unless pid && eid
      db.insert('succession_plans', {
        target_position_id: pid, candidate_employee_id: eid, readiness: ready,
        priority_rank: rank, flight_risk: risk, development_notes: notes,
        status: st, approved_by: st == 'APPROVED' ? 'Hendra Wijaya' : nil, created_by: 'system'
      })
    end
  end
end
