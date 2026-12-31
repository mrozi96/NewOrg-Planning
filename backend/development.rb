# frozen_string_literal: true
require 'csv'
require 'time'
require_relative 'audit'
require_relative 'auth'
require_relative 'workflow'

module Development
  COMP_GROUPS = %w[CORE LEADERSHIP TECHNICAL_PLANNING].freeze
  DELIVERY_METHODS = %w[IN_CLASS ON_THE_JOB CERTIFICATION COACHING E_LEARNING].freeze
  READINESS_LEVELS = %w[READY_NOW READY_1_2Y READY_2_3Y EMERGENCY].freeze
  FLIGHT_RISKS = %w[LOW MEDIUM HIGH].freeze

  # --- Helpers ---

  def self.compute_nine_box(fit_pct, kpi_pct)
    fit = fit_pct.to_f
    kpi = kpi_pct.nil? ? 85.0 : kpi_pct.to_f
    pot = fit >= 90 ? 3 : (fit >= 75 ? 2 : 1)
    perf = kpi >= 99.9 ? 3 : (kpi >= 80 ? 2 : 1)
    case [perf, pot]
    when [3, 3] then 'Star (High Perf / High Pot)'
    when [2, 3] then 'High Potential'
    when [3, 2] then 'High Performer'
    when [2, 2] then 'Core Player'
    when [3, 1] then 'Solid Contributor'
    when [1, 3] then 'Rough Diamond'
    when [2, 1] then 'Effective'
    when [1, 2] then 'Inconsistent'
    else             'Need Development'
    end
  end

  def self.position_kpi_score(db, position_id, fiscal_year: 2026)
    return nil unless position_id
    row = db.query_one(<<~SQL, [position_id.to_i, fiscal_year.to_i])
      SELECT ROUND(AVG(ka.achievement_pct), 1) AS avg_ach
      FROM kpi_actuals ka
      JOIN kpi_targets kt ON kt.id = ka.kpi_target_id
      WHERE kt.position_id = ? AND ka.fiscal_year = ? AND ka.actual_value IS NOT NULL
    SQL
    row && row['avg_ach'] ? row['avg_ach'].to_f : nil
  end

  # --- 1. Master Kompetensi & Standard per Posisi ---

  def self.list_competencies(db, include_inactive: false)
    where = include_inactive ? '' : 'WHERE c.is_active = 1'
    db.query(<<~SQL)
      SELECT c.*,
             (SELECT COUNT(*) FROM position_competencies pc WHERE pc.competency_id = c.id) AS position_count
      FROM competencies c
      #{where}
      ORDER BY c.sort_order, c.code
    SQL
  end

  def self.save_competency(db, id, data, actor:)
    code = data['code'].to_s.strip.upcase.gsub(/\s+/, '_')
    name = data['name'].to_s.strip
    grp  = (data['comp_group'] || 'TECHNICAL_PLANNING').to_s.strip.upcase
    raise ArgumentError, 'Kode dan nama kompetensi wajib diisi.' if code.empty? || name.empty?
    raise ArgumentError, "comp_group tidak valid: #{grp}" unless COMP_GROUPS.include?(grp)

    fields = {
      code: code,
      name: name,
      comp_group: grp,
      description: blank_str(data['description']),
      level_1_desc: blank_str(data['level_1_desc']) || 'Basic / Awareness',
      level_2_desc: blank_str(data['level_2_desc']) || 'Developing / Guided',
      level_3_desc: blank_str(data['level_3_desc']) || 'Competent / Independent',
      level_4_desc: blank_str(data['level_4_desc']) || 'Advanced / Mentor',
      level_5_desc: blank_str(data['level_5_desc']) || 'Expert / Thought Leader',
      sort_order: (data['sort_order'] || 50).to_i,
      is_active: data.key?('is_active') ? (truthy?(data['is_active']) ? 1 : 0) : 1,
      updated_by: actor ? actor['username'] : 'system',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }

    if id && id.to_i > 0
      before = db.query_one('SELECT * FROM competencies WHERE id = ?', [id.to_i])
      raise ArgumentError, 'Kompetensi tidak ditemukan.' unless before
      db.update('competencies', id.to_i, fields)
      after = db.query_one('SELECT * FROM competencies WHERE id = ?', [id.to_i])
      Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'competency', entity_id: id.to_i,
                summary: "Update kompetensi #{code}", before: before, after: after)
      after
    else
      cid = db.insert('competencies', fields)
      after = db.query_one('SELECT * FROM competencies WHERE id = ?', [cid])
      Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'competency', entity_id: cid,
                summary: "Tambah kompetensi #{code} — #{name}", after: after)
      after
    end
  end

  def self.delete_competency(db, id, actor:)
    before = db.query_one('SELECT * FROM competencies WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Kompetensi tidak ditemukan.' unless before
    db.execute('DELETE FROM competencies WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'competency', entity_id: id.to_i,
              summary: "Hapus kompetensi #{before['code']}", before: before)
    { 'ok' => true }
  end

  def self.list_position_standards(db, position_id: nil, q: nil)
    where = ['pos.is_active = 1']
    params = []
    if position_id && position_id.to_i > 0
      where << 'pc.position_id = ?'
      params << position_id.to_i
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(pos.code) LIKE ? OR lower(pos.title) LIKE ? OR lower(c.code) LIKE ? OR lower(c.name) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like, like)
    end

    db.query(<<~SQL, params)
      SELECT pc.*,
             pos.code AS position_code, pos.title AS position_title, pos.position_level,
             c.code AS competency_code, c.name AS competency_name, c.comp_group,
             ou.short_name AS org_unit_short
      FROM position_competencies pc
      JOIN positions pos ON pos.id = pc.position_id
      JOIN competencies c ON c.id = pc.competency_id
      LEFT JOIN org_units ou ON ou.id = pos.org_unit_id
      WHERE #{where.join(' AND ')}
      ORDER BY pos.position_level, pos.code, c.sort_order
    SQL
  end

  def self.upsert_position_standard(db, data, actor:)
    pid = data['position_id'].to_i
    cid = data['competency_id'].to_i
    lvl = (data['target_level'] || 3).to_i
    raise ArgumentError, 'position_id dan competency_id wajib diisi.' if pid <= 0 || cid <= 0
    raise ArgumentError, 'target_level harus 1..5.' unless (1..5).cover?(lvl)

    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    mand = data.key?('is_mandatory') ? (truthy?(data['is_mandatory']) ? 1 : 0) : 1
    existing = db.query_one('SELECT * FROM position_competencies WHERE position_id = ? AND competency_id = ?', [pid, cid])

    if existing
      db.update('position_competencies', existing['id'], {
        target_level: lvl, is_mandatory: mand, notes: blank_str(data['notes']),
        updated_by: actor ? actor['username'] : 'system', updated_at: now_s
      })
      db.query_one('SELECT * FROM position_competencies WHERE id = ?', [existing['id']])
    else
      id = db.insert('position_competencies', {
        position_id: pid, competency_id: cid, target_level: lvl, is_mandatory: mand,
        notes: blank_str(data['notes']), updated_by: actor ? actor['username'] : 'system', updated_at: now_s
      })
      db.query_one('SELECT * FROM position_competencies WHERE id = ?', [id])
    end
  end

  def self.apply_standard_bulk(db, data, actor:)
    cid = data['competency_id'].to_i
    lvl = (data['target_level'] || 3).to_i
    match_type = (data['match_type'] || 'CODE_GLOB').to_s.strip.upcase
    match_val = data['match_value'].to_s.strip
    raise ArgumentError, 'competency_id, target_level (1-5), dan match_value wajib diisi.' if cid <= 0 || match_val.empty? || !(1..5).cover?(lvl)

    positions = db.query('SELECT id, code, title, position_level FROM positions WHERE is_active = 1')
    matched = positions.select do |p|
      if match_type == 'LEVEL'
        match_val.split(',').map { |x| x.strip.upcase }.include?(p['position_level'].to_s.upcase)
      else
        regex_str = '\A' + Regexp.escape(match_val).gsub('\*', '.*').gsub('%', '.*') + '\z'
        Regexp.new(regex_str, Regexp::IGNORECASE).match?(p['code'].to_s)
      end
    end

    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    mand = data.key?('is_mandatory') ? (truthy?(data['is_mandatory']) ? 1 : 0) : 1
    uname = actor ? actor['username'] : 'system'

    stmts = ['BEGIN TRANSACTION;']
    matched.each do |p|
      stmts << "INSERT INTO position_competencies (position_id, competency_id, target_level, is_mandatory, updated_by, updated_at) " \
               "VALUES (#{p['id'].to_i}, #{cid}, #{lvl}, #{mand}, #{db.sql_val(uname)}, #{db.sql_val(now_s)}) " \
               "ON CONFLICT(position_id, competency_id) DO UPDATE SET target_level = #{lvl}, is_mandatory = #{mand}, updated_by = #{db.sql_val(uname)}, updated_at = #{db.sql_val(now_s)};"
    end
    stmts << 'COMMIT;'
    db.exec_script(stmts.join("\n")) if matched.any?

    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'position_competency',
              summary: "Terapkan standar kompetensi (#{match_type}: #{match_val}) ke #{matched.size} posisi")
    { 'matched_positions' => matched.size }
  end

  def self.delete_position_standard(db, id, actor:)
    db.execute('DELETE FROM position_competencies WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'position_competency', entity_id: id.to_i, summary: "Hapus standar kompetensi ##{id}")
    { 'ok' => true }
  end

  # Import Competency Standards (CSV/XLSX)
  def self.preview_standards_import(db, parsed)
    pos_by_code = db.query('SELECT id, code FROM positions WHERE is_active = 1').each_with_object({}) { |p, h| h[p['code'].upcase] = p['id'].to_i }
    comp_by_code = db.query('SELECT id, code FROM competencies WHERE is_active = 1').each_with_object({}) { |c, h| h[c['code'].upcase] = c['id'].to_i }
    existing = db.query('SELECT position_id, competency_id FROM position_competencies').each_with_object({}) { |x, h| h[[x['position_id'].to_i, x['competency_id'].to_i]] = true }

    preview = []
    valid_count = 0
    error_count = 0

    (parsed['rows'] || []).each do |r|
      pcode = (r['position_code'] || r['kode_posisi'] || '').strip.upcase
      ccode = (r['competency_code'] || r['kode_kompetensi'] || '').strip.upcase
      lvl = (r['target_level'] || 3).to_i
      mand = r['is_mandatory'].to_s.strip.empty? ? 1 : (truthy?(r['is_mandatory']) ? 1 : 0)

      errors = []
      errors << "position_code '#{pcode}' tidak ditemukan" unless pos_by_code[pcode]
      errors << "competency_code '#{ccode}' tidak ditemukan" unless comp_by_code[ccode]
      errors << 'target_level harus 1-5' unless (1..5).cover?(lvl)

      action = errors.empty? ? (existing[[pos_by_code[pcode], comp_by_code[ccode]]] ? 'UPDATE' : 'CREATE') : 'ERROR'
      errors.empty? ? valid_count += 1 : error_count += 1

      preview << {
        'row' => r['_row'], 'position_code' => pcode, 'competency_code' => ccode,
        'target_level' => lvl, 'is_mandatory' => mand, 'notes' => r['notes'].to_s.strip,
        'action' => action, 'errors' => errors
      }
    end
    { 'total_rows' => preview.size, 'valid_count' => valid_count, 'error_count' => error_count, 'preview' => preview }
  end

  def self.commit_standards_import(db, parsed, actor:)
    prev = preview_standards_import(db, parsed)
    pos_by_code = db.query('SELECT id, code FROM positions WHERE is_active = 1').each_with_object({}) { |p, h| h[p['code'].upcase] = p['id'].to_i }
    comp_by_code = db.query('SELECT id, code FROM competencies WHERE is_active = 1').each_with_object({}) { |c, h| h[c['code'].upcase] = c['id'].to_i }

    created = 0
    updated = 0
    skipped = 0
    prev['preview'].each do |item|
      if item['action'] == 'ERROR'
        skipped += 1
        next
      end
      upsert_position_standard(db, {
        'position_id' => pos_by_code[item['position_code']],
        'competency_id' => comp_by_code[item['competency_code']],
        'target_level' => item['target_level'],
        'is_mandatory' => item['is_mandatory'],
        'notes' => item['notes']
      }, actor: actor)
      item['action'] == 'CREATE' ? created += 1 : updated += 1
    end
    { 'created' => created, 'updated' => updated, 'skipped' => skipped, 'total' => prev['total_rows'] }
  end

  # --- 2. Assessment Kompetensi & 9-Box Talent Matrix ---

  def self.list_assessments(db, user: nil, fiscal_year: 2026, region: nil, mitra: nil, company: nil, district: nil, q: nil)
    fy = fiscal_year.to_i
    where = ['ca.fiscal_year = ?']
    params = [fy]

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    { 'region' => region, 'mitra' => mitra, 'company' => company, 'district' => district }.each do |k, v|
      next if v.nil? || v.to_s.strip.empty?
      where << "l.#{k} = ?"
      params << v.to_s.strip
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(e.emp_no) LIKE ? OR lower(e.full_name) LIKE ? OR lower(COALESCE(pos.title, \'\')) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like)
    end

    rows = db.query(<<~SQL, params)
      SELECT ca.*,
             e.emp_no, e.full_name, e.grade,
             pos.code AS position_code, pos.title AS position_title, pos.position_level,
             ou.short_name AS org_unit_short,
             l.region, l.district,
             (SELECT COUNT(*) FROM assessment_scores s WHERE s.assessment_id = ca.id) AS comp_count,
             (SELECT COUNT(*) FROM assessment_scores s WHERE s.assessment_id = ca.id AND s.gap < 0) AS gap_count
      FROM competency_assessments ca
      JOIN employees e ON e.id = ca.employee_id
      LEFT JOIN positions pos ON pos.id = ca.position_id
      LEFT JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN locations l ON l.id = COALESCE(pos.location_id, e.base_location_id)
      WHERE #{where.join(' AND ')}
      ORDER BY ca.competency_fit_pct DESC, e.full_name
    SQL

    nine_box_counts = rows.group_by { |r| r['nine_box'] || 'Need Development' }.transform_values(&:size)
    avg_fit = rows.empty? ? 0.0 : (rows.sum { |r| r['competency_fit_pct'].to_f } / rows.size).round(1)

    {
      'fiscal_year' => fy,
      'totals' => {
        'assessed_count' => rows.size,
        'avg_fit_pct' => avg_fit,
        'ready_fit_count' => rows.count { |r| r['competency_fit_pct'].to_f >= 90.0 },
        'with_gap_count' => rows.count { |r| r['gap_count'].to_i > 0 }
      },
      'nine_box_counts' => nine_box_counts,
      'items' => rows
    }
  end

  def self.get_assessment(db, id)
    ca = db.query_one(<<~SQL, [id.to_i])
      SELECT ca.*, e.emp_no, e.full_name, e.grade,
             pos.code AS position_code, pos.title AS position_title
      FROM competency_assessments ca
      JOIN employees e ON e.id = ca.employee_id
      LEFT JOIN positions pos ON pos.id = ca.position_id
      WHERE ca.id = ?
    SQL
    raise ArgumentError, 'Assessment tidak ditemukan.' unless ca
    scores = db.query(<<~SQL, [id.to_i])
      SELECT s.*, c.code AS competency_code, c.name AS competency_name, c.comp_group
      FROM assessment_scores s
      JOIN competencies c ON c.id = s.competency_id
      WHERE s.assessment_id = ?
      ORDER BY s.gap ASC, c.sort_order
    SQL
    gap_cids = scores.select { |s| s['gap'].to_i < 0 }.map { |s| s['competency_id'].to_i }
    recs = if gap_cids.empty?
             []
           else
             db.query("SELECT tp.*, c.name AS competency_name FROM training_programs tp LEFT JOIN competencies c ON c.id = tp.competency_id WHERE tp.is_active = 1 AND tp.competency_id IN (#{gap_cids.join(',')})")
           end
    ca['scores'] = scores
    ca['recommended_programs'] = recs
    ca
  end

  def self.upsert_assessment(db, data, actor:)
    emp_id = data['employee_id'].to_i
    fy = (data['fiscal_year'] || 2026).to_i
    period = (data['period_key'] || 'FY').to_s.strip.upcase
    raise ArgumentError, 'employee_id wajib diisi.' if emp_id <= 0

    emp = db.query_one(<<~SQL, [emp_id])
      SELECT e.*, a.position_id AS cur_pos_id
      FROM employees e
      LEFT JOIN assignments a ON a.employee_id = e.id AND a.is_current = 1 AND a.assignment_type = 'PRIMARY'
      WHERE e.id = ?
    SQL
    raise ArgumentError, 'Karyawan tidak ditemukan.' unless emp
    pos_id = blank_int(data['position_id']) || emp['cur_pos_id']

    # Build expected target levels from position_competencies
    std_map = if pos_id
                db.query('SELECT competency_id, target_level FROM position_competencies WHERE position_id = ?', [pos_id])
                  .each_with_object({}) { |r, h| h[r['competency_id'].to_i] = r['target_level'].to_i }
              else
                {}
              end

    scores_in = data['scores'].is_a?(Array) ? data['scores'] : []
    raise ArgumentError, 'Minimal 1 skor kompetensi wajib diisi.' if scores_in.empty?

    norm_scores = scores_in.map do |s|
      cid = (s['competency_id'] || s[:competency_id]).to_i
      act = (s['actual_level'] || s[:actual_level] || 1).to_i
      raise ArgumentError, 'actual_level harus 1..5.' unless (1..5).cover?(act)
      tgt = (s['target_level'] || s[:target_level] || std_map[cid] || 3).to_i
      tgt = [[tgt, 1].max, 5].min
      {
        competency_id: cid,
        target_level: tgt,
        actual_level: act,
        gap: act - tgt,
        notes: blank_str(s['notes'] || s[:notes])
      }
    end

    sum_tgt = norm_scores.sum { |x| x[:target_level] }.to_f
    sum_cap = norm_scores.sum { |x| [x[:actual_level], x[:target_level]].min }.to_f
    fit_pct = sum_tgt > 0 ? ((sum_cap / sum_tgt) * 100.0).round(1) : 0.0
    kpi_pct = data['kpi_score_pct'].to_s.strip.empty? ? position_kpi_score(db, pos_id, fiscal_year: fy) : data['kpi_score_pct'].to_f
    nine_box = compute_nine_box(fit_pct, kpi_pct)
    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')

    existing = db.query_one('SELECT * FROM competency_assessments WHERE employee_id = ? AND fiscal_year = ? AND period_key = ?', [emp_id, fy, period])
    fields = {
      employee_id: emp_id,
      position_id: pos_id,
      fiscal_year: fy,
      period_key: period,
      assessor_name: blank_str(data['assessor_name']) || (actor ? actor['full_name'] : 'System'),
      assessed_date: blank_str(data['assessed_date']) || Time.now.strftime('%Y-%m-%d'),
      competency_fit_pct: fit_pct,
      kpi_score_pct: kpi_pct,
      nine_box: nine_box,
      notes: blank_str(data['notes']),
      updated_at: now_s
    }

    if existing
      aid = existing['id'].to_i
      db.update('competency_assessments', aid, fields)
      db.execute('DELETE FROM assessment_scores WHERE assessment_id = ?', [aid])
    else
      fields[:created_by] = actor ? actor['username'] : 'system'
      aid = db.insert('competency_assessments', fields)
    end

    norm_scores.each do |sc|
      db.insert('assessment_scores', sc.merge(assessment_id: aid))
    end

    Audit.log(db, actor: actor, action: existing ? 'UPDATE' : 'CREATE', entity_type: 'competency_assessment', entity_id: aid,
              summary: "Assessment #{emp['emp_no']} (#{fy}/#{period}): Fit #{fit_pct}%, #{nine_box}")
    get_assessment(db, aid)
  end

  # Import Assessments (CSV/XLSX: emp_no, competency_code, actual_level, target_level, fiscal_year, period_key, assessor_name)
  def self.preview_assessment_import(db, parsed, fiscal_year: 2026)
    fy = fiscal_year.to_i
    emp_by_no = db.query('SELECT id, emp_no, full_name FROM employees WHERE is_active = 1').each_with_object({}) { |e, h| h[e['emp_no'].upcase] = e }
    comp_by_code = db.query('SELECT id, code, name FROM competencies WHERE is_active = 1').each_with_object({}) { |c, h| h[c['code'].upcase] = c }

    preview = []
    valid_count = 0
    error_count = 0
    (parsed['rows'] || []).each do |r|
      eno = (r['emp_no'] || r['nip'] || '').strip.upcase
      ccode = (r['competency_code'] || r['kode_kompetensi'] || '').strip.upcase
      act = (r['actual_level'] || 0).to_i
      tgt = r['target_level'].to_s.strip.empty? ? nil : r['target_level'].to_i
      per = (r['period_key'] || 'FY').strip.upcase

      errors = []
      errors << "emp_no '#{eno}' tidak ditemukan" unless emp_by_no[eno]
      errors << "competency_code '#{ccode}' tidak ditemukan" unless comp_by_code[ccode]
      errors << 'actual_level harus 1-5' unless (1..5).cover?(act)
      errors << 'target_level harus 1-5' if tgt && !(1..5).cover?(tgt)

      action = errors.empty? ? 'UPSERT' : 'ERROR'
      errors.empty? ? valid_count += 1 : error_count += 1
      preview << {
        'row' => r['_row'], 'emp_no' => eno, 'full_name' => emp_by_no[eno]&.dig('full_name') || '',
        'competency_code' => ccode, 'actual_level' => act, 'target_level' => tgt,
        'period_key' => per, 'assessor_name' => r['assessor_name'].to_s.strip,
        'action' => action, 'errors' => errors
      }
    end
    { 'fiscal_year' => fy, 'total_rows' => preview.size, 'valid_count' => valid_count, 'error_count' => error_count, 'preview' => preview }
  end

  def self.commit_assessment_import(db, parsed, fiscal_year: 2026, actor:)
    fy = fiscal_year.to_i
    prev = preview_assessment_import(db, parsed, fiscal_year: fy)
    emp_by_no = db.query('SELECT id, emp_no FROM employees WHERE is_active = 1').each_with_object({}) { |e, h| h[e['emp_no'].upcase] = e['id'].to_i }
    comp_by_code = db.query('SELECT id, code FROM competencies WHERE is_active = 1').each_with_object({}) { |c, h| h[c['code'].upcase] = c['id'].to_i }

    valid_rows = prev['preview'].select { |x| x['action'] != 'ERROR' }
    skipped = prev['preview'].count { |x| x['action'] == 'ERROR' }

    grouped = valid_rows.group_by { |r| [r['emp_no'], r['period_key']] }
    grouped.each do |(eno, per), arr|
      scores = arr.map do |x|
        { 'competency_id' => comp_by_code[x['competency_code']], 'actual_level' => x['actual_level'], 'target_level' => x['target_level'] }
      end
      upsert_assessment(db, {
        'employee_id' => emp_by_no[eno],
        'fiscal_year' => fy,
        'period_key' => per,
        'assessor_name' => arr.first['assessor_name'],
        'scores' => scores
      }, actor: actor)
    end
    { 'assessments_saved' => grouped.size, 'rows_imported' => valid_rows.size, 'skipped' => skipped }
  end

  def self.export_gap_csv(db, user: nil, fiscal_year: 2026)
    data = list_assessments(db, user: user, fiscal_year: fiscal_year)
    CSV.generate do |csv|
      csv << %w[emp_no full_name grade position_code position_title region district fiscal_year period_key competency_fit_pct kpi_score_pct nine_box gap_count]
      (data['items'] || []).each do |r|
        csv << [
          r['emp_no'], r['full_name'], r['grade'], r['position_code'], r['position_title'],
          r['region'], r['district'], r['fiscal_year'], r['period_key'],
          r['competency_fit_pct'], r['kpi_score_pct'], r['nine_box'], r['gap_count']
        ]
      end
    end
  end

  # --- 3. Training Programs & Employee IDP ---

  def self.list_programs(db, include_inactive: false)
    where = include_inactive ? '' : 'WHERE tp.is_active = 1'
    db.query(<<~SQL)
      SELECT tp.*, c.code AS competency_code, c.name AS competency_name
      FROM training_programs tp
      LEFT JOIN competencies c ON c.id = tp.competency_id
      #{where}
      ORDER BY tp.code
    SQL
  end

  def self.save_program(db, id, data, actor:)
    code = data['code'].to_s.strip.upcase
    name = data['name'].to_s.strip
    meth = (data['delivery_method'] || 'IN_CLASS').to_s.strip.upcase
    raise ArgumentError, 'Kode dan nama program training wajib diisi.' if code.empty? || name.empty?
    raise ArgumentError, "delivery_method tidak valid: #{meth}" unless DELIVERY_METHODS.include?(meth)

    fields = {
      code: code, name: name,
      competency_id: blank_int(data['competency_id']),
      delivery_method: meth,
      duration_hours: [(data['duration_hours'] || 16).to_i, 1].max,
      provider: blank_str(data['provider']),
      estimated_cost: (data['estimated_cost'] || 0).to_f.round(0),
      is_active: data.key?('is_active') ? (truthy?(data['is_active']) ? 1 : 0) : 1,
      notes: blank_str(data['notes']),
      updated_by: actor ? actor['username'] : 'system',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }
    if id && id.to_i > 0
      db.update('training_programs', id.to_i, fields)
      db.query_one('SELECT * FROM training_programs WHERE id = ?', [id.to_i])
    else
      pid = db.insert('training_programs', fields)
      db.query_one('SELECT * FROM training_programs WHERE id = ?', [pid])
    end
  end

  def self.list_trainings(db, user: nil, fiscal_year: 2026, status: nil, employee_id: nil, q: nil)
    fy = fiscal_year.to_i
    where = ['et.fiscal_year = ?']
    params = [fy]

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    if status && !status.to_s.strip.empty?
      where << 'et.status = ?'
      params << status.to_s.strip.upcase
    end
    if employee_id && employee_id.to_i > 0
      where << 'et.employee_id = ?'
      params << employee_id.to_i
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(e.emp_no) LIKE ? OR lower(e.full_name) LIKE ? OR lower(et.title) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like)
    end

    db.query(<<~SQL, params)
      SELECT et.*,
             e.emp_no, e.full_name, e.grade,
             pos.title AS position_title,
             l.region, l.district,
             c.code AS competency_code, c.name AS competency_name,
             tp.code AS program_code,
             b.code AS budget_code
      FROM employee_trainings et
      JOIN employees e ON e.id = et.employee_id
      LEFT JOIN assignments a ON a.employee_id = e.id AND a.is_current = 1 AND a.assignment_type = 'PRIMARY'
      LEFT JOIN positions pos ON pos.id = a.position_id
      LEFT JOIN locations l ON l.id = COALESCE(a.location_id, e.base_location_id)
      LEFT JOIN competencies c ON c.id = et.competency_id
      LEFT JOIN training_programs tp ON tp.id = et.program_id
      LEFT JOIN budget_lines b ON b.id = et.budget_line_id
      WHERE #{where.join(' AND ')}
      ORDER BY et.id DESC
    SQL
  end

  def self.create_training(db, data, actor:)
    emp_id = data['employee_id'].to_i
    prog_id = blank_int(data['program_id'])
    prog = prog_id ? db.query_one('SELECT * FROM training_programs WHERE id = ?', [prog_id]) : nil
    title = data['title'].to_s.strip
    title = prog['name'] if title.empty? && prog
    raise ArgumentError, 'employee_id dan judul training wajib diisi.' if emp_id <= 0 || title.empty?

    st = (data['status'] || 'DRAFT').to_s.strip.upcase
    id = db.insert('employee_trainings', {
      employee_id: emp_id,
      program_id: prog_id,
      competency_id: blank_int(data['competency_id']) || prog&.dig('competency_id'),
      fiscal_year: (data['fiscal_year'] || 2026).to_i,
      title: title,
      delivery_method: (data['delivery_method'] || prog&.dig('delivery_method') || 'IN_CLASS').to_s.upcase,
      target_date: blank_str(data['target_date']),
      completed_date: blank_str(data['completed_date']),
      estimated_cost: (data['estimated_cost'].to_s.strip.empty? ? (prog&.dig('estimated_cost') || 0) : data['estimated_cost']).to_f.round(0),
      actual_cost: (data['actual_cost'] || 0).to_f.round(0),
      budget_line_id: blank_int(data['budget_line_id']),
      post_test_score: data['post_test_score'].to_s.strip.empty? ? nil : data['post_test_score'].to_f,
      certificate_no: blank_str(data['certificate_no']),
      valid_until: blank_str(data['valid_until']),
      status: st,
      notes: blank_str(data['notes']),
      created_by: actor ? actor['username'] : 'system'
    })
    row = db.query_one('SELECT * FROM employee_trainings WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'employee_training', entity_id: id,
              summary: "Buat IDP/Training: #{title}")
    row
  end

  def self.update_training(db, id, data, actor:)
    before = db.query_one('SELECT * FROM employee_trainings WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Data training tidak ditemukan.' unless before

    updates = { updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S') }
    %w[title delivery_method target_date completed_date certificate_no valid_until notes].each do |f|
      updates[f.to_sym] = blank_str(data[f]) if data.key?(f)
    end
    updates[:estimated_cost] = data['estimated_cost'].to_f.round(0) if data.key?('estimated_cost')
    updates[:actual_cost] = data['actual_cost'].to_f.round(0) if data.key?('actual_cost')
    updates[:post_test_score] = data['post_test_score'].to_s.strip.empty? ? nil : data['post_test_score'].to_f if data.key?('post_test_score')
    updates[:status] = data['status'].to_s.strip.upcase if data.key?('status')

    db.update('employee_trainings', id.to_i, updates)
    after = db.query_one('SELECT * FROM employee_trainings WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'employee_training', entity_id: id.to_i,
              summary: "Update training #{after['title']} (#{after['status']})", before: before, after: after)
    after
  end

  def self.submit_training_approval(db, id, actor:, comment: nil)
    tr = db.query_one(<<~SQL, [id.to_i])
      SELECT et.*, e.emp_no, e.full_name, a.position_id, COALESCE(a.location_id, e.base_location_id) AS loc_id
      FROM employee_trainings et
      JOIN employees e ON e.id = et.employee_id
      LEFT JOIN assignments a ON a.employee_id = e.id AND a.is_current = 1 AND a.assignment_type = 'PRIMARY'
      WHERE et.id = ?
    SQL
    raise ArgumentError, 'Data training tidak ditemukan.' unless tr
    raise ArgumentError, "Training berstatus #{tr['status']} tidak bisa diajukan." unless %w[DRAFT REVISION REJECTED].include?(tr['status'])

    ap = Workflow.submit_request(
      db,
      doc_type: 'TRAINING_PLAN',
      entity_type: 'employee_training',
      entity_id: tr['id'],
      title: "Usulan Training/IDP: #{tr['full_name']} — #{tr['title']}",
      summary: "Metode: #{tr['delivery_method']} | Estimasi Biaya: Rp #{tr['estimated_cost'].to_i} | Target: #{tr['target_date'] || '-'}",
      amount: tr['estimated_cost'].to_f,
      position_id: tr['position_id'],
      location_id: tr['loc_id'],
      actor: actor,
      comment: comment
    )
    { 'training' => db.query_one('SELECT * FROM employee_trainings WHERE id = ?', [tr['id']]), 'approval' => ap }
  end

  def self.preview_training_import(db, parsed, fiscal_year: 2026)
    fy = fiscal_year.to_i
    emp_by_no = db.query('SELECT id, emp_no, full_name FROM employees WHERE is_active = 1').each_with_object({}) { |e, h| h[e['emp_no'].upcase] = e }
    prog_by_code = db.query('SELECT id, code, name FROM training_programs WHERE is_active = 1').each_with_object({}) { |p, h| h[p['code'].upcase] = p }
    comp_by_code = db.query('SELECT id, code FROM competencies WHERE is_active = 1').each_with_object({}) { |c, h| h[c['code'].upcase] = c['id'].to_i }

    preview = []
    valid_count = 0
    error_count = 0
    (parsed['rows'] || []).each do |r|
      eno = (r['emp_no'] || r['nip'] || '').strip.upcase
      pcode = (r['program_code'] || '').strip.upcase
      ccode = (r['competency_code'] || '').strip.upcase
      title = (r['title'] || prog_by_code[pcode]&.dig('name') || '').strip
      st = (r['status'] || 'COMPLETED').strip.upcase

      errors = []
      errors << "emp_no '#{eno}' tidak ditemukan" unless emp_by_no[eno]
      errors << 'title/program_code kosong' if title.empty?
      errors << "program_code '#{pcode}' tidak ditemukan" if !pcode.empty? && !prog_by_code[pcode]
      errors << "competency_code '#{ccode}' tidak ditemukan" if !ccode.empty? && !comp_by_code[ccode]

      action = errors.empty? ? 'CREATE' : 'ERROR'
      errors.empty? ? valid_count += 1 : error_count += 1
      preview << {
        'row' => r['_row'], 'emp_no' => eno, 'program_code' => pcode, 'competency_code' => ccode,
        'title' => title, 'delivery_method' => (r['delivery_method'] || 'IN_CLASS').strip.upcase,
        'completed_date' => r['completed_date'].to_s.strip, 'actual_cost' => (r['actual_cost'] || 0).to_f.round(0),
        'post_test_score' => r['post_test_score'].to_s.strip, 'certificate_no' => r['certificate_no'].to_s.strip,
        'valid_until' => r['valid_until'].to_s.strip, 'status' => st,
        'action' => action, 'errors' => errors
      }
    end
    { 'fiscal_year' => fy, 'total_rows' => preview.size, 'valid_count' => valid_count, 'error_count' => error_count, 'preview' => preview }
  end

  def self.commit_training_import(db, parsed, fiscal_year: 2026, actor:)
    fy = fiscal_year.to_i
    prev = preview_training_import(db, parsed, fiscal_year: fy)
    emp_by_no = db.query('SELECT id, emp_no FROM employees WHERE is_active = 1').each_with_object({}) { |e, h| h[e['emp_no'].upcase] = e['id'].to_i }
    prog_by_code = db.query('SELECT id, code FROM training_programs WHERE is_active = 1').each_with_object({}) { |p, h| h[p['code'].upcase] = p['id'].to_i }
    comp_by_code = db.query('SELECT id, code FROM competencies WHERE is_active = 1').each_with_object({}) { |c, h| h[c['code'].upcase] = c['id'].to_i }

    created = 0
    skipped = 0
    prev['preview'].each do |item|
      if item['action'] == 'ERROR'
        skipped += 1
        next
      end
      create_training(db, {
        'employee_id' => emp_by_no[item['emp_no']],
        'program_id' => item['program_code'].empty? ? nil : prog_by_code[item['program_code']],
        'competency_id' => item['competency_code'].empty? ? nil : comp_by_code[item['competency_code']],
        'fiscal_year' => fy,
        'title' => item['title'],
        'delivery_method' => item['delivery_method'],
        'completed_date' => item['completed_date'],
        'actual_cost' => item['actual_cost'],
        'post_test_score' => item['post_test_score'],
        'certificate_no' => item['certificate_no'],
        'valid_until' => item['valid_until'],
        'status' => item['status']
      }, actor: actor)
      created += 1
    end
    { 'created' => created, 'skipped' => skipped, 'total' => prev['total_rows'] }
  end

  # --- 4. Succession Planning ---

  def self.list_succession(db, fiscal_year: 2026)
    fy = fiscal_year.to_i
    # Critical positions + any position that has succession plans
    positions = db.query(<<~SQL)
      SELECT pos.id, pos.code, pos.title, pos.position_level, pos.grade_min, pos.grade_max, pos.is_critical,
             ou.name AS org_unit_name, ou.short_name AS org_unit_short,
             l.region, l.district,
             (SELECT e.full_name || ' (G' || COALESCE(e.grade, '-') || ')'
              FROM assignments a JOIN employees e ON e.id = a.employee_id
              WHERE a.position_id = pos.id AND a.is_current = 1 LIMIT 1) AS incumbent_name
      FROM positions pos
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN locations l ON l.id = pos.location_id
      WHERE pos.is_active = 1 AND (pos.is_critical = 1 OR pos.id IN (SELECT target_position_id FROM succession_plans))
      ORDER BY CASE pos.position_level
                 WHEN 'DIVISION_HEAD' THEN 1 WHEN 'DEPT_HEAD' THEN 2 WHEN 'SUB_DEPT_HEAD' THEN 3
                 WHEN 'SECTION_HEAD' THEN 4 ELSE 5 END, pos.code
    SQL

    plans = db.query(<<~SQL)
      SELECT sp.*,
             e.emp_no, e.full_name AS candidate_name, e.grade AS candidate_grade,
             cur_pos.id AS cur_position_id, cur_pos.title AS cur_position_title,
             ca.competency_fit_pct AS cur_fit_pct, ca.kpi_score_pct, ca.nine_box
      FROM succession_plans sp
      JOIN employees e ON e.id = sp.candidate_employee_id
      LEFT JOIN assignments a ON a.employee_id = e.id AND a.is_current = 1 AND a.assignment_type = 'PRIMARY'
      LEFT JOIN positions cur_pos ON cur_pos.id = a.position_id
      LEFT JOIN competency_assessments ca ON ca.employee_id = e.id AND ca.fiscal_year = #{fy} AND ca.period_key = 'FY'
      ORDER BY sp.priority_rank, sp.id
    SQL

    plans_by_pos = plans.group_by { |p| p['target_position_id'].to_i }

    items = positions.map do |pos|
      cands = plans_by_pos[pos['id'].to_i] || []
      bench = if cands.any? { |c| c['readiness'] == 'READY_NOW' }
                'GREEN'
              elsif cands.any?
                'YELLOW'
              else
                'RED'
              end
      pos['candidates'] = cands
      pos['bench_strength'] = bench
      pos
    end

    {
      'fiscal_year' => fy,
      'totals' => {
        'critical_positions' => items.size,
        'green_bench' => items.count { |p| p['bench_strength'] == 'GREEN' },
        'yellow_bench' => items.count { |p| p['bench_strength'] == 'YELLOW' },
        'red_bench' => items.count { |p| p['bench_strength'] == 'RED' },
        'total_candidates' => plans.size
      },
      'items' => items
    }
  end

  def self.create_succession(db, data, actor:)
    tpos = data['target_position_id'].to_i
    cemp = data['candidate_employee_id'].to_i
    ready = (data['readiness'] || 'READY_1_2Y').to_s.strip.upcase
    risk = (data['flight_risk'] || 'LOW').to_s.strip.upcase
    raise ArgumentError, 'target_position_id dan candidate_employee_id wajib diisi.' if tpos <= 0 || cemp <= 0
    raise ArgumentError, 'readiness tidak valid.' unless READINESS_LEVELS.include?(ready)
    raise ArgumentError, 'flight_risk tidak valid.' unless FLIGHT_RISKS.include?(risk)

    id = db.insert('succession_plans', {
      target_position_id: tpos,
      candidate_employee_id: cemp,
      readiness: ready,
      priority_rank: (data['priority_rank'] || 1).to_i,
      flight_risk: risk,
      development_notes: blank_str(data['development_notes']),
      status: 'DRAFT',
      created_by: actor ? actor['username'] : 'system'
    })
    row = db.query_one('SELECT * FROM succession_plans WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'succession_plan', entity_id: id,
              summary: "Tambah kandidat suksesor posisi ##{tpos} -> karyawan ##{cemp} (#{ready})")
    row
  end

  def self.submit_succession_approval(db, id, actor:, comment: nil)
    sp = db.query_one(<<~SQL, [id.to_i])
      SELECT sp.*, pos.code AS pos_code, pos.title AS pos_title, pos.location_id, e.full_name AS candidate_name
      FROM succession_plans sp
      JOIN positions pos ON pos.id = sp.target_position_id
      JOIN employees e ON e.id = sp.candidate_employee_id
      WHERE sp.id = ?
    SQL
    raise ArgumentError, 'Plan suksesor tidak ditemukan.' unless sp
    raise ArgumentError, "Plan suksesor berstatus #{sp['status']} tidak bisa diajukan." unless %w[DRAFT REVISION REJECTED].include?(sp['status'])

    ap = Workflow.submit_request(
      db,
      doc_type: 'SUCCESSION_PLAN',
      entity_type: 'succession_plan',
      entity_id: sp['id'],
      title: "Plan Suksesor #{sp['pos_code']}: #{sp['candidate_name']} (#{sp['readiness']})",
      summary: "Posisi Target: #{sp['pos_title']} | Kesiapan: #{sp['readiness']} | Flight Risk: #{sp['flight_risk']}",
      position_id: sp['target_position_id'],
      location_id: sp['location_id'],
      actor: actor,
      comment: comment
    )
    { 'succession' => db.query_one('SELECT * FROM succession_plans WHERE id = ?', [sp['id']]), 'approval' => ap }
  end

  def self.delete_succession(db, id, actor:)
    db.execute('DELETE FROM succession_plans WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'succession_plan', entity_id: id.to_i, summary: "Hapus kandidat suksesor ##{id}")
    { 'ok' => true }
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

  def self.truthy?(v)
    v == true || v == 1 || v.to_s.downcase == 'true' || v.to_s == '1'
  end
end
