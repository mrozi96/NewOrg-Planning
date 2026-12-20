# frozen_string_literal: true
require 'json'
require_relative 'audit'
require_relative 'auth'

module Organization
  # --- M1: Division Profile (Vision, Mission, Values, Strategic Objectives) ---

  def self.list_profiles(db)
    rows = db.query('SELECT * FROM division_profiles ORDER BY fiscal_year DESC')
    rows.map { |r| hydrate_profile(r) }
  end

  def self.get_profile(db, fiscal_year: nil)
    row = if fiscal_year
            db.query_one('SELECT * FROM division_profiles WHERE fiscal_year = ?', [fiscal_year.to_i])
          else
            db.query_one('SELECT * FROM division_profiles ORDER BY fiscal_year DESC LIMIT 1')
          end
    row ? hydrate_profile(row) : nil
  end

  def self.upsert_profile(db, data, actor:)
    fy = (data['fiscal_year'] || Time.now.year).to_i
    raise ArgumentError, 'Visi wajib diisi.' if data['vision'].to_s.strip.empty?
    mission = data['mission'].is_a?(Array) ? data['mission'].map(&:to_s).map(&:strip).reject(&:empty?) : []
    values = data['values'].is_a?(Array) ? data['values'] : []
    objectives = data['objectives'].is_a?(Array) ? data['objectives'] : []

    existing = db.query_one('SELECT * FROM division_profiles WHERE fiscal_year = ?', [fy])
    payload = {
      division_name: (data['division_name'] || 'Planning Division').to_s.strip,
      vision: data['vision'].to_s.strip,
      mission_json: JSON.generate(mission),
      values_json: JSON.generate(values),
      objectives_json: JSON.generate(objectives),
      status: (data['status'] || 'ACTIVE').to_s.upcase,
      updated_by: actor.is_a?(Hash) ? actor['username'] : 'system',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }
    if existing
      db.update('division_profiles', existing['id'], payload)
      after = db.query_one('SELECT * FROM division_profiles WHERE id = ?', [existing['id']])
      Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'division_profile', entity_id: existing['id'],
                summary: "Ubah Profil Divisi tahun #{fy}", before: existing, after: after)
      hydrate_profile(after)
    else
      payload[:fiscal_year] = fy
      id = db.insert('division_profiles', payload)
      after = db.query_one('SELECT * FROM division_profiles WHERE id = ?', [id])
      Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'division_profile', entity_id: id,
                summary: "Buat Profil Divisi tahun #{fy}", after: after)
      hydrate_profile(after)
    end
  end

  def self.hydrate_profile(row)
    {
      'id' => row['id'],
      'fiscal_year' => row['fiscal_year'],
      'division_name' => row['division_name'],
      'vision' => row['vision'],
      'mission' => safe_json_array(row['mission_json']),
      'values' => safe_json_array(row['values_json']),
      'objectives' => safe_json_array(row['objectives_json']),
      'status' => row['status'],
      'updated_by' => row['updated_by'],
      'updated_at' => row['updated_at']
    }
  end

  def self.safe_json_array(str)
    parsed = JSON.parse(str.to_s)
    parsed.is_a?(Array) ? parsed : []
  rescue
    []
  end

  # --- M2: Org Units ---

  def self.list_org_units(db, include_inactive: false)
    where = include_inactive ? '' : 'WHERE ou.is_active = 1'
    db.query(<<~SQL)
      SELECT ou.*,
             p.name AS parent_name, p.code AS parent_code,
             l.code AS location_code, l.region, l.mitra, l.company, l.district, l.is_hq,
             (SELECT COUNT(*) FROM positions pos WHERE pos.org_unit_id = ou.id AND pos.is_active = 1) AS position_count
      FROM org_units ou
      LEFT JOIN org_units p ON p.id = ou.parent_id
      LEFT JOIN locations l ON l.id = ou.location_id
      #{where}
      ORDER BY
        CASE ou.unit_type
          WHEN 'DIVISION' THEN 1
          WHEN 'DEPARTMENT' THEN 2
          WHEN 'SUB_DEPARTMENT' THEN 3
          WHEN 'SECTION' THEN 4
          ELSE 5
        END,
        ou.sort_order, ou.name
    SQL
  end

  def self.create_org_unit(db, data, actor:)
    code = data['code'].to_s.strip.upcase
    name = data['name'].to_s.strip
    utype = data['unit_type'].to_s.strip.upcase
    raise ArgumentError, 'Kode dan nama unit wajib diisi.' if code.empty? || name.empty?
    raise ArgumentError, 'unit_type tidak valid.' unless %w[DIVISION DEPARTMENT SUB_DEPARTMENT SECTION].include?(utype)

    id = db.insert('org_units', {
      code: code,
      name: name,
      short_name: data['short_name'].to_s.strip.empty? ? nil : data['short_name'].to_s.strip,
      unit_type: utype,
      parent_id: blank_to_nil(data['parent_id']),
      location_id: blank_to_nil(data['location_id']),
      description: data['description'],
      sort_order: (data['sort_order'] || 0).to_i,
      valid_from: data['valid_from'].to_s.strip.empty? ? '2026-01-01' : data['valid_from'].to_s.strip,
      valid_to: blank_to_nil(data['valid_to']),
      is_active: 1
    })
    row = db.query_one('SELECT * FROM org_units WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'org_unit', entity_id: id,
              summary: "Tambah unit #{code} — #{name} (#{utype})", after: row)
    row
  end

  def self.update_org_unit(db, id, data, actor:)
    before = db.query_one('SELECT * FROM org_units WHERE id = ?', [id])
    raise ArgumentError, 'Unit organisasi tidak ditemukan.' unless before
    if data['parent_id'] && data['parent_id'].to_i == id.to_i
      raise ArgumentError, 'Unit tidak boleh menjadi induk dirinya sendiri.'
    end
    updates = {}
    %w[code name short_name unit_type description valid_from].each do |f|
      updates[f] = data[f].to_s.strip if data.key?(f) && !data[f].nil?
    end
    updates['code'] = updates['code'].upcase if updates['code']
    updates['unit_type'] = updates['unit_type'].upcase if updates['unit_type']
    updates['parent_id'] = blank_to_nil(data['parent_id']) if data.key?('parent_id')
    updates['location_id'] = blank_to_nil(data['location_id']) if data.key?('location_id')
    updates['valid_to'] = blank_to_nil(data['valid_to']) if data.key?('valid_to')
    updates['sort_order'] = data['sort_order'].to_i if data.key?('sort_order')
    updates['is_active'] = data['is_active'] ? 1 : 0 if data.key?('is_active')
    updates['updated_at'] = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    db.update('org_units', id, updates)
    after = db.query_one('SELECT * FROM org_units WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'org_unit', entity_id: id,
              summary: "Ubah unit #{after['code']} — #{after['name']}", before: before, after: after)
    after
  end

  def self.delete_org_unit(db, id, actor:)
    before = db.query_one('SELECT * FROM org_units WHERE id = ?', [id])
    raise ArgumentError, 'Unit organisasi tidak ditemukan.' unless before
    child_cnt = db.query_one('SELECT COUNT(*) AS c FROM org_units WHERE parent_id = ? AND is_active = 1', [id])['c'].to_i
    raise ArgumentError, 'Unit masih memiliki sub-unit aktif.' if child_cnt > 0
    pos_cnt = db.query_one('SELECT COUNT(*) AS c FROM positions WHERE org_unit_id = ? AND is_active = 1', [id])['c'].to_i
    raise ArgumentError, 'Unit masih memiliki posisi aktif.' if pos_cnt > 0
    db.update('org_units', id, { is_active: 0, updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S') })
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'org_unit', entity_id: id,
              summary: "Nonaktifkan unit #{before['code']}", before: before)
    { 'ok' => true }
  end

  # --- M2: Positions & Closure Table (position_path) ---

  def self.rebuild_position_path(db)
    positions = db.query('SELECT id, reports_to_position_id FROM positions')
    parent_of = {}
    positions.each { |p| parent_of[p['id'].to_i] = p['reports_to_position_id'] ? p['reports_to_position_id'].to_i : nil }

    stmts = ['DELETE FROM position_path;']
    positions.each do |p|
      desc = p['id'].to_i
      curr = desc
      depth = 0
      visited = {}
      while curr && !visited[curr]
        visited[curr] = true
        stmts << "INSERT INTO position_path (ancestor_id, descendant_id, depth) VALUES (#{curr}, #{desc}, #{depth});"
        curr = parent_of[curr]
        depth += 1
      end
    end
    db.exec_script(stmts.join("\n"))
  end

  def self.list_positions(db, user: nil, org_unit_id: nil, position_level: nil, region: nil, mitra: nil, company: nil, district: nil, q: nil, fiscal_year: 2026)
    where = ['pos.is_active = 1']
    params = []

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    allowed_ids = Auth.position_allowed_ids(db, user)
    if allowed_ids
      if allowed_ids.empty?
        return []
      else
        where << "pos.id IN (#{allowed_ids.map(&:to_i).join(',')})"
      end
    end

    if org_unit_id && !org_unit_id.to_s.empty?
      where << 'pos.org_unit_id = ?'
      params << org_unit_id.to_i
    end
    if position_level && !position_level.to_s.empty?
      where << 'pos.position_level = ?'
      params << position_level.to_s.upcase
    end
    { 'region' => region, 'mitra' => mitra, 'company' => company, 'district' => district }.each do |k, v|
      next if v.nil? || v.to_s.strip.empty?
      where << "l.#{k} = ?"
      params << v.to_s.strip
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(pos.title) LIKE ? OR lower(pos.code) LIKE ? OR lower(ou.name) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like)
    end

    db.query(<<~SQL, params)
      SELECT pos.*,
             ou.name AS org_unit_name, ou.code AS org_unit_code, ou.unit_type, ou.short_name AS org_unit_short,
             sup.title AS reports_to_title, sup.code AS reports_to_code,
             l.code AS location_code, l.region, l.mitra, l.company, l.district, l.is_hq,
             COALESCE((SELECT SUM(ms.standard_hc) FROM manning_standards ms WHERE ms.position_id = pos.id AND ms.fiscal_year = #{fiscal_year.to_i}), 0) AS standard_hc,
             COALESCE((SELECT COUNT(*) FROM assignments a WHERE a.position_id = pos.id AND a.is_current = 1), 0) AS actual_hc,
             (SELECT GROUP_CONCAT(e.full_name, ', ')
              FROM assignments a JOIN employees e ON e.id = a.employee_id
              WHERE a.position_id = pos.id AND a.is_current = 1) AS incumbents,
             (SELECT COUNT(*) FROM position_path pp WHERE pp.ancestor_id = pos.id AND pp.depth > 0) AS subtree_count
      FROM positions pos
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN positions sup ON sup.id = pos.reports_to_position_id
      LEFT JOIN locations l ON l.id = pos.location_id
      WHERE #{where.join(' AND ')}
      ORDER BY
        CASE pos.position_level
          WHEN 'DIVISION_HEAD' THEN 1
          WHEN 'DEPT_HEAD' THEN 2
          WHEN 'SUB_DEPT_HEAD' THEN 3
          WHEN 'SECTION_HEAD' THEN 4
          WHEN 'SPECIALIST' THEN 5
          WHEN 'OFFICER' THEN 6
          ELSE 7
        END,
        ou.sort_order, pos.title
    SQL
  end

  def self.create_position(db, data, actor:)
    code = data['code'].to_s.strip.upcase
    title = data['title'].to_s.strip
    org_unit_id = data['org_unit_id'].to_i
    level = data['position_level'].to_s.strip.upcase
    raise ArgumentError, 'Kode, judul posisi, dan unit wajib diisi.' if code.empty? || title.empty? || org_unit_id <= 0
    raise ArgumentError, 'position_level tidak valid.' unless %w[DIVISION_HEAD DEPT_HEAD SUB_DEPT_HEAD SECTION_HEAD OFFICER SPECIALIST].include?(level)

    band = db.query_one('SELECT grade_min, grade_max FROM grade_bands WHERE position_level = ?', [level])
    gmin = data['grade_min'] ? data['grade_min'].to_i : (band ? band['grade_min'].to_i : 1)
    gmax = data['grade_max'] ? data['grade_max'].to_i : (band ? band['grade_max'].to_i : 20)
    raise ArgumentError, 'Grade harus antara 1 dan 20 (min <= max).' unless (1..20).cover?(gmin) && (1..20).cover?(gmax) && gmin <= gmax

    id = db.insert('positions', {
      code: code,
      title: title,
      org_unit_id: org_unit_id,
      position_level: level,
      grade_min: gmin,
      grade_max: gmax,
      reports_to_position_id: blank_to_nil(data['reports_to_position_id']),
      location_id: blank_to_nil(data['location_id']),
      is_head: data['is_head'] ? 1 : 0,
      is_critical: data['is_critical'] ? 1 : 0,
      valid_from: data['valid_from'].to_s.strip.empty? ? '2026-01-01' : data['valid_from'].to_s.strip,
      notes: data['notes'],
      is_active: 1
    })
    rebuild_position_path(db)

    if data.key?('standard_hc') && !data['standard_hc'].to_s.strip.empty?
      db.execute(<<~SQL, [id, blank_to_nil(data['location_id']), (data['fiscal_year'] || 2026).to_i, data['standard_hc'].to_i])
        INSERT INTO manning_standards (position_id, location_id, fiscal_year, standard_hc)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(position_id, location_id, fiscal_year) DO UPDATE SET standard_hc = excluded.standard_hc
      SQL
    end

    row = db.query_one('SELECT * FROM positions WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'position', entity_id: id,
              summary: "Tambah posisi #{code} — #{title} (#{level})", after: row)
    row
  end

  def self.update_position(db, id, data, actor:)
    before = db.query_one('SELECT * FROM positions WHERE id = ?', [id])
    raise ArgumentError, 'Posisi tidak ditemukan.' unless before
    if data['reports_to_position_id'] && !data['reports_to_position_id'].to_s.empty?
      new_sup = data['reports_to_position_id'].to_i
      raise ArgumentError, 'Posisi tidak boleh melapor ke dirinya sendiri.' if new_sup == id.to_i
      cycle = db.query_one('SELECT 1 FROM position_path WHERE ancestor_id = ? AND descendant_id = ?', [id.to_i, new_sup])
      raise ArgumentError, 'Perubahan atasan akan menyebabkan siklus (circular reporting).' if cycle
    end

    updates = {}
    %w[code title position_level notes valid_from].each do |f|
      updates[f] = data[f].to_s.strip if data.key?(f) && !data[f].nil?
    end
    updates['code'] = updates['code'].upcase if updates['code']
    updates['position_level'] = updates['position_level'].upcase if updates['position_level']
    updates['org_unit_id'] = data['org_unit_id'].to_i if data.key?('org_unit_id') && !data['org_unit_id'].to_s.empty?
    updates['grade_min'] = data['grade_min'].to_i if data.key?('grade_min')
    updates['grade_max'] = data['grade_max'].to_i if data.key?('grade_max')
    updates['reports_to_position_id'] = blank_to_nil(data['reports_to_position_id']) if data.key?('reports_to_position_id')
    updates['location_id'] = blank_to_nil(data['location_id']) if data.key?('location_id')
    updates['is_head'] = data['is_head'] ? 1 : 0 if data.key?('is_head')
    updates['is_critical'] = data['is_critical'] ? 1 : 0 if data.key?('is_critical')
    updates['is_active'] = data['is_active'] ? 1 : 0 if data.key?('is_active')
    updates['updated_at'] = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    db.update('positions', id, updates)
    rebuild_position_path(db)

    after = db.query_one('SELECT * FROM positions WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'position', entity_id: id,
              summary: "Ubah posisi #{after['code']} — #{after['title']}", before: before, after: after)
    after
  end

  def self.delete_position(db, id, actor:)
    before = db.query_one('SELECT * FROM positions WHERE id = ?', [id])
    raise ArgumentError, 'Posisi tidak ditemukan.' unless before
    sub_cnt = db.query_one('SELECT COUNT(*) AS c FROM positions WHERE reports_to_position_id = ? AND is_active = 1', [id])['c'].to_i
    raise ArgumentError, 'Posisi masih memiliki bawahan aktif. Pindahkan bawahan terlebih dahulu.' if sub_cnt > 0
    db.update('positions', id, { is_active: 0, updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S') })
    rebuild_position_path(db)
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'position', entity_id: id,
              summary: "Nonaktifkan posisi #{before['code']}", before: before)
    { 'ok' => true }
  end

  # Full nested OChart tree built from `positions` (`reports_to_position_id`)
  def self.ochart_tree(db, user: nil, fiscal_year: 2026)
    rows = list_positions(db, user: user, fiscal_year: fiscal_year)
    by_id = {}
    rows.each do |r|
      by_id[r['id'].to_i] = r.merge('children' => [])
    end
    roots = []
    rows.each do |r|
      node = by_id[r['id'].to_i]
      pid = r['reports_to_position_id'] ? r['reports_to_position_id'].to_i : nil
      if pid && by_id[pid]
        by_id[pid]['children'] << node
      else
        roots << node
      end
    end
    roots
  end

  def self.position_detail(db, id, user: nil, fiscal_year: 2026)
    pos = db.query_one(<<~SQL, [id.to_i])
      SELECT pos.*,
             ou.name AS org_unit_name, ou.code AS org_unit_code, ou.unit_type,
             sup.title AS reports_to_title, sup.code AS reports_to_code,
             l.code AS location_code, l.region, l.mitra, l.company, l.district, l.is_hq,
             COALESCE((SELECT SUM(ms.standard_hc) FROM manning_standards ms WHERE ms.position_id = pos.id AND ms.fiscal_year = #{fiscal_year.to_i}), 0) AS standard_hc
      FROM positions pos
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN positions sup ON sup.id = pos.reports_to_position_id
      LEFT JOIN locations l ON l.id = pos.location_id
      WHERE pos.id = ?
    SQL
    raise ArgumentError, 'Posisi tidak ditemukan.' unless pos

    sensitive = Auth.can?(user, :view_sensitive_hr)
    holders = db.query(<<~SQL, [id.to_i])
      SELECT a.id AS assignment_id, a.assignment_type, a.start_date, a.end_date,
             e.id AS employee_id, e.emp_no, e.full_name, e.grade, e.employment_status,
             e.education, e.major, e.join_date, e.email, e.phone, e.nik, e.salary_band
      FROM assignments a
      JOIN employees e ON e.id = a.employee_id
      WHERE a.position_id = ? AND a.is_current = 1
      ORDER BY a.assignment_type, e.full_name
    SQL
    holders.each do |h|
      unless sensitive
        h['nik'] = nil
        h['salary_band'] = nil
      end
    end

    direct_reports = db.query(<<~SQL, [id.to_i])
      SELECT p.id, p.code, p.title, p.position_level, p.grade_min, p.grade_max,
             ou.name AS org_unit_name,
             COALESCE((SELECT COUNT(*) FROM assignments a WHERE a.position_id = p.id AND a.is_current = 1), 0) AS actual_hc,
             COALESCE((SELECT SUM(ms.standard_hc) FROM manning_standards ms WHERE ms.position_id = p.id AND ms.fiscal_year = #{fiscal_year.to_i}), 0) AS standard_hc
      FROM positions p
      JOIN org_units ou ON ou.id = p.org_unit_id
      WHERE p.reports_to_position_id = ? AND p.is_active = 1
      ORDER BY p.position_level, p.title
    SQL

    subtree_stats = db.query_one(<<~SQL, [id.to_i])
      SELECT COUNT(*) AS total_positions,
             COALESCE(SUM((SELECT SUM(ms.standard_hc) FROM manning_standards ms WHERE ms.position_id = pp.descendant_id AND ms.fiscal_year = #{fiscal_year.to_i})), 0) AS total_standard_hc,
             COALESCE(SUM((SELECT COUNT(*) FROM assignments a WHERE a.position_id = pp.descendant_id AND a.is_current = 1)), 0) AS total_actual_hc
      FROM position_path pp
      JOIN positions p ON p.id = pp.descendant_id AND p.is_active = 1
      WHERE pp.ancestor_id = ?
    SQL

    {
      'position' => pos,
      'holders' => holders,
      'direct_reports' => direct_reports,
      'subtree_stats' => subtree_stats
    }
  end

  def self.blank_to_nil(v)
    return nil if v.nil?
    s = v.to_s.strip
    s.empty? ? nil : s.to_i
  end
end
