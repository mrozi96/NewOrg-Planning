# frozen_string_literal: true
require_relative 'audit'
require_relative 'auth'
require_relative 'importer'

module Manpower
  SENSITIVE_FIELDS = %w[nik birth_date address salary_band].freeze

  # --- Standard Manning vs Aktual (Gap Analysis) ---

  def self.manning_summary(db, user: nil, fiscal_year: 2026, region: nil, mitra: nil, company: nil, district: nil, dept_id: nil)
    where = ['pos.is_active = 1']
    params = []

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    { 'region' => region, 'mitra' => mitra, 'company' => company, 'district' => district }.each do |k, v|
      next if v.nil? || v.to_s.strip.empty?
      where << "l.#{k} = ?"
      params << v.to_s.strip
    end

    rows = db.query(<<~SQL, params)
      SELECT pos.id AS position_id, pos.code AS position_code, pos.title AS position_title,
             pos.position_level, pos.grade_min, pos.grade_max, pos.is_critical,
             ou.id AS org_unit_id, ou.name AS org_unit_name, ou.code AS org_unit_code, ou.unit_type, ou.parent_id AS org_parent_id,
             l.id AS location_id, l.code AS location_code, l.region, l.mitra, l.company, l.district, l.is_hq,
             COALESCE((SELECT SUM(ms.standard_hc) FROM manning_standards ms WHERE ms.position_id = pos.id AND ms.fiscal_year = #{fiscal_year.to_i}), 0) AS standard_hc,
             COALESCE((SELECT COUNT(*) FROM assignments a WHERE a.position_id = pos.id AND a.is_current = 1), 0) AS actual_hc,
             (SELECT GROUP_CONCAT(e.full_name || ' (G' || COALESCE(e.grade, '-') || ')', ', ')
              FROM assignments a JOIN employees e ON e.id = a.employee_id
              WHERE a.position_id = pos.id AND a.is_current = 1) AS incumbents
      FROM positions pos
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN locations l ON l.id = pos.location_id
      WHERE #{where.join(' AND ')}
      ORDER BY ou.sort_order, pos.position_level, pos.title
    SQL

    # Map each org_unit to its top-level Department
    units = db.query('SELECT id, code, name, short_name, unit_type, parent_id FROM org_units')
    unit_map = units.each_with_object({}) { |u, h| h[u['id'].to_i] = u }
    find_dept = lambda do |uid|
      cur = unit_map[uid.to_i]
      guard = 0
      while cur && cur['unit_type'] != 'DEPARTMENT' && cur['parent_id'] && guard < 10
        cur = unit_map[cur['parent_id'].to_i]
        guard += 1
      end
      cur && cur['unit_type'] == 'DEPARTMENT' ? cur : unit_map[uid.to_i]
    end

    rows.each do |r|
      dept = find_dept.call(r['org_unit_id'])
      r['dept_id'] = dept ? dept['id'] : r['org_unit_id']
      r['dept_name'] = dept ? (dept['short_name'] || dept['name']) : r['org_unit_name']
      r['dept_full_name'] = dept ? dept['name'] : r['org_unit_name']
      std = r['standard_hc'].to_i
      act = r['actual_hc'].to_i
      r['gap'] = act - std
      r['status'] = if std == 0 && act == 0
                      'UNPLANNED'
                    elsif act < std
                      'VACANT'
                    elsif act > std
                      'OVER'
                    else
                      'MATCHED'
                    end
    end

    rows = rows.select { |r| r['dept_id'].to_i == dept_id.to_i } if dept_id && !dept_id.to_s.empty?

    totals = {
      'standard_hc' => rows.sum { |r| r['standard_hc'].to_i },
      'actual_hc' => rows.sum { |r| r['actual_hc'].to_i },
      'vacant_hc' => rows.sum { |r| [r['standard_hc'].to_i - r['actual_hc'].to_i, 0].max },
      'over_hc' => rows.sum { |r| [r['actual_hc'].to_i - r['standard_hc'].to_i, 0].max },
      'position_count' => rows.size,
      'critical_vacant' => rows.count { |r| r['is_critical'].to_i == 1 && r['actual_hc'].to_i < r['standard_hc'].to_i }
    }
    totals['fill_rate_pct'] = totals['standard_hc'] > 0 ? ((totals['actual_hc'].to_f / totals['standard_hc']) * 100.0).round(1) : 0.0

    by_dept = rows.group_by { |r| r['dept_id'] }.map do |did, list|
      s = list.sum { |x| x['standard_hc'].to_i }
      a = list.sum { |x| x['actual_hc'].to_i }
      {
        'dept_id' => did,
        'dept_name' => list.first['dept_name'],
        'dept_full_name' => list.first['dept_full_name'],
        'standard_hc' => s,
        'actual_hc' => a,
        'gap' => a - s,
        'vacant_hc' => [s - a, 0].max,
        'fill_rate_pct' => s > 0 ? ((a.to_f / s) * 100.0).round(1) : 0.0
      }
    end

    by_level = rows.group_by { |r| r['position_level'] }.map do |lvl, list|
      s = list.sum { |x| x['standard_hc'].to_i }
      a = list.sum { |x| x['actual_hc'].to_i }
      { 'position_level' => lvl, 'standard_hc' => s, 'actual_hc' => a, 'gap' => a - s }
    end

    {
      'fiscal_year' => fiscal_year.to_i,
      'totals' => totals,
      'by_department' => by_dept,
      'by_level' => by_level,
      'rows' => rows
    }
  end

  def self.upsert_manning_standard(db, data, actor:)
    pos_id = data['position_id'].to_i
    raise ArgumentError, 'position_id wajib diisi.' if pos_id <= 0
    pos = db.query_one('SELECT * FROM positions WHERE id = ?', [pos_id])
    raise ArgumentError, 'Posisi tidak ditemukan.' unless pos
    loc_id = data['location_id'].to_s.strip.empty? ? pos['location_id'] : data['location_id'].to_i
    fy = (data['fiscal_year'] || 2026).to_i
    std_hc = data['standard_hc'].to_i
    raise ArgumentError, 'standard_hc tidak boleh negatif.' if std_hc < 0

    existing = db.query_one(
      'SELECT * FROM manning_standards WHERE position_id = ? AND fiscal_year = ? AND ((location_id IS NULL AND ? IS NULL) OR location_id = ?)',
      [pos_id, fy, loc_id, loc_id]
    )
    if existing
      db.update('manning_standards', existing['id'], {
        standard_hc: std_hc,
        notes: data['notes'],
        updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
      })
      after = db.query_one('SELECT * FROM manning_standards WHERE id = ?', [existing['id']])
      Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'manning_standard', entity_id: existing['id'],
                summary: "Ubah standard manning #{pos['code']} (#{fy}) = #{std_hc}", before: existing, after: after)
      after
    else
      id = db.insert('manning_standards', {
        position_id: pos_id,
        location_id: loc_id,
        fiscal_year: fy,
        standard_hc: std_hc,
        notes: data['notes']
      })
      after = db.query_one('SELECT * FROM manning_standards WHERE id = ?', [id])
      Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'manning_standard', entity_id: id,
                summary: "Set standard manning #{pos['code']} (#{fy}) = #{std_hc}", after: after)
      after
    end
  end

  # --- Employees & Assignments ---

  def self.list_employees(db, user: nil, region: nil, mitra: nil, company: nil, district: nil, status: nil, q: nil)
    where = ['e.is_active = 1']
    params = []

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    { 'region' => region, 'mitra' => mitra, 'company' => company, 'district' => district }.each do |k, v|
      next if v.nil? || v.to_s.strip.empty?
      where << "l.#{k} = ?"
      params << v.to_s.strip
    end
    if status && !status.to_s.strip.empty?
      where << 'e.employment_status = ?'
      params << status.to_s.strip.upcase
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(e.emp_no) LIKE ? OR lower(e.full_name) LIKE ? OR lower(COALESCE(pos.title, \'\')) LIKE ? OR lower(COALESCE(ou.name, \'\')) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like, like)
    end

    rows = db.query(<<~SQL, params)
      SELECT e.*,
             l.code AS location_code, l.region, l.mitra, l.company, l.district, l.is_hq,
             a.id AS assignment_id, a.position_id, a.assignment_type, a.start_date AS assignment_start,
             pos.code AS position_code, pos.title AS position_title, pos.position_level,
             ou.id AS org_unit_id, ou.name AS org_unit_name, ou.short_name AS org_unit_short
      FROM employees e
      LEFT JOIN assignments a ON a.employee_id = e.id AND a.is_current = 1 AND a.assignment_type = 'PRIMARY'
      LEFT JOIN positions pos ON pos.id = a.position_id
      LEFT JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN locations l ON l.id = COALESCE(a.location_id, e.base_location_id)
      WHERE #{where.join(' AND ')}
      ORDER BY COALESCE(e.grade, 0) DESC, e.full_name
    SQL

    sensitive = Auth.can?(user, :view_sensitive_hr)
    rows.map { |r| mask_sensitive(r, sensitive) }
  end

  def self.create_employee(db, data, actor:)
    emp_no = data['emp_no'].to_s.strip.upcase
    full_name = data['full_name'].to_s.strip
    raise ArgumentError, 'NIP (emp_no) dan nama lengkap wajib diisi.' if emp_no.empty? || full_name.empty?
    grade = data['grade'].to_s.strip.empty? ? nil : data['grade'].to_i
    raise ArgumentError, 'Grade harus antara 1 dan 20.' if grade && !(1..20).cover?(grade)

    id = db.insert('employees', {
      emp_no: emp_no,
      full_name: full_name,
      nik: blank_str(data['nik']),
      gender: blank_str(data['gender']),
      birth_date: blank_str(data['birth_date']),
      email: blank_str(data['email']),
      phone: blank_str(data['phone']),
      address: blank_str(data['address']),
      education: blank_str(data['education']),
      major: blank_str(data['major']),
      join_date: blank_str(data['join_date']),
      employment_status: (data['employment_status'] || 'PERMANENT').to_s.upcase,
      grade: grade,
      base_location_id: blank_int(data['base_location_id']),
      salary_band: blank_str(data['salary_band']),
      notes: blank_str(data['notes']),
      is_active: 1
    })

    if data['position_id'] && !data['position_id'].to_s.strip.empty?
      db.insert('assignments', {
        employee_id: id,
        position_id: data['position_id'].to_i,
        location_id: blank_int(data['base_location_id']),
        assignment_type: (data['assignment_type'] || 'PRIMARY').to_s.upcase,
        start_date: blank_str(data['start_date']) || blank_str(data['join_date']) || Time.now.strftime('%Y-%m-%d'),
        is_current: 1
      })
    end

    row = db.query_one('SELECT * FROM employees WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'employee', entity_id: id,
              summary: "Tambah karyawan #{emp_no} — #{full_name}", after: mask_sensitive(row, false))
    row
  end

  def self.update_employee(db, id, data, actor:)
    before = db.query_one('SELECT * FROM employees WHERE id = ?', [id])
    raise ArgumentError, 'Karyawan tidak ditemukan.' unless before

    updates = {}
    %w[emp_no full_name nik gender birth_date email phone address education major join_date employment_status salary_band notes].each do |f|
      updates[f] = blank_str(data[f]) if data.key?(f)
    end
    updates['emp_no'] = updates['emp_no'].upcase if updates['emp_no']
    updates['employment_status'] = updates['employment_status'].upcase if updates['employment_status']
    if data.key?('grade')
      g = data['grade'].to_s.strip.empty? ? nil : data['grade'].to_i
      raise ArgumentError, 'Grade harus antara 1 dan 20.' if g && !(1..20).cover?(g)
      updates['grade'] = g
    end
    updates['base_location_id'] = blank_int(data['base_location_id']) if data.key?('base_location_id')
    updates['is_active'] = data['is_active'] ? 1 : 0 if data.key?('is_active')
    updates['updated_at'] = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    db.update('employees', id, updates) unless updates.empty?

    if data.key?('position_id')
      new_pos = blank_int(data['position_id'])
      cur_asgn = db.query_one("SELECT * FROM assignments WHERE employee_id = ? AND is_current = 1 AND assignment_type = 'PRIMARY'", [id])
      if new_pos
        if cur_asgn && cur_asgn['position_id'].to_i == new_pos
          db.update('assignments', cur_asgn['id'], {
            location_id: blank_int(data['base_location_id']) || cur_asgn['location_id'],
            updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
          })
        else
          if cur_asgn
            db.update('assignments', cur_asgn['id'], {
              is_current: 0,
              end_date: Time.now.strftime('%Y-%m-%d'),
              updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
            })
          end
          db.insert('assignments', {
            employee_id: id,
            position_id: new_pos,
            location_id: blank_int(data['base_location_id']) || before['base_location_id'],
            assignment_type: 'PRIMARY',
            start_date: Time.now.strftime('%Y-%m-%d'),
            is_current: 1
          })
        end
      elsif cur_asgn
        db.update('assignments', cur_asgn['id'], {
          is_current: 0,
          end_date: Time.now.strftime('%Y-%m-%d'),
          updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
        })
      end
    end

    after = db.query_one('SELECT * FROM employees WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'employee', entity_id: id,
              summary: "Ubah karyawan #{after['emp_no']} — #{after['full_name']}",
              before: mask_sensitive(before, false), after: mask_sensitive(after, false))
    after
  end

  def self.delete_employee(db, id, actor:)
    before = db.query_one('SELECT * FROM employees WHERE id = ?', [id])
    raise ArgumentError, 'Karyawan tidak ditemukan.' unless before
    db.update('employees', id, { is_active: 0, employment_status: 'RESIGNED', updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S') })
    db.execute('UPDATE assignments SET is_current = 0, end_date = ? WHERE employee_id = ? AND is_current = 1', [Time.now.strftime('%Y-%m-%d'), id])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'employee', entity_id: id,
              summary: "Nonaktifkan karyawan #{before['emp_no']} — #{before['full_name']}", before: mask_sensitive(before, false))
    { 'ok' => true }
  end

  # --- CSV / XLSX Import with Preview & Validation ---

  def self.preview_employee_import(db, parsed)
    pos_by_code = db.query('SELECT id, code, title FROM positions WHERE is_active = 1').each_with_object({}) { |p, h| h[p['code'].upcase] = p }
    loc_by_code = db.query('SELECT id, code FROM locations WHERE is_active = 1').each_with_object({}) { |l, h| h[l['code'].upcase] = l }
    existing_emp = db.query('SELECT emp_no FROM employees').each_with_object({}) { |e, h| h[e['emp_no'].upcase] = true }

    preview = []
    valid_count = 0
    error_count = 0

    (parsed['rows'] || []).each do |r|
      emp_no = (r['emp_no'] || r['nip'] || '').strip.upcase
      full_name = (r['full_name'] || r['nama'] || r['name'] || '').strip
      grade_s = (r['grade'] || '').strip
      pos_code = (r['position_code'] || r['kode_posisi'] || '').strip.upcase
      loc_code = (r['location_code'] || r['kode_lokasi'] || '').strip.upcase
      errors = []

      errors << 'emp_no/NIP kosong' if emp_no.empty?
      errors << 'full_name/nama kosong' if full_name.empty?
      if !grade_s.empty? && !(1..20).cover?(grade_s.to_i)
        errors << "grade #{grade_s} harus 1-20"
      end
      if !pos_code.empty? && !pos_by_code[pos_code]
        errors << "position_code '#{pos_code}' tidak ditemukan"
      end
      if !loc_code.empty? && !loc_by_code[loc_code]
        errors << "location_code '#{loc_code}' tidak ditemukan"
      end

      status = errors.empty? ? (existing_emp[emp_no] ? 'UPDATE' : 'CREATE') : 'ERROR'
      errors.empty? ? valid_count += 1 : error_count += 1

      preview << {
        'row' => r['_row'],
        'emp_no' => emp_no,
        'full_name' => full_name,
        'grade' => grade_s.empty? ? nil : grade_s.to_i,
        'position_code' => pos_code,
        'location_code' => loc_code,
        'employment_status' => (r['employment_status'] || r['status'] || 'PERMANENT').strip.upcase,
        'email' => r['email'].to_s.strip,
        'phone' => r['phone'].to_s.strip,
        'education' => r['education'].to_s.strip,
        'major' => r['major'].to_s.strip,
        'join_date' => r['join_date'].to_s.strip,
        'action' => status,
        'errors' => errors
      }
    end

    {
      'headers' => parsed['headers'],
      'total_rows' => preview.size,
      'valid_count' => valid_count,
      'error_count' => error_count,
      'preview' => preview
    }
  end

  def self.commit_employee_import(db, parsed, actor:)
    prev = preview_employee_import(db, parsed)
    pos_by_code = db.query('SELECT id, code FROM positions WHERE is_active = 1').each_with_object({}) { |p, h| h[p['code'].upcase] = p['id'] }
    loc_by_code = db.query('SELECT id, code FROM locations WHERE is_active = 1').each_with_object({}) { |l, h| h[l['code'].upcase] = l['id'] }

    created = 0
    updated = 0
    skipped = 0

    prev['preview'].each do |item|
      if item['action'] == 'ERROR'
        skipped += 1
        next
      end
      existing = db.query_one('SELECT id FROM employees WHERE upper(emp_no) = ?', [item['emp_no']])
      payload = {
        'emp_no' => item['emp_no'],
        'full_name' => item['full_name'],
        'grade' => item['grade'],
        'employment_status' => item['employment_status'].empty? ? 'PERMANENT' : item['employment_status'],
        'email' => item['email'],
        'phone' => item['phone'],
        'education' => item['education'],
        'major' => item['major'],
        'join_date' => item['join_date'],
        'base_location_id' => item['location_code'].empty? ? nil : loc_by_code[item['location_code']],
        'position_id' => item['position_code'].empty? ? nil : pos_by_code[item['position_code']]
      }
      if existing
        update_employee(db, existing['id'], payload, actor: actor)
        updated += 1
      else
        create_employee(db, payload, actor: actor)
        created += 1
      end
    end

    Audit.log(db, actor: actor, action: 'IMPORT', entity_type: 'employee',
              summary: "Import karyawan: #{created} baru, #{updated} update, #{skipped} dilewati")
    { 'created' => created, 'updated' => updated, 'skipped' => skipped, 'total' => prev['total_rows'] }
  end

  def self.mask_sensitive(row, allowed)
    return row if allowed || row.nil?
    copy = row.dup
    SENSITIVE_FIELDS.each do |f|
      copy[f] = copy[f].nil? || copy[f].to_s.empty? ? nil : '••••••'
    end
    copy['sensitive_masked'] = true
    copy
  end

  def self.blank_str(v)
    return nil if v.nil?
    s = v.to_s.strip
    s.empty? ? nil : s
  end

  def self.blank_int(v)
    return nil if v.nil?
    s = v.to_s.strip
    s.empty? ? nil : s.to_i
  end
end
