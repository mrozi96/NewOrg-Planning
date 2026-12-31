# frozen_string_literal: true
require 'json'
require 'csv'
require 'time'
require 'open3'
require_relative 'audit'
require_relative 'auth'
require_relative 'workflow'

module ManningCalc
  ROSTER_FACTORS = {
    '22-8' => 30.0 / 22.0, # ~1.3636
    '11-4' => 15.0 / 11.0, # ~1.3636
    '5-2'  => 7.0 / 5.0    # 1.4000
  }.freeze

  MICRO_MODES = %w[FULL GUIDE_PANCANG].freeze
  METHODS = %w[FIXED RATIO WLA TIERED].freeze
  ROUND_RULES = %w[THRESHOLD CEIL ROUND].freeze
  MATCH_TYPES = %w[CODE_GLOB TITLE_CONTAINS LEVEL].freeze
  DRIVER_KEYS = %w[
    effective_ha gross_ha compartment_count annual_planting_ha annual_harvest_ha
    annual_ops_ha peat_ha tma_points psp_plots district_count
  ].freeze

  # --- Pure Calculation Helpers ---

  def self.classify_district(effective_ha)
    ha = effective_ha.to_f
    if ha > 20_000
      'A'
    elsif ha >= 10_000
      'B'
    else
      'C'
    end
  end

  def self.roster_factor_for(roster_system)
    ROSTER_FACTORS[roster_system.to_s] || 1.0
  end

  def self.round_fte(fte, rule: 'THRESHOLD', threshold: 0.3, min_hc: 1, max_hc: nil)
    val = fte.to_f
    hc = if val <= 0
           0
         else
           case rule.to_s.upcase
           when 'CEIL'
             val.ceil
           when 'ROUND'
             val.round
           else # THRESHOLD
             base = val.floor
             frac = (val - base).round(6)
             frac >= threshold.to_f ? base + 1 : base
           end
         end
    hc = [hc, min_hc.to_i].max
    hc = [hc, max_hc.to_i].min if max_hc && !max_hc.to_s.empty? && max_hc.to_i > 0
    hc
  end

  def self.norm_matches?(norm, pos)
    val = norm['match_value'].to_s.strip
    return false if val.empty?
    case norm['match_type']
    when 'CODE_GLOB'
      regex_str = '\A' + Regexp.escape(val).gsub('\*', '.*').gsub('%', '.*') + '\z'
      Regexp.new(regex_str, Regexp::IGNORECASE).match?(pos['position_code'].to_s)
    when 'TITLE_CONTAINS'
      title = pos['position_title'].to_s.downcase
      val.split(',').any? { |kw| !kw.strip.empty? && title.include?(kw.strip.downcase) }
    when 'LEVEL'
      lvls = val.split(',').map { |x| x.strip.upcase }
      lvls.include?(pos['position_level'].to_s.upcase)
    else
      false
    end
  end

  # --- Location Drivers & Mandah Sites ---

  def self.list_drivers(db, user: nil, fiscal_year: 2026, region: nil, mitra: nil, company: nil, district: nil, q: nil)
    fy = fiscal_year.to_i
    where = ["l.is_active = 1", "l.is_hq = 0", "l.mitra != 'Regional Office'", "l.district != '-'"]
    params = []

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    { 'region' => region, 'mitra' => mitra, 'company' => company, 'district' => district }.each do |k, v|
      next if v.nil? || v.to_s.strip.empty?
      where << "l.#{k} = ?"
      params << v.to_s.strip
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(l.code) LIKE ? OR lower(l.district) LIKE ? OR lower(l.company) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like)
    end

    rows = db.query(<<~SQL, params)
      SELECT l.id AS location_id, l.code AS location_code, l.region, l.mitra, l.company, l.district,
             d.id AS driver_id, COALESCE(d.fiscal_year, #{fy}) AS fiscal_year,
             COALESCE(d.gross_ha, 0) AS gross_ha,
             COALESCE(d.effective_ha, 0) AS effective_ha,
             COALESCE(d.compartment_count, 0) AS compartment_count,
             COALESCE(d.annual_planting_ha, 0) AS annual_planting_ha,
             COALESCE(d.annual_harvest_ha, 0) AS annual_harvest_ha,
             COALESCE(d.peat_ha, 0) AS peat_ha,
             COALESCE(d.tma_points, 0) AS tma_points,
             COALESCE(d.psp_plots, 0) AS psp_plots,
             COALESCE(d.district_class, 'C') AS district_class,
             COALESCE(d.roster_system, '22-8') AS roster_system,
             COALESCE(d.microplanning_mode, 'FULL') AS microplanning_mode,
             COALESCE(d.mandah_camp_count, 0) AS mandah_camp_count,
             COALESCE(d.mandah_distance_km, 0) AS mandah_distance_km,
             COALESCE(d.mandah_surveyor_per_camp, 1.0) AS mandah_surveyor_per_camp,
             d.notes, d.updated_at
      FROM locations l
      LEFT JOIN location_drivers d ON d.location_id = l.id AND d.fiscal_year = #{fy}
      WHERE #{where.join(' AND ')}
      ORDER BY l.region, l.company, l.district
    SQL

    sites_by_loc = db.query(
      'SELECT * FROM location_mandah_sites WHERE fiscal_year = ? ORDER BY id',
      [fy]
    ).group_by { |s| s['location_id'].to_i }

    rows.each do |r|
      sites = sites_by_loc[r['location_id'].to_i] || []
      r['mandah_sites'] = sites
      r['annual_ops_ha'] = (r['annual_planting_ha'].to_f + r['annual_harvest_ha'].to_f).round(1)
      r['effective_mandah_hc'] = sites.any? ? sites.sum { |s| s['surveyor_hc'].to_f }.round(2) : (r['mandah_camp_count'].to_i * r['mandah_surveyor_per_camp'].to_f).round(2)
    end
    rows
  end

  def self.upsert_driver(db, data, actor:)
    loc_id = data['location_id'].to_i
    raise ArgumentError, 'location_id wajib diisi.' if loc_id <= 0
    loc = db.query_one('SELECT * FROM locations WHERE id = ?', [loc_id])
    raise ArgumentError, 'Lokasi tidak ditemukan.' unless loc

    fy = (data['fiscal_year'] || 2026).to_i
    roster = (data['roster_system'] || '22-8').to_s.strip
    raise ArgumentError, "roster_system harus salah satu: #{ROSTER_FACTORS.keys.join(', ')}" unless ROSTER_FACTORS.key?(roster)
    micro = (data['microplanning_mode'] || 'FULL').to_s.strip.upcase
    raise ArgumentError, "microplanning_mode harus FULL atau GUIDE_PANCANG." unless MICRO_MODES.include?(micro)

    eff_ha = data['effective_ha'].to_f
    fields = {
      location_id: loc_id,
      fiscal_year: fy,
      gross_ha: data['gross_ha'].to_f,
      effective_ha: eff_ha,
      compartment_count: data['compartment_count'].to_i,
      annual_planting_ha: data['annual_planting_ha'].to_f,
      annual_harvest_ha: data['annual_harvest_ha'].to_f,
      peat_ha: data['peat_ha'].to_f,
      tma_points: data['tma_points'].to_i,
      psp_plots: data['psp_plots'].to_i,
      district_class: classify_district(eff_ha),
      roster_system: roster,
      microplanning_mode: micro,
      mandah_camp_count: [data['mandah_camp_count'].to_i, 0].max,
      mandah_distance_km: [data['mandah_distance_km'].to_f, 0.0].max,
      mandah_surveyor_per_camp: data['mandah_surveyor_per_camp'].to_s.strip.empty? ? 1.0 : [data['mandah_surveyor_per_camp'].to_f, 0.0].max,
      notes: blank_str(data['notes']),
      updated_by: actor ? actor['username'] : 'system',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }

    existing = db.query_one('SELECT * FROM location_drivers WHERE location_id = ? AND fiscal_year = ?', [loc_id, fy])
    if existing
      db.update('location_drivers', existing['id'], fields)
      after = db.query_one('SELECT * FROM location_drivers WHERE id = ?', [existing['id']])
      Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'location_driver', entity_id: existing['id'],
                summary: "Update driver #{loc['code']} FY#{fy} (Eff #{eff_ha.round(0)} Ha, #{roster}, #{micro})",
                before: existing, after: after)
      after
    else
      id = db.insert('location_drivers', fields)
      after = db.query_one('SELECT * FROM location_drivers WHERE id = ?', [id])
      Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'location_driver', entity_id: id,
                summary: "Set driver #{loc['code']} FY#{fy} (Eff #{eff_ha.round(0)} Ha, #{roster}, #{micro})", after: after)
      after
    end
  end

  def self.save_mandah_site(db, data, actor:)
    loc_id = data['location_id'].to_i
    fy = (data['fiscal_year'] || 2026).to_i
    site_name = data['site_name'].to_s.strip
    raise ArgumentError, 'location_id dan site_name wajib diisi.' if loc_id <= 0 || site_name.empty?

    fields = {
      location_id: loc_id,
      fiscal_year: fy,
      site_name: site_name,
      distance_km: [data['distance_km'].to_f, 0.0].max,
      surveyor_hc: data['surveyor_hc'].to_s.strip.empty? ? 1.0 : [data['surveyor_hc'].to_f, 0.0].max,
      notes: blank_str(data['notes']),
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }
    if data['id'].to_i > 0
      db.update('location_mandah_sites', data['id'].to_i, fields)
      row = db.query_one('SELECT * FROM location_mandah_sites WHERE id = ?', [data['id'].to_i])
    else
      id = db.insert('location_mandah_sites', fields)
      row = db.query_one('SELECT * FROM location_mandah_sites WHERE id = ?', [id])
    end
    sync_mandah_count(db, loc_id, fy)
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'location_mandah_site', entity_id: row['id'],
              summary: "Simpan lokasi mandah #{site_name} (#{fields[:surveyor_hc]} surveyor)")
    row
  end

  def self.delete_mandah_site(db, id, actor:)
    before = db.query_one('SELECT * FROM location_mandah_sites WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Lokasi mandah tidak ditemukan.' unless before
    db.execute('DELETE FROM location_mandah_sites WHERE id = ?', [id.to_i])
    sync_mandah_count(db, before['location_id'].to_i, before['fiscal_year'].to_i)
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'location_mandah_site', entity_id: id.to_i,
              summary: "Hapus lokasi mandah #{before['site_name']}", before: before)
    { 'ok' => true }
  end

  def self.sync_mandah_count(db, loc_id, fy)
    cnt = db.query_one('SELECT COUNT(*) AS c, COALESCE(AVG(distance_km), 0) AS avg_km FROM location_mandah_sites WHERE location_id = ? AND fiscal_year = ?', [loc_id, fy])
    drv = db.query_one('SELECT id FROM location_drivers WHERE location_id = ? AND fiscal_year = ?', [loc_id, fy])
    return unless drv
    db.update('location_drivers', drv['id'], {
      mandah_camp_count: cnt['c'].to_i,
      mandah_distance_km: cnt['avg_km'].to_f.round(1)
    })
  end

  # --- Driver Import (CSV/XLSX) ---

  def self.preview_driver_import(db, parsed, fiscal_year: 2026)
    fy = fiscal_year.to_i
    loc_by_code = db.query('SELECT id, code, district, region FROM locations WHERE is_active = 1').each_with_object({}) { |l, h| h[l['code'].upcase] = l }
    existing = db.query('SELECT location_id FROM location_drivers WHERE fiscal_year = ?', [fy]).each_with_object({}) { |d, h| h[d['location_id'].to_i] = true }

    preview = []
    valid_count = 0
    error_count = 0

    (parsed['rows'] || []).each do |r|
      lcode = (r['location_code'] || r['kode_lokasi'] || '').strip.upcase
      roster = (r['roster_system'] || r['roster'] || '22-8').strip
      micro = (r['microplanning_mode'] || r['microplanning'] || 'FULL').strip.upcase
      eff_ha = (r['effective_ha'] || 0).to_f
      errors = []

      loc = loc_by_code[lcode]
      errors << "location_code '#{lcode}' tidak ditemukan" unless loc
      errors << "roster_system '#{roster}' harus 22-8, 11-4, atau 5-2" unless ROSTER_FACTORS.key?(roster)
      errors << "microplanning_mode '#{micro}' harus FULL atau GUIDE_PANCANG" unless MICRO_MODES.include?(micro)
      errors << 'effective_ha tidak boleh negatif' if eff_ha < 0

      action = errors.empty? ? (existing[loc['id'].to_i] ? 'UPDATE' : 'CREATE') : 'ERROR'
      errors.empty? ? valid_count += 1 : error_count += 1

      preview << {
        'row' => r['_row'],
        'location_code' => lcode,
        'district' => loc ? loc['district'] : '',
        'gross_ha' => (r['gross_ha'] || 0).to_f,
        'effective_ha' => eff_ha,
        'compartment_count' => (r['compartment_count'] || r['petak'] || 0).to_i,
        'annual_planting_ha' => (r['annual_planting_ha'] || 0).to_f,
        'annual_harvest_ha' => (r['annual_harvest_ha'] || 0).to_f,
        'peat_ha' => (r['peat_ha'] || 0).to_f,
        'tma_points' => (r['tma_points'] || 0).to_i,
        'psp_plots' => (r['psp_plots'] || 0).to_i,
        'roster_system' => roster,
        'microplanning_mode' => micro,
        'mandah_camp_count' => (r['mandah_camp_count'] || 0).to_i,
        'mandah_distance_km' => (r['mandah_distance_km'] || 0).to_f,
        'mandah_surveyor_per_camp' => (r['mandah_surveyor_per_camp'].to_s.strip.empty? ? 1.0 : r['mandah_surveyor_per_camp'].to_f),
        'notes' => r['notes'].to_s.strip,
        'action' => action,
        'errors' => errors
      }
    end

    {
      'fiscal_year' => fy,
      'total_rows' => preview.size,
      'valid_count' => valid_count,
      'error_count' => error_count,
      'preview' => preview
    }
  end

  def self.commit_driver_import(db, parsed, fiscal_year: 2026, actor:)
    fy = fiscal_year.to_i
    prev = preview_driver_import(db, parsed, fiscal_year: fy)
    loc_by_code = db.query('SELECT id, code FROM locations WHERE is_active = 1').each_with_object({}) { |l, h| h[l['code'].upcase] = l['id'].to_i }

    created = 0
    updated = 0
    skipped = 0
    prev['preview'].each do |item|
      if item['action'] == 'ERROR'
        skipped += 1
        next
      end
      loc_id = loc_by_code[item['location_code']]
      upsert_driver(db, item.merge('location_id' => loc_id, 'fiscal_year' => fy), actor: actor)
      item['action'] == 'CREATE' ? created += 1 : updated += 1
    end

    Audit.log(db, actor: actor, action: 'IMPORT', entity_type: 'location_driver',
              summary: "Import driver lokasi FY#{fy}: #{created} baru, #{updated} update, #{skipped} dilewati")
    { 'created' => created, 'updated' => updated, 'skipped' => skipped, 'total' => prev['total_rows'] }
  end

  # --- Master Norms & WLA Tasks ---

  def self.list_norms(db)
    norms = db.query('SELECT * FROM manning_norms ORDER BY priority, id')
    tasks_by_norm = db.query('SELECT * FROM manning_wla_tasks ORDER BY sort_order, id').group_by { |t| t['norm_id'].to_i }
    norms.each do |n|
      n['wla_tasks'] = tasks_by_norm[n['id'].to_i] || []
      n['tier_map'] = begin
                        JSON.parse(n['tier_json'].to_s)
                      rescue StandardError
                        {}
                      end
    end
    norms
  end

  def self.save_norm(db, id, data, actor:)
    code = data['code'].to_s.strip.upcase
    name = data['name'].to_s.strip
    match_type = (data['match_type'] || 'CODE_GLOB').to_s.strip.upcase
    match_value = data['match_value'].to_s.strip
    method = (data['method'] || 'RATIO').to_s.strip.upcase
    round_rule = (data['round_rule'] || 'THRESHOLD').to_s.strip.upcase

    raise ArgumentError, 'code, name, dan match_value wajib diisi.' if code.empty? || name.empty? || match_value.empty?
    raise ArgumentError, "match_type tidak valid: #{match_type}" unless MATCH_TYPES.include?(match_type)
    raise ArgumentError, "method tidak valid: #{method}" unless METHODS.include?(method)
    raise ArgumentError, "round_rule tidak valid: #{round_rule}" unless ROUND_RULES.include?(round_rule)

    roster_ov = blank_str(data['roster_override'])
    raise ArgumentError, "roster_override tidak valid: #{roster_ov}" if roster_ov && !ROSTER_FACTORS.key?(roster_ov)

    tier_json = if data['tier_map'].is_a?(Hash)
                  JSON.generate(data['tier_map'])
                elsif data['tier_json'].is_a?(String) && !data['tier_json'].strip.empty?
                  data['tier_json']
                else
                  '{"A":3,"B":2,"C":1}'
                end

    fields = {
      code: code,
      name: name,
      match_type: match_type,
      match_value: match_value,
      priority: (data['priority'] || 50).to_i,
      method: method,
      fixed_hc: (data['fixed_hc'] || 1).to_f,
      driver_key: blank_str(data['driver_key']),
      norm_value: (data['norm_value'].to_f <= 0 ? 1.0 : data['norm_value'].to_f),
      tier_json: tier_json,
      effective_hours_yr: (data['effective_hours_yr'].to_f <= 0 ? 1680.0 : data['effective_hours_yr'].to_f),
      allowance_pct: (data['allowance_pct'] || 15).to_f,
      apply_roster: truthy?(data['apply_roster']) ? 1 : 0,
      roster_override: roster_ov,
      apply_mandah: truthy?(data['apply_mandah']) ? 1 : 0,
      mandah_travel_allowance_pct: (data['mandah_travel_allowance_pct'] || 0).to_f,
      apply_microplanning: truthy?(data['apply_microplanning']) ? 1 : 0,
      micro_full_factor: (data['micro_full_factor'].to_s.strip.empty? ? 1.0 : data['micro_full_factor'].to_f),
      micro_guide_factor: (data['micro_guide_factor'].to_s.strip.empty? ? 0.5 : data['micro_guide_factor'].to_f),
      round_rule: round_rule,
      round_threshold: (data['round_threshold'].to_s.strip.empty? ? 0.3 : data['round_threshold'].to_f),
      min_hc: [data['min_hc'].to_i, 0].max,
      max_hc: data['max_hc'].to_s.strip.empty? ? nil : data['max_hc'].to_i,
      is_active: data.key?('is_active') ? (truthy?(data['is_active']) ? 1 : 0) : 1,
      notes: blank_str(data['notes']),
      updated_by: actor ? actor['username'] : 'system',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }

    if id && id.to_i > 0
      before = db.query_one('SELECT * FROM manning_norms WHERE id = ?', [id.to_i])
      raise ArgumentError, 'Norma tidak ditemukan.' unless before
      db.update('manning_norms', id.to_i, fields)
      after = db.query_one('SELECT * FROM manning_norms WHERE id = ?', [id.to_i])
      Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'manning_norm', entity_id: id.to_i,
                summary: "Update norma #{code} (#{method})", before: before, after: after)
      after
    else
      nid = db.insert('manning_norms', fields)
      after = db.query_one('SELECT * FROM manning_norms WHERE id = ?', [nid])
      Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'manning_norm', entity_id: nid,
                summary: "Tambah norma #{code} (#{method})", after: after)
      after
    end
  end

  def self.delete_norm(db, id, actor:)
    before = db.query_one('SELECT * FROM manning_norms WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Norma tidak ditemukan.' unless before
    db.execute('DELETE FROM manning_norms WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'manning_norm', entity_id: id.to_i,
              summary: "Hapus norma #{before['code']}", before: before)
    { 'ok' => true }
  end

  def self.save_wla_task(db, norm_id, data, actor:)
    nid = norm_id.to_i
    norm = db.query_one('SELECT * FROM manning_norms WHERE id = ?', [nid])
    raise ArgumentError, 'Norma tidak ditemukan.' unless norm
    tname = data['task_name'].to_s.strip
    raise ArgumentError, 'task_name wajib diisi.' if tname.empty?
    freq = (data['frequency'] || 'ANNUAL').to_s.strip.upcase
    scope = (data['microplanning_scope'] || 'ALL').to_s.strip.upcase

    fields = {
      norm_id: nid,
      task_name: tname,
      frequency: freq,
      driver_key: blank_str(data['driver_key']),
      volume: (data['volume'] || 1).to_f,
      hours_per_unit: (data['hours_per_unit'] || 1).to_f,
      microplanning_scope: scope,
      sort_order: (data['sort_order'] || 0).to_i,
      notes: blank_str(data['notes'])
    }
    if data['id'].to_i > 0
      db.update('manning_wla_tasks', data['id'].to_i, fields)
      row = db.query_one('SELECT * FROM manning_wla_tasks WHERE id = ?', [data['id'].to_i])
    else
      tid = db.insert('manning_wla_tasks', fields)
      row = db.query_one('SELECT * FROM manning_wla_tasks WHERE id = ?', [tid])
    end
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'manning_wla_task', entity_id: row['id'],
              summary: "Simpan WLA task '#{tname}' pada #{norm['code']}")
    row
  end

  def self.delete_wla_task(db, id, actor:)
    before = db.query_one('SELECT * FROM manning_wla_tasks WHERE id = ?', [id.to_i])
    raise ArgumentError, 'WLA task tidak ditemukan.' unless before
    db.execute('DELETE FROM manning_wla_tasks WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'manning_wla_task', entity_id: id.to_i,
              summary: "Hapus WLA task '#{before['task_name']}'", before: before)
    { 'ok' => true }
  end

  # --- Simulation Engine ---

  def self.compute_preview(db, user: nil, fiscal_year: 2026, region: nil, mitra: nil, company: nil, district: nil, dept_id: nil)
    fy = fiscal_year.to_i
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

    positions = db.query(<<~SQL, params)
      SELECT pos.id AS position_id, pos.code AS position_code, pos.title AS position_title,
             pos.position_level, pos.org_unit_id, pos.location_id,
             ou.name AS org_unit_name, ou.code AS org_unit_code, ou.unit_type, ou.parent_id AS org_parent_id,
             l.code AS location_code, l.region, l.mitra, l.company, l.district, l.is_hq,
             COALESCE((SELECT SUM(ms.standard_hc) FROM manning_standards ms WHERE ms.position_id = pos.id AND ms.fiscal_year = #{fy}), 0) AS current_std_hc,
             COALESCE((SELECT COUNT(*) FROM assignments a WHERE a.position_id = pos.id AND a.is_current = 1), 0) AS actual_hc
      FROM positions pos
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN locations l ON l.id = pos.location_id
      WHERE #{where.join(' AND ')}
      ORDER BY ou.sort_order, pos.position_level, pos.code
    SQL

    # Map org_unit -> top-level department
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

    positions.each do |p|
      dept = find_dept.call(p['org_unit_id'])
      p['dept_id'] = dept ? dept['id'] : p['org_unit_id']
      p['dept_name'] = dept ? (dept['short_name'] || dept['name']) : p['org_unit_name']
    end
    positions = positions.select { |p| p['dept_id'].to_i == dept_id.to_i } if dept_id && !dept_id.to_s.empty?

    # Load active norms + WLA tasks
    norms = list_norms(db).select { |n| n['is_active'].to_i == 1 }

    # Load all drivers + mandah sites for FY
    drivers_by_loc = db.query('SELECT * FROM location_drivers WHERE fiscal_year = ?', [fy])
                       .each_with_object({}) { |d, h| h[d['location_id'].to_i] = d }
    sites_by_loc = db.query('SELECT * FROM location_mandah_sites WHERE fiscal_year = ?', [fy])
                     .group_by { |s| s['location_id'].to_i }

    # Precompute district counts & regional aggregates for Regional Office / HQ positions
    district_locs = db.query("SELECT id, region FROM locations WHERE is_active = 1 AND is_hq = 0 AND mitra != 'Regional Office' AND district != '-'")
    dist_count_by_region = district_locs.group_by { |l| l['region'] }.transform_values(&:size)
    total_district_count = district_locs.size

    region_agg = {}
    district_locs.each do |dl|
      d = drivers_by_loc[dl['id'].to_i]
      next unless d
      agg = (region_agg[dl['region']] ||= Hash.new(0.0))
      %w[gross_ha effective_ha compartment_count annual_planting_ha annual_harvest_ha peat_ha tma_points psp_plots].each do |k|
        agg[k] += d[k].to_f
      end
    end

    lines = positions.map do |pos|
      norm = norms.find { |n| norm_matches?(n, pos) }
      loc_id = pos['location_id'] ? pos['location_id'].to_i : nil
      drv = loc_id ? drivers_by_loc[loc_id] : nil
      is_reg_office = pos['mitra'].to_s == 'Regional Office'
      is_hq = pos['is_hq'].to_i == 1

      # Driver value resolver for this position
      driver_val_for = lambda do |key|
        k = key.to_s
        return 0.0 if k.empty?
        if k == 'district_count'
          return is_hq ? total_district_count.to_f : (dist_count_by_region[pos['region']].to_f)
        end
        src = if drv
                drv
              elsif is_reg_office
                region_agg[pos['region']] || {}
              else
                {}
              end
        if k == 'annual_ops_ha'
          src['annual_planting_ha'].to_f + src['annual_harvest_ha'].to_f
        else
          src[k].to_f
        end
      end

      dclass = drv ? drv['district_class'] : 'C'
      roster_sys = if norm && norm['roster_override'] && !norm['roster_override'].to_s.empty?
                     norm['roster_override']
                   else
                     drv ? drv['roster_system'] : '22-8'
                   end
      micro_mode = drv ? drv['microplanning_mode'] : 'FULL'

      unless norm
        cur_std = pos['current_std_hc'].to_i
        act = pos['actual_hc'].to_i
        next {
          'position_id' => pos['position_id'], 'position_code' => pos['position_code'],
          'position_title' => pos['position_title'], 'position_level' => pos['position_level'],
          'dept_id' => pos['dept_id'], 'dept_name' => pos['dept_name'],
          'org_unit_name' => pos['org_unit_name'],
          'location_id' => loc_id, 'location_code' => pos['location_code'],
          'region' => pos['region'], 'company' => pos['company'], 'district' => pos['district'],
          'norm_id' => nil, 'norm_code' => 'NO_NORM', 'method' => 'FIXED',
          'driver_key' => nil, 'driver_value' => 0.0, 'district_class' => dclass,
          'roster_system' => roster_sys, 'microplanning_mode' => micro_mode,
          'base_fte' => cur_std.to_f, 'micro_factor' => 1.0, 'roster_factor' => 1.0,
          'mandah_add' => 0.0, 'fte_final' => cur_std.to_f,
          'recommended_hc' => cur_std, 'current_std_hc' => cur_std, 'actual_hc' => act,
          'delta_std' => 0, 'gap_vs_actual' => act - cur_std,
          'calc_detail' => 'Tidak ada norma cocok; mempertahankan Std HC saat ini.'
        }
      end

      method = norm['method']
      dkey = norm['driver_key']
      dval = driver_val_for.call(dkey)
      detail_parts = []

      base_fte = case method
                 when 'FIXED'
                   detail_parts << "Fixed=#{norm['fixed_hc']}"
                   norm['fixed_hc'].to_f
                 when 'RATIO'
                   nv = norm['norm_value'].to_f
                   f = nv > 0 ? (dval / nv) : 0.0
                   detail_parts << "#{dkey}(#{dval.round(0)}) / #{nv.round(0)} = #{f.round(2)} FTE"
                   f
                 when 'TIERED'
                   tmap = norm['tier_map'] || {}
                   f = (tmap[dclass] || norm['fixed_hc'] || 1).to_f
                   detail_parts << "Kelas #{dclass} -> #{f} FTE"
                   f
                 when 'WLA'
                   tasks = norm['wla_tasks'] || []
                   total_hrs = 0.0
                   tasks.each do |t|
                     scope = t['microplanning_scope'].to_s.upcase
                     next if scope == 'FULL_ONLY' && micro_mode != 'FULL'
                     next if scope == 'GUIDE_ONLY' && micro_mode != 'GUIDE_PANCANG'
                     hrs = case t['frequency']
                           when 'PER_DRIVER'
                             driver_val_for.call(t['driver_key']) * t['volume'].to_f * t['hours_per_unit'].to_f
                           when 'DAILY'     then 240.0 * t['volume'].to_f * t['hours_per_unit'].to_f
                           when 'WEEKLY'    then 52.0  * t['volume'].to_f * t['hours_per_unit'].to_f
                           when 'MONTHLY'   then 12.0  * t['volume'].to_f * t['hours_per_unit'].to_f
                           when 'QUARTERLY' then 4.0   * t['volume'].to_f * t['hours_per_unit'].to_f
                           else                  t['volume'].to_f * t['hours_per_unit'].to_f
                           end
                     total_hrs += hrs
                   end
                   allow = 1.0 + (norm['allowance_pct'].to_f / 100.0)
                   eff_h = norm['effective_hours_yr'].to_f > 0 ? norm['effective_hours_yr'].to_f : 1680.0
                   f = (total_hrs * allow) / eff_h
                   detail_parts << "WLA #{total_hrs.round(0)} jam x #{allow.round(2)} / #{eff_h.round(0)} = #{f.round(2)} FTE"
                   f
                 else
                   1.0
                 end

      # Microplanning factor
      micro_factor = 1.0
      if norm['apply_microplanning'].to_i == 1
        micro_factor = micro_mode == 'GUIDE_PANCANG' ? norm['micro_guide_factor'].to_f : norm['micro_full_factor'].to_f
        detail_parts << "Mikro(#{micro_mode}) x#{micro_factor}"
      end

      # Roster factor
      roster_factor = 1.0
      if norm['apply_roster'].to_i == 1
        roster_factor = roster_factor_for(roster_sys)
        detail_parts << "Roster(#{roster_sys}) x#{roster_factor.round(3)}"
      end

      # Mandah addition
      mandah_add = 0.0
      if norm['apply_mandah'].to_i == 1 && drv
        sites = sites_by_loc[loc_id] || []
        raw_mandah = if sites.any?
                       sites.sum { |s| s['surveyor_hc'].to_f }
                     else
                       drv['mandah_camp_count'].to_i * drv['mandah_surveyor_per_camp'].to_f
                     end
        if raw_mandah > 0
          m_allow = 1.0 + (norm['mandah_travel_allowance_pct'].to_f / 100.0)
          mandah_add = (raw_mandah * m_allow).round(3)
          detail_parts << "+Mandah(#{raw_mandah.round(1)} camp x#{m_allow.round(2)} = +#{mandah_add.round(2)})"
        end
      end

      fte_final = ((base_fte * micro_factor * roster_factor) + mandah_add).round(3)
      rec_hc = round_fte(
        fte_final,
        rule: norm['round_rule'],
        threshold: norm['round_threshold'],
        min_hc: norm['min_hc'],
        max_hc: norm['max_hc']
      )
      detail_parts << "=> #{fte_final.round(2)} FTE -> #{rec_hc} HC (#{norm['round_rule']}#{norm['round_rule'] == 'THRESHOLD' ? " #{norm['round_threshold']}" : ''})"

      cur_std = pos['current_std_hc'].to_i
      act = pos['actual_hc'].to_i
      {
        'position_id' => pos['position_id'],
        'position_code' => pos['position_code'],
        'position_title' => pos['position_title'],
        'position_level' => pos['position_level'],
        'dept_id' => pos['dept_id'],
        'dept_name' => pos['dept_name'],
        'org_unit_name' => pos['org_unit_name'],
        'location_id' => loc_id,
        'location_code' => pos['location_code'],
        'region' => pos['region'],
        'company' => pos['company'],
        'district' => pos['district'],
        'norm_id' => norm['id'],
        'norm_code' => norm['code'],
        'method' => method,
        'driver_key' => dkey,
        'driver_value' => dval.round(1),
        'district_class' => dclass,
        'roster_system' => roster_sys,
        'microplanning_mode' => micro_mode,
        'base_fte' => base_fte.round(3),
        'micro_factor' => micro_factor.round(3),
        'roster_factor' => roster_factor.round(3),
        'mandah_add' => mandah_add.round(3),
        'fte_final' => fte_final,
        'recommended_hc' => rec_hc,
        'current_std_hc' => cur_std,
        'actual_hc' => act,
        'delta_std' => rec_hc - cur_std,
        'gap_vs_actual' => act - rec_hc,
        'calc_detail' => detail_parts.join(' | ')
      }
    end

    totals = {
      'position_count' => lines.size,
      'current_std_hc' => lines.sum { |l| l['current_std_hc'].to_i },
      'recommended_hc' => lines.sum { |l| l['recommended_hc'].to_i },
      'actual_hc' => lines.sum { |l| l['actual_hc'].to_i },
      'delta_std' => lines.sum { |l| l['delta_std'].to_i },
      'total_mandah_hc' => lines.sum { |l| l['mandah_add'].to_f }.round(1),
      'changed_positions' => lines.count { |l| l['delta_std'].to_i != 0 }
    }

    by_dept = lines.group_by { |l| l['dept_name'] }.map do |dname, arr|
      {
        'dept_name' => dname,
        'positions' => arr.size,
        'current_std_hc' => arr.sum { |x| x['current_std_hc'].to_i },
        'recommended_hc' => arr.sum { |x| x['recommended_hc'].to_i },
        'actual_hc' => arr.sum { |x| x['actual_hc'].to_i },
        'delta_std' => arr.sum { |x| x['delta_std'].to_i }
      }
    end

    by_region = lines.group_by { |l| l['region'] || 'HQ' }.map do |rname, arr|
      {
        'region' => rname,
        'positions' => arr.size,
        'current_std_hc' => arr.sum { |x| x['current_std_hc'].to_i },
        'recommended_hc' => arr.sum { |x| x['recommended_hc'].to_i },
        'actual_hc' => arr.sum { |x| x['actual_hc'].to_i },
        'delta_std' => arr.sum { |x| x['delta_std'].to_i },
        'mandah_hc' => arr.sum { |x| x['mandah_add'].to_f }.round(1)
      }
    end

    {
      'fiscal_year' => fy,
      'totals' => totals,
      'by_department' => by_dept,
      'by_region' => by_region,
      'lines' => lines
    }
  end

  # --- Saved Simulations, Approval & Apply ---

  def self.list_simulations(db, fiscal_year: nil)
    where = []
    params = []
    if fiscal_year && fiscal_year.to_i > 0
      where << 'fiscal_year = ?'
      params << fiscal_year.to_i
    end
    sql = "SELECT * FROM manning_simulations #{where.empty? ? '' : 'WHERE ' + where.join(' AND ')} ORDER BY id DESC LIMIT 50"
    db.query(sql, params)
  end

  def self.create_simulation(db, data, user:)
    fy = (data['fiscal_year'] || 2026).to_i
    name = data['name'].to_s.strip
    name = "Simulasi Manning FY #{fy} (#{Time.now.strftime('%d/%m %H:%M')})" if name.empty?

    filters = {
      'region' => blank_str(data['region']),
      'mitra' => blank_str(data['mitra']),
      'company' => blank_str(data['company']),
      'district' => blank_str(data['district']),
      'dept_id' => blank_str(data['dept_id'])
    }.compact

    res = compute_preview(
      db, user: user, fiscal_year: fy,
      region: filters['region'], mitra: filters['mitra'],
      company: filters['company'], district: filters['district'],
      dept_id: filters['dept_id']
    )

    seq = db.query_one('SELECT COUNT(*) AS c FROM manning_simulations')['c'].to_i + 1
    code = format('SIM-%d-%03d', fy, seq)
    t = res['totals']

    sim_id = db.insert('manning_simulations', {
      code: code,
      name: name,
      fiscal_year: fy,
      filter_json: JSON.generate(filters),
      status: 'DRAFT',
      total_positions: t['position_count'],
      total_current_std: t['current_std_hc'],
      total_recommended_hc: t['recommended_hc'],
      total_actual_hc: t['actual_hc'],
      total_delta_std: t['delta_std'],
      notes: blank_str(data['notes']),
      created_by: user ? user['username'] : 'system'
    })

    stmts = ['BEGIN TRANSACTION;']
    res['lines'].each do |l|
      stmts << "INSERT INTO manning_sim_lines (simulation_id, position_id, location_id, norm_id, norm_code, method, driver_key, driver_value, district_class, roster_system, microplanning_mode, base_fte, micro_factor, roster_factor, mandah_add, fte_final, recommended_hc, current_std_hc, actual_hc, delta_std, gap_vs_actual, calc_detail) VALUES (" \
               "#{sim_id}, #{l['position_id'].to_i}, #{db.sql_val(l['location_id'])}, #{db.sql_val(l['norm_id'])}, " \
               "#{db.sql_val(l['norm_code'])}, #{db.sql_val(l['method'])}, #{db.sql_val(l['driver_key'])}, #{l['driver_value'].to_f}, " \
               "#{db.sql_val(l['district_class'])}, #{db.sql_val(l['roster_system'])}, #{db.sql_val(l['microplanning_mode'])}, " \
               "#{l['base_fte'].to_f}, #{l['micro_factor'].to_f}, #{l['roster_factor'].to_f}, #{l['mandah_add'].to_f}, #{l['fte_final'].to_f}, " \
               "#{l['recommended_hc'].to_i}, #{l['current_std_hc'].to_i}, #{l['actual_hc'].to_i}, #{l['delta_std'].to_i}, #{l['gap_vs_actual'].to_i}, #{db.sql_val(l['calc_detail'])});"
    end
    stmts << 'COMMIT;'
    db.exec_script(stmts.join("\n"))

    Audit.log(db, actor: user, action: 'CREATE', entity_type: 'manning_simulation', entity_id: sim_id,
              summary: "Buat simulasi #{code}: #{t['current_std_hc']} -> #{t['recommended_hc']} HC (#{t['position_count']} posisi)")
    get_simulation(db, sim_id)
  end

  def self.get_simulation(db, id)
    sim = db.query_one('SELECT * FROM manning_simulations WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Simulasi tidak ditemukan.' unless sim
    lines = db.query(<<~SQL, [id.to_i])
      SELECT sl.*, pos.code AS position_code, pos.title AS position_title, pos.position_level,
             ou.name AS org_unit_name,
             l.code AS location_code, l.region, l.company, l.district
      FROM manning_sim_lines sl
      JOIN positions pos ON pos.id = sl.position_id
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN locations l ON l.id = sl.location_id
      WHERE sl.simulation_id = ?
      ORDER BY l.region, l.district, pos.code
    SQL
    sim['lines'] = lines
    sim
  end

  def self.submit_simulation(db, id, actor:, comment: nil)
    sim = db.query_one('SELECT * FROM manning_simulations WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Simulasi tidak ditemukan.' unless sim
    raise ArgumentError, "Simulasi berstatus #{sim['status']} tidak bisa diajukan." unless %w[DRAFT REVISION REJECTED].include?(sim['status'])

    ap = Workflow.submit_request(
      db,
      doc_type: 'MANNING_PLAN',
      entity_type: 'manning_simulation',
      entity_id: sim['id'],
      title: "Penetapan Standard Manning #{sim['code']}: #{sim['name']}",
      summary: "FY #{sim['fiscal_year']} | #{sim['total_positions']} posisi | Std Saat Ini: #{sim['total_current_std']} -> Rekomendasi: #{sim['total_recommended_hc']} HC (Delta #{sim['total_delta_std'] >= 0 ? '+' : ''}#{sim['total_delta_std']})",
      actor: actor,
      comment: comment
    )
    { 'simulation' => db.query_one('SELECT * FROM manning_simulations WHERE id = ?', [sim['id']]), 'approval' => ap }
  end

  def self.apply_simulation(db, id, actor:)
    sim = db.query_one('SELECT * FROM manning_simulations WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Simulasi tidak ditemukan.' unless sim
    raise ArgumentError, "Simulasi harus berstatus APPROVED sebelum diterapkan (saat ini: #{sim['status']})." unless sim['status'] == 'APPROVED'

    lines = db.query('SELECT * FROM manning_sim_lines WHERE simulation_id = ?', [sim['id']])
    fy = sim['fiscal_year'].to_i
    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    note = "Diterapkan dari simulasi #{sim['code']} (#{now_s})"

    stmts = ['BEGIN TRANSACTION;']
    lines.each do |l|
      pos_id = l['position_id'].to_i
      loc_id = l['location_id'] ? l['location_id'].to_i : nil
      rec = l['recommended_hc'].to_i
      loc_cond = loc_id ? "location_id = #{loc_id}" : 'location_id IS NULL'
      stmts << "DELETE FROM manning_standards WHERE position_id = #{pos_id} AND fiscal_year = #{fy} AND #{loc_cond};"
      stmts << "INSERT INTO manning_standards (position_id, location_id, fiscal_year, standard_hc, notes, updated_at) VALUES (" \
               "#{pos_id}, #{db.sql_val(loc_id)}, #{fy}, #{rec}, #{db.sql_val(note)}, #{db.sql_val(now_s)});"
    end
    stmts << 'COMMIT;'
    db.exec_script(stmts.join("\n"))

    db.update('manning_simulations', sim['id'], {
      status: 'APPLIED',
      applied_by: actor ? actor['username'] : 'system',
      applied_at: now_s,
      updated_at: now_s
    })

    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'manning_simulation', entity_id: sim['id'],
              summary: "Terapkan simulasi #{sim['code']} ke manning_standards FY#{fy} (#{lines.size} posisi, total #{sim['total_recommended_hc']} HC)")
    db.query_one('SELECT * FROM manning_simulations WHERE id = ?', [sim['id']])
  end

  def self.export_simulation_csv(db, id)
    sim = get_simulation(db, id)
    CSV.generate do |csv|
      csv << %w[sim_code fiscal_year region company district position_code position_title level norm_code method driver_key driver_value district_class roster_system microplanning_mode base_fte micro_factor roster_factor mandah_add fte_final current_std_hc recommended_hc delta_std actual_hc gap_vs_actual calc_detail]
      (sim['lines'] || []).each do |l|
        csv << [
          sim['code'], sim['fiscal_year'], l['region'], l['company'], l['district'],
          l['position_code'], l['position_title'], l['position_level'],
          l['norm_code'], l['method'], l['driver_key'], l['driver_value'], l['district_class'],
          l['roster_system'], l['microplanning_mode'],
          l['base_fte'], l['micro_factor'], l['roster_factor'], l['mandah_add'], l['fte_final'],
          l['current_std_hc'], l['recommended_hc'], l['delta_std'], l['actual_hc'], l['gap_vs_actual'],
          l['calc_detail']
        ]
      end
    end
  end

  DEFAULT_IOP_DB_PATH = ENV['IOP_DB_PATH'] || File.expand_path('~/IOP-transform/data/plantation.db')

  def self.norm_dist_key(raw)
    raw.to_s.strip.upcase.gsub(/\s+/, '_')
  end

  def self.iop_query(iop_path, sql)
    out, err, status = Open3.capture3('sqlite3', '-readonly', '-json', iop_path, stdin_data: "#{sql};\n")
    raise "Gagal membaca database IOP: #{err}" unless status.success?
    txt = out.strip
    return [] if txt.empty?
    JSON.parse(txt)
  end

  def self.sync_drivers_from_iop!(db, fiscal_year: 2026, planting_type: 'bankable', iop_db_path: nil, actor: nil)
    fy = fiscal_year.to_i
    raise ArgumentError, 'fiscal_year tidak valid.' if fy < 2020 || fy > 2050
    ptype = %w[bankable olympic].include?(planting_type.to_s.downcase) ? planting_type.to_s.downcase : 'bankable'
    iop_path = (iop_db_path && !iop_db_path.to_s.strip.empty?) ? iop_db_path.to_s.strip : DEFAULT_IOP_DB_PATH
    raise ArgumentError, "Database IOP tidak ditemukan di #{iop_path}." unless File.exist?(iop_path)

    # 1. Active NewOrg districts
    locs = db.query(
      "SELECT id, code, region, company, district FROM locations WHERE is_active = 1 AND is_hq = 0 AND mitra != 'Regional Office' AND district != '-'"
    )
    loc_by_key = {}
    locs.each do |l|
      loc_by_key[norm_dist_key(l['district'])] = l
      loc_by_key[l['district'].to_s.strip.upcase] = l
    end

    # 2. Standing Stock -> effective_ha, compartment_count, peat_ha
    ss_map = {}
    iop_query(iop_path, <<~SQL).each do |r|
      SELECT COALESCE(NULLIF(trim(master_district_ops), ''), NULLIF(trim(master_district_legal), ''), trim(district_operational)) AS dist,
             COUNT(DISTINCT petak_id) AS petaks,
             ROUND(SUM(area_ha), 1) AS eff_ha,
             ROUND(SUM(CASE WHEN lower(coalesce(soil_type, '')) LIKE 'peat%' THEN area_ha ELSE 0 END), 1) AS peat_ha
      FROM petak_standing_stock_snapshots
      WHERE trim(COALESCE(master_district_ops, master_district_legal, district_operational, '')) != ''
      GROUP BY dist
    SQL
      k = norm_dist_key(r['dist'])
      next if k.empty?
      cur = ss_map[k] ||= { eff_ha: 0.0, petaks: 0, peat_ha: 0.0 }
      cur[:eff_ha] = (cur[:eff_ha] + r['eff_ha'].to_f).round(1)
      cur[:petaks] += r['petaks'].to_i
      cur[:peat_ha] = (cur[:peat_ha] + r['peat_ha'].to_f).round(1)
    end

    # Fallback standing stock from latest district_records snapshot
    latest_snap = iop_query(iop_path, 'SELECT id FROM weekly_snapshots ORDER BY is_baseline ASC, period_date DESC, id DESC LIMIT 1').first
    if latest_snap
      iop_query(iop_path, <<~SQL).each do |r|
        SELECT district_name AS dist,
               ROUND(MAX(COALESCE(NULLIF(standing_stock_est_dec26, 0), standing_stock_sep26, standing_stock_dec25, 0)), 1) AS eff_ha
        FROM district_records
        WHERE snapshot_id = #{latest_snap['id'].to_i}
        GROUP BY district_name
      SQL
        k = norm_dist_key(r['dist'])
        next if k.empty? || (ss_map[k] && ss_map[k][:eff_ha] > 0)
        eff = r['eff_ha'].to_f
        ss_map[k] = { eff_ha: eff, petaks: 0, peat_ha: 0.0 } if eff > 0
      end
    end

    # 3. Annual Planting Target from district_monthly_targets
    plant_map = {}
    iop_query(iop_path, <<~SQL).each do |r|
      SELECT district_name AS dist, ROUND(SUM(fy_total), 1) AS plant_ha
      FROM district_monthly_targets
      WHERE year = #{fy} AND lower(target_type) = '#{ptype}'
      GROUP BY district_name
    SQL
      k = norm_dist_key(r['dist'])
      plant_map[k] = (plant_map[k].to_f + r['plant_ha'].to_f).round(1) unless k.empty?
    end

    # 4. Annual Harvest Target from petak_plan_records (RO for 2026, BPC for 2027)
    preferred_cycle = fy == 2026 ? 'RO' : 'BPC'
    cycle_row = iop_query(iop_path, <<~SQL).first
      SELECT id, cycle_type, cycle_label FROM petak_plan_cycles
      WHERE plan_year = #{fy}
      ORDER BY CASE WHEN upper(cycle_type) = '#{preferred_cycle}' THEN 0 ELSE 1 END, id DESC
      LIMIT 1
    SQL
    harv_map = {}
    if cycle_row
      iop_query(iop_path, <<~SQL).each do |r|
        SELECT COALESCE(NULLIF(trim(master_district), ''), trim(district_name)) AS dist,
               ROUND(SUM(harvested_area_ha), 1) AS harv_ha
        FROM petak_plan_records
        WHERE cycle_id = #{cycle_row['id'].to_i} AND harvest_year = #{fy}
          AND trim(COALESCE(master_district, district_name, '')) != ''
        GROUP BY dist
      SQL
        k = norm_dist_key(r['dist'])
        harv_map[k] = (harv_map[k].to_f + r['harv_ha'].to_f).round(1) unless k.empty?
      end
    end

    # Existing drivers for target FY and FY 2026 (for preserving roster/mandah/microplanning)
    existing_fy = db.query('SELECT * FROM location_drivers WHERE fiscal_year = ?', [fy])
                    .each_with_object({}) { |r, h| h[r['location_id'].to_i] = r }
    base_2026 = fy == 2026 ? existing_fy : db.query('SELECT * FROM location_drivers WHERE fiscal_year = 2026')
                                              .each_with_object({}) { |r, h| h[r['location_id'].to_i] = r }

    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    actor_name = actor.is_a?(Hash) ? actor['username'] : 'system'
    cycle_tag = cycle_row ? cycle_row['cycle_label'] : "FY#{fy}"
    sync_note = "Sync IOP (#{ptype.upcase} Tanam + #{cycle_tag} Panen + Standing Stock)"

    stmts = ['BEGIN TRANSACTION;']
    matched = 0
    tot_eff = 0.0
    tot_plant = 0.0
    tot_harv = 0.0
    tot_peat = 0.0
    tot_petak = 0

    locs.each do |loc|
      k = norm_dist_key(loc['district'])
      ss = ss_map[k]
      pl = plant_map[k]
      hv = harv_map[k]
      next unless ss || pl || hv

      lid = loc['id'].to_i
      ex = existing_fy[lid]
      prev = ex || base_2026[lid]

      eff_ha = ss ? ss[:eff_ha].to_f : (prev ? prev['effective_ha'].to_f : 0.0)
      petaks = ss && ss[:petaks].to_i > 0 ? ss[:petaks].to_i : (prev ? prev['compartment_count'].to_i : 0)
      peat_ha = ss ? ss[:peat_ha].to_f : (prev ? prev['peat_ha'].to_f : 0.0)
      plant_ha = pl ? pl.to_f : 0.0
      harv_ha = hv ? hv.to_f : 0.0
      dclass = classify_district(eff_ha)

      gross_ha = prev ? [prev['gross_ha'].to_f, eff_ha].max : (eff_ha * 1.15).round(1)
      tma = prev ? prev['tma_points'].to_i : (peat_ha > 0 ? [(peat_ha / 400.0).round, 1].max : 0)
      psp = prev ? prev['psp_plots'].to_i : (eff_ha > 0 ? [(eff_ha / 250.0).round, 1].max : 0)
      roster = prev ? prev['roster_system'].to_s : '22-8'
      roster = '22-8' unless ROSTER_FACTORS.key?(roster)
      micro = prev ? prev['microplanning_mode'].to_s : 'FULL'
      micro = 'FULL' unless MICRO_MODES.include?(micro)
      m_camps = prev ? prev['mandah_camp_count'].to_i : 0
      m_dist = prev ? prev['mandah_distance_km'].to_f : 0.0
      m_per = prev ? prev['mandah_surveyor_per_camp'].to_f : 1.0

      if ex
        stmts << "UPDATE location_drivers SET " \
                 "gross_ha = #{gross_ha}, effective_ha = #{eff_ha}, compartment_count = #{petaks}, " \
                 "annual_planting_ha = #{plant_ha}, annual_harvest_ha = #{harv_ha}, peat_ha = #{peat_ha}, " \
                 "district_class = #{db.sql_val(dclass)}, notes = #{db.sql_val(sync_note)}, " \
                 "updated_by = #{db.sql_val(actor_name)}, updated_at = #{db.sql_val(now_s)} " \
                 "WHERE id = #{ex['id'].to_i};"
      else
        stmts << "INSERT INTO location_drivers (location_id, fiscal_year, gross_ha, effective_ha, compartment_count, " \
                 "annual_planting_ha, annual_harvest_ha, peat_ha, tma_points, psp_plots, district_class, " \
                 "roster_system, microplanning_mode, mandah_camp_count, mandah_distance_km, mandah_surveyor_per_camp, " \
                 "notes, updated_by, updated_at) VALUES (" \
                 "#{lid}, #{fy}, #{gross_ha}, #{eff_ha}, #{petaks}, #{plant_ha}, #{harv_ha}, #{peat_ha}, " \
                 "#{tma}, #{psp}, #{db.sql_val(dclass)}, #{db.sql_val(roster)}, #{db.sql_val(micro)}, " \
                 "#{m_camps}, #{m_dist}, #{m_per}, #{db.sql_val(sync_note)}, #{db.sql_val(actor_name)}, #{db.sql_val(now_s)});"
      end

      matched += 1
      tot_eff += eff_ha
      tot_plant += plant_ha
      tot_harv += harv_ha
      tot_peat += peat_ha
      tot_petak += petaks
    end
    stmts << 'COMMIT;'
    db.exec_script(stmts.join("\n")) if matched > 0

    summary = {
      'fiscal_year' => fy,
      'planting_type' => ptype,
      'harvest_cycle' => cycle_tag,
      'matched_districts' => matched,
      'total_districts' => locs.size,
      'total_effective_ha' => tot_eff.round(1),
      'total_compartments' => tot_petak,
      'total_peat_ha' => tot_peat.round(1),
      'total_planting_ha' => tot_plant.round(1),
      'total_harvest_ha' => tot_harv.round(1)
    }
    Audit.log(db, actor: actor, action: 'IMPORT', entity_type: 'location_driver', entity_id: "IOP-FY#{fy}",
              summary: "Sync Driver Beban Kerja FY#{fy} dari IOP (#{matched} distrik, Eff #{tot_eff.round(0)} Ha, Tanam #{tot_plant.round(0)} Ha, Panen #{tot_harv.round(0)} Ha)",
              after: summary)
    summary
  end

  def self.blank_str(v)
    return nil if v.nil?
    s = v.to_s.strip
    s.empty? ? nil : s
  end

  def self.truthy?(v)
    return true if v == true || v == 1 || v.to_s.downcase == 'true' || v.to_s == '1'
    false
  end
end
