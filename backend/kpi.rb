# frozen_string_literal: true
require 'json'
require 'csv'
require_relative 'audit'
require_relative 'auth'
require_relative 'workflow'

module Kpi
  PERSPECTIVES = %w[
    PLANNING_OPS FMIS_GIS WOOD_SUPPLY FOREST_RESOURCES PEAT_COMPLIANCE
    FINANCIAL STAKEHOLDER INTERNAL_PROCESS LEARNING_GROWTH
  ].freeze
  POLARITIES = %w[HIGHER_BETTER LOWER_BETTER].freeze
  FREQUENCIES = %w[MONTHLY QUARTERLY SEMESTER ANNUAL].freeze
  AGGREGATIONS = %w[SUM AVG LAST].freeze

  DEFAULT_CAP = 120.0
  DEFAULT_GREEN = 99.9
  DEFAULT_YELLOW = 80.0

  def self.period_keys_for(frequency)
    case frequency.to_s.upcase
    when 'MONTHLY' then (1..12).map { |i| format('M%02d', i) }
    when 'QUARTERLY' then %w[Q1 Q2 Q3 Q4]
    when 'SEMESTER' then %w[S1 S2]
    else ['FY']
    end
  end

  def self.period_no_for(period_key)
    k = period_key.to_s.strip.upcase
    return 1 if k == 'FY'
    m = k.match(/\A[MQS](\d+)\z/)
    m ? m[1].to_i : 1
  end

  def self.compute_score(target_val, actual_val, polarity: 'HIGHER_BETTER', weight_pct: 0,
                         score_cap: DEFAULT_CAP, threshold_green: DEFAULT_GREEN, threshold_yellow: DEFAULT_YELLOW)
    return { 'achievement_pct' => nil, 'weighted_score' => nil, 'rag_status' => nil } if actual_val.nil?

    t = target_val.to_f
    a = actual_val.to_f
    cap = score_cap.to_f > 0 ? score_cap.to_f : DEFAULT_CAP
    green = threshold_green.nil? ? DEFAULT_GREEN : threshold_green.to_f
    yellow = threshold_yellow.nil? ? DEFAULT_YELLOW : threshold_yellow.to_f

    raw = if polarity.to_s.upcase == 'LOWER_BETTER'
            if t == 0.0 && a == 0.0
              100.0
            elsif a <= 0.0
              cap
            else
              (t / a) * 100.0
            end
          else
            if t == 0.0
              a > 0.0 ? cap : 100.0
            else
              (a / t) * 100.0
            end
          end

    ach = [[raw, 0.0].max, cap].min.round(2)
    w_score = (ach * weight_pct.to_f / 100.0).round(2)
    rag = if ach >= green
            'GREEN'
          elsif ach >= yellow
            'YELLOW'
          else
            'RED'
          end

    { 'achievement_pct' => ach, 'weighted_score' => w_score, 'rag_status' => rag }
  end

  def self.safe_json_hash(str)
    parsed = JSON.parse(str.to_s)
    parsed.is_a?(Hash) ? parsed : {}
  rescue
    {}
  end

  def self.period_target_value(kpi_row, period_key)
    pmap = safe_json_hash(kpi_row['period_targets_json'])
    return pmap[period_key].to_f if pmap.key?(period_key) && !pmap[period_key].to_s.strip.empty?

    ann = kpi_row['target_annual'].to_f
    if kpi_row['aggregation'].to_s.upcase == 'SUM'
      cnt = period_keys_for(kpi_row['frequency']).size
      cnt > 0 ? (ann / cnt).round(2) : ann
    else
      ann
    end
  end

  # Filter actuals matching a requested period_filter ('YTD', 'FY', 'M01'..'M12', 'Q1'..'Q4', 'S1'..'S2')
  def self.evaluate_period(kpi_row, actual_rows, period_filter: 'YTD')
    pf = (period_filter || 'YTD').to_s.strip.upcase
    valid_actuals = actual_rows.reject { |a| a['actual_value'].nil? }.sort_by { |a| a['period_no'].to_i }

    selected = if pf == 'YTD' || pf == 'FY' || pf.empty?
                 valid_actuals
               elsif valid_actuals.any? { |a| a['period_key'] == pf }
                 valid_actuals.select { |a| a['period_key'] == pf }
               elsif kpi_row['frequency'] == 'MONTHLY' && pf =~ /\AQ([1-4])\z/
                 q = Regexp.last_match(1).to_i
                 range = ((q - 1) * 3 + 1)..(q * 3)
                 valid_actuals.select { |a| range.cover?(a['period_no'].to_i) }
               elsif kpi_row['frequency'] == 'MONTHLY' && pf =~ /\AS([1-2])\z/
                 s = Regexp.last_match(1).to_i
                 range = s == 1 ? (1..6) : (7..12)
                 valid_actuals.select { |a| range.cover?(a['period_no'].to_i) }
               elsif kpi_row['frequency'] == 'QUARTERLY' && pf =~ /\AS([1-2])\z/
                 s = Regexp.last_match(1).to_i
                 range = s == 1 ? (1..2) : (3..4)
                 valid_actuals.select { |a| range.cover?(a['period_no'].to_i) }
               else
                 []
               end

    if selected.empty?
      t_val = (pf == 'YTD' || pf == 'FY' || pf.empty?) ? kpi_row['target_annual'].to_f : period_target_value(kpi_row, pf)
      return {
        'period_filter' => pf,
        'periods_reported' => 0,
        'target_value' => t_val.round(2),
        'actual_value' => nil,
        'achievement_pct' => nil,
        'weighted_score' => nil,
        'rag_status' => 'NO_DATA',
        'latest_actual_id' => nil,
        'latest_actual_status' => nil
      }
    end

    agg = kpi_row['aggregation'].to_s.upcase
    if selected.size == 1
      row = selected.first
      t_val = row['target_value'].to_f
      a_val = row['actual_value'].to_f
    elsif agg == 'SUM'
      t_val = selected.sum { |x| x['target_value'].to_f }
      a_val = selected.sum { |x| x['actual_value'].to_f }
    elsif agg == 'LAST'
      t_val = selected.last['target_value'].to_f
      a_val = selected.last['actual_value'].to_f
    else # AVG
      t_val = selected.sum { |x| x['target_value'].to_f } / selected.size.to_f
      a_val = selected.sum { |x| x['actual_value'].to_f } / selected.size.to_f
    end

    sc = compute_score(
      t_val, a_val,
      polarity: kpi_row['polarity'],
      weight_pct: kpi_row['weight_pct'],
      score_cap: kpi_row['score_cap'],
      threshold_green: kpi_row['threshold_green'],
      threshold_yellow: kpi_row['threshold_yellow']
    )

    {
      'period_filter' => pf,
      'periods_reported' => selected.size,
      'target_value' => t_val.round(2),
      'actual_value' => a_val.round(2),
      'achievement_pct' => sc['achievement_pct'],
      'weighted_score' => sc['weighted_score'],
      'rag_status' => sc['rag_status'] || 'NO_DATA',
      'latest_actual_id' => selected.last['id'],
      'latest_actual_status' => selected.last['status']
    }
  end

  def self.dept_lookup_map(db)
    units = db.query('SELECT id, code, name, short_name, unit_type, parent_id FROM org_units')
    umap = units.each_with_object({}) { |u, h| h[u['id'].to_i] = u }
    lambda do |uid|
      cur = umap[uid.to_i]
      guard = 0
      while cur && cur['unit_type'] != 'DEPARTMENT' && cur['parent_id'] && guard < 12
        cur = umap[cur['parent_id'].to_i]
        guard += 1
      end
      cur && cur['unit_type'] == 'DEPARTMENT' ? cur : umap[uid.to_i]
    end
  end

  def self.list_targets(db, user: nil, fiscal_year: 2026, position_id: nil, dept_id: nil,
                        region: nil, mitra: nil, company: nil, district: nil, period_filter: 'YTD', q: nil)
    fy = (fiscal_year || 2026).to_i
    where = ['k.fiscal_year = ?']
    params = [fy]

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    allowed_ids = Auth.position_allowed_ids(db, user)
    if allowed_ids
      return [] if allowed_ids.empty?
      where << "k.position_id IN (#{allowed_ids.map(&:to_i).join(',')})"
    end

    if position_id && !position_id.to_s.strip.empty?
      where << 'k.position_id = ?'
      params << position_id.to_i
    end
    { 'region' => region, 'mitra' => mitra, 'company' => company, 'district' => district }.each do |col, val|
      next if val.nil? || val.to_s.strip.empty?
      where << "l.#{col} = ?"
      params << val.to_s.strip
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(k.code) LIKE ? OR lower(k.name) LIKE ? OR lower(pos.title) LIKE ? OR lower(ou.name) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like, like)
    end

    rows = db.query(<<~SQL, params)
      SELECT k.*,
             pos.code AS position_code, pos.title AS position_title, pos.position_level,
             pos.reports_to_position_id,
             ou.id AS org_unit_id, ou.name AS org_unit_name, ou.short_name AS org_unit_short,
             l.code AS location_code, l.region, l.mitra, l.company, l.district, l.is_hq,
             pk.code AS parent_kpi_code, pk.name AS parent_kpi_name,
             (SELECT COUNT(*) FROM kpi_targets ck WHERE ck.parent_kpi_id = k.id) AS child_kpi_count,
             (SELECT GROUP_CONCAT(e.full_name, ', ')
              FROM assignments a JOIN employees e ON e.id = a.employee_id
              WHERE a.position_id = pos.id AND a.is_current = 1) AS incumbents
      FROM kpi_targets k
      JOIN positions pos ON pos.id = k.position_id
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN locations l ON l.id = COALESCE(k.location_id, pos.location_id)
      LEFT JOIN kpi_targets pk ON pk.id = k.parent_kpi_id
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
        ou.sort_order, pos.title, k.code
    SQL

    return [] if rows.empty?

    ids = rows.map { |r| r['id'].to_i }
    all_acts = db.query("SELECT * FROM kpi_actuals WHERE kpi_target_id IN (#{ids.join(',')}) ORDER BY period_no, id")
    acts_by_kpi = Hash.new { |h, k| h[k] = [] }
    all_acts.each { |a| acts_by_kpi[a['kpi_target_id'].to_i] << a }

    find_dept = dept_lookup_map(db)
    rows.each do |r|
      dept = find_dept.call(r['org_unit_id'])
      r['dept_id'] = dept ? dept['id'] : r['org_unit_id']
      r['dept_name'] = dept ? (dept['short_name'] || dept['name']) : r['org_unit_name']
      r['dept_full_name'] = dept ? dept['name'] : r['org_unit_name']
      r['period_targets'] = safe_json_hash(r['period_targets_json'])
      acts = acts_by_kpi[r['id'].to_i]
      r['actuals'] = acts
      r['eval'] = evaluate_period(r, acts, period_filter: period_filter)
    end

    if dept_id && !dept_id.to_s.strip.empty?
      rows = rows.select { |r| r['dept_id'].to_i == dept_id.to_i }
    end

    rows
  end

  def self.cascading_tree(db, user: nil, root_position_id: nil, fiscal_year: 2026, period_filter: 'YTD')
    fy = (fiscal_year || 2026).to_i
    if root_position_id.nil? || root_position_id.to_s.strip.empty?
      root = db.query_one('SELECT id FROM positions WHERE is_active = 1 AND reports_to_position_id IS NULL ORDER BY id LIMIT 1')
      return { 'root' => nil, 'total_positions' => 0 } unless root
      root_position_id = root['id']
    end

    pos_rows = db.query(<<~SQL, [root_position_id.to_i])
      SELECT pos.id, pos.code, pos.title, pos.position_level, pos.reports_to_position_id,
             ou.name AS org_unit_name, ou.short_name AS org_unit_short,
             l.region, l.district, pp.depth,
             (SELECT GROUP_CONCAT(e.full_name, ', ')
              FROM assignments a JOIN employees e ON e.id = a.employee_id
              WHERE a.position_id = pos.id AND a.is_current = 1) AS incumbents
      FROM position_path pp
      JOIN positions pos ON pos.id = pp.descendant_id AND pos.is_active = 1
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN locations l ON l.id = pos.location_id
      WHERE pp.ancestor_id = ?
      ORDER BY pp.depth, ou.sort_order, pos.title
    SQL

    kpis = list_targets(db, user: user, fiscal_year: fy, period_filter: period_filter)
    kpi_by_pos = Hash.new { |h, k| h[k] = [] }
    kpis.each { |k| kpi_by_pos[k['position_id'].to_i] << k }

    # Keep only positions that have KPIs or are ancestors of positions with KPIs (or depth <= 1)
    by_id = {}
    pos_rows.each do |p|
      pk = kpi_by_pos[p['id'].to_i]
      total_w = pk.sum { |x| x['weight_pct'].to_f }.round(1)
      scored = pk.reject { |x| x['eval']['weighted_score'].nil? }
      total_score = scored.empty? ? nil : scored.sum { |x| x['eval']['weighted_score'].to_f }.round(2)
      rag = if total_score.nil?
              'NO_DATA'
            elsif total_score >= DEFAULT_GREEN
              'GREEN'
            elsif total_score >= DEFAULT_YELLOW
              'YELLOW'
            else
              'RED'
            end
      by_id[p['id'].to_i] = p.merge(
        'kpis' => pk,
        'kpi_count' => pk.size,
        'total_weight' => total_w,
        'total_score' => total_score,
        'rag_status' => rag,
        'children' => []
      )
    end

    root_node = by_id[root_position_id.to_i]
    pos_rows.each do |p|
      next if p['id'].to_i == root_position_id.to_i
      pid = p['reports_to_position_id'] ? p['reports_to_position_id'].to_i : nil
      by_id[pid]['children'] << by_id[p['id'].to_i] if pid && by_id[pid]
    end

    # Prune deep empty branches (positions beyond Dept level with 0 KPIs in entire subtree) so tree stays clean with 117 districts
    prune = lambda do |node|
      node['children'] = node['children'].map { |c| prune.call(c) }.compact
      has_kpi_here = node['kpi_count'].to_i > 0 || !node['children'].empty? || node['depth'].to_i <= 1
      has_kpi_here ? node : nil
    end

    pruned_root = root_node ? prune.call(root_node) : nil
    { 'root' => pruned_root, 'total_kpis' => kpis.size, 'period_filter' => period_filter }
  end

  def self.create_target(db, data, actor:)
    fy = (data['fiscal_year'] || 2026).to_i
    code = data['code'].to_s.strip.upcase
    name = data['name'].to_s.strip
    pos_id = data['position_id'].to_i
    raise ArgumentError, 'Kode KPI, nama KPI, dan posisi pemilik wajib diisi.' if code.empty? || name.empty? || pos_id <= 0

    pos = db.query_one('SELECT * FROM positions WHERE id = ?', [pos_id])
    raise ArgumentError, 'Posisi tidak ditemukan.' unless pos

    polarity = (data['polarity'] || 'HIGHER_BETTER').to_s.upcase
    frequency = (data['frequency'] || 'MONTHLY').to_s.upcase
    aggregation = (data['aggregation'] || 'AVG').to_s.upcase
    perspective = (data['perspective'] || 'PLANNING_OPS').to_s.upcase
    raise ArgumentError, 'Polarity tidak valid.' unless POLARITIES.include?(polarity)
    raise ArgumentError, 'Frequency tidak valid.' unless FREQUENCIES.include?(frequency)
    raise ArgumentError, 'Aggregation tidak valid.' unless AGGREGATIONS.include?(aggregation)

    weight = (data['weight_pct'] || 0).to_f
    raise ArgumentError, 'Bobot harus antara 0 dan 100.' unless weight >= 0 && weight <= 100

    ptargets = data['period_targets'].is_a?(Hash) ? data['period_targets'] : {}
    loc_id = data['location_id'].to_s.strip.empty? ? pos['location_id'] : data['location_id'].to_i
    parent_kpi_id = data['parent_kpi_id'].to_s.strip.empty? ? nil : data['parent_kpi_id'].to_i

    id = db.insert('kpi_targets', {
      fiscal_year: fy,
      code: code,
      name: name,
      description: data['description'].to_s.strip,
      position_id: pos_id,
      org_unit_id: pos['org_unit_id'],
      location_id: loc_id,
      parent_kpi_id: parent_kpi_id,
      perspective: perspective,
      unit: (data['unit'].to_s.strip.empty? ? '%' : data['unit'].to_s.strip),
      polarity: polarity,
      frequency: frequency,
      aggregation: aggregation,
      weight_pct: weight,
      target_annual: (data['target_annual'] || 0).to_f,
      period_targets_json: JSON.generate(ptargets),
      score_cap: (data['score_cap'] || DEFAULT_CAP).to_f,
      threshold_green: (data['threshold_green'] || DEFAULT_GREEN).to_f,
      threshold_yellow: (data['threshold_yellow'] || DEFAULT_YELLOW).to_f,
      status: 'DRAFT',
      updated_by: actor ? actor['username'] : 'system'
    })

    row = db.query_one('SELECT * FROM kpi_targets WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'kpi_target', entity_id: id,
              summary: "Tambah KPI #{code} — #{name} (#{pos['code']})", after: row)
    row
  end

  def self.update_target(db, id, data, actor:)
    before = db.query_one('SELECT * FROM kpi_targets WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Target KPI tidak ditemukan.' unless before

    updates = {}
    %w[code name description perspective unit polarity frequency aggregation].each do |f|
      updates[f] = data[f].to_s.strip if data.key?(f) && !data[f].nil?
    end
    updates['code'] = updates['code'].upcase if updates['code']
    updates['polarity'] = updates['polarity'].upcase if updates['polarity']
    updates['frequency'] = updates['frequency'].upcase if updates['frequency']
    updates['aggregation'] = updates['aggregation'].upcase if updates['aggregation']
    updates['perspective'] = updates['perspective'].upcase if updates['perspective']

    if data.key?('position_id') && !data['position_id'].to_s.strip.empty?
      pos = db.query_one('SELECT * FROM positions WHERE id = ?', [data['position_id'].to_i])
      raise ArgumentError, 'Posisi tidak ditemukan.' unless pos
      updates['position_id'] = pos['id']
      updates['org_unit_id'] = pos['org_unit_id']
      updates['location_id'] = pos['location_id'] unless data.key?('location_id')
    end
    updates['parent_kpi_id'] = data['parent_kpi_id'].to_s.strip.empty? ? nil : data['parent_kpi_id'].to_i if data.key?('parent_kpi_id')
    updates['weight_pct'] = data['weight_pct'].to_f if data.key?('weight_pct')
    updates['target_annual'] = data['target_annual'].to_f if data.key?('target_annual')
    updates['score_cap'] = data['score_cap'].to_f if data.key?('score_cap')
    updates['threshold_green'] = data['threshold_green'].to_f if data.key?('threshold_green')
    updates['threshold_yellow'] = data['threshold_yellow'].to_f if data.key?('threshold_yellow')
    updates['period_targets_json'] = JSON.generate(data['period_targets']) if data['period_targets'].is_a?(Hash)
    updates['updated_by'] = actor ? actor['username'] : 'system'
    updates['updated_at'] = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')

    db.update('kpi_targets', id.to_i, updates)
    after = db.query_one('SELECT * FROM kpi_targets WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'kpi_target', entity_id: id,
              summary: "Ubah KPI #{after['code']} — #{after['name']}", before: before, after: after)
    after
  end

  def self.delete_target(db, id, actor:)
    before = db.query_one('SELECT * FROM kpi_targets WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Target KPI tidak ditemukan.' unless before
    db.execute('DELETE FROM kpi_targets WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'kpi_target', entity_id: id,
              summary: "Hapus KPI #{before['code']} — #{before['name']}", before: before)
    { 'ok' => true }
  end

  def self.submit_target_approval(db, id, actor:, comment: nil)
    k = db.query_one(<<~SQL, [id.to_i])
      SELECT k.*, pos.title AS position_title, pos.location_id AS pos_loc_id
      FROM kpi_targets k
      JOIN positions pos ON pos.id = k.position_id
      WHERE k.id = ?
    SQL
    raise ArgumentError, 'Target KPI tidak ditemukan.' unless k
    raise ArgumentError, "Target KPI sudah berstatus #{k['status']}." unless %w[DRAFT REVISION REJECTED].include?(k['status'])

    ap = Workflow.submit_request(
      db,
      doc_type: 'KPI_TARGET',
      entity_type: 'kpi_target',
      entity_id: k['id'],
      title: "Target KPI #{k['fiscal_year']}: #{k['code']} — #{k['name']}",
      summary: "Posisi: #{k['position_title']} | Target: #{k['target_annual']} #{k['unit']} | Bobot: #{k['weight_pct']}%",
      position_id: k['position_id'],
      location_id: k['location_id'] || k['pos_loc_id'],
      actor: actor,
      comment: comment
    )
    { 'kpi' => db.query_one('SELECT * FROM kpi_targets WHERE id = ?', [k['id']]), 'approval' => ap }
  end

  # --- Periodic Actuals ---

  def self.upsert_actual(db, data, actor:)
    kpi_id = data['kpi_target_id'].to_i
    period_key = data['period_key'].to_s.strip.upcase
    raise ArgumentError, 'kpi_target_id dan period_key wajib diisi.' if kpi_id <= 0 || period_key.empty?

    kpi = db.query_one('SELECT * FROM kpi_targets WHERE id = ?', [kpi_id])
    raise ArgumentError, 'Target KPI tidak ditemukan.' unless kpi

    fy = (data['fiscal_year'] || kpi['fiscal_year']).to_i
    pno = period_no_for(period_key)
    t_val = data['target_value'].to_s.strip.empty? ? period_target_value(kpi, period_key) : data['target_value'].to_f
    a_val = data['actual_value'].to_s.strip.empty? ? nil : data['actual_value'].to_f

    sc = compute_score(
      t_val, a_val,
      polarity: kpi['polarity'],
      weight_pct: kpi['weight_pct'],
      score_cap: kpi['score_cap'],
      threshold_green: kpi['threshold_green'],
      threshold_yellow: kpi['threshold_yellow']
    )

    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    existing = db.query_one(
      'SELECT * FROM kpi_actuals WHERE kpi_target_id = ? AND fiscal_year = ? AND period_key = ?',
      [kpi_id, fy, period_key]
    )

    payload = {
      target_value: t_val,
      actual_value: a_val,
      achievement_pct: sc['achievement_pct'],
      weighted_score: sc['weighted_score'],
      rag_status: sc['rag_status'],
      notes: data['notes'].to_s.strip,
      evidence_url: data['evidence_url'].to_s.strip,
      submitted_by: actor ? actor['username'] : 'system',
      updated_at: now_s
    }

    if existing
      db.update('kpi_actuals', existing['id'], payload)
      aid = existing['id']
      Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'kpi_actual', entity_id: aid,
                summary: "Input realisasi #{kpi['code']} (#{period_key}): #{a_val} / #{t_val} (#{sc['achievement_pct']}%)")
    else
      aid = db.insert('kpi_actuals', payload.merge(
        kpi_target_id: kpi_id, fiscal_year: fy, period_key: period_key, period_no: pno, status: 'DRAFT'
      ))
      Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'kpi_actual', entity_id: aid,
                summary: "Input realisasi #{kpi['code']} (#{period_key}): #{a_val} / #{t_val} (#{sc['achievement_pct']}%)")
    end

    db.query_one('SELECT * FROM kpi_actuals WHERE id = ?', [aid])
  end

  def self.submit_actual_approval(db, actual_id, actor:, comment: nil)
    act = db.query_one(<<~SQL, [actual_id.to_i])
      SELECT a.*, k.code AS kpi_code, k.name AS kpi_name, k.unit, k.position_id, k.location_id
      FROM kpi_actuals a
      JOIN kpi_targets k ON k.id = a.kpi_target_id
      WHERE a.id = ?
    SQL
    raise ArgumentError, 'Realisasi KPI tidak ditemukan.' unless act
    raise ArgumentError, 'Nilai aktual harus diisi sebelum diajukan.' if act['actual_value'].nil?
    raise ArgumentError, "Realisasi sudah berstatus #{act['status']}." unless %w[DRAFT REVISION REJECTED].include?(act['status'])

    ap = Workflow.submit_request(
      db,
      doc_type: 'KPI_ACTUAL',
      entity_type: 'kpi_actual',
      entity_id: act['id'],
      title: "Realisasi KPI #{act['kpi_code']} (#{act['period_key']}/#{act['fiscal_year']})",
      summary: "#{act['kpi_name']} — Aktual: #{act['actual_value']} #{act['unit']} vs Target: #{act['target_value']} (#{act['achievement_pct']}%)",
      position_id: act['position_id'],
      location_id: act['location_id'],
      actor: actor,
      comment: comment
    )
    { 'actual' => db.query_one('SELECT * FROM kpi_actuals WHERE id = ?', [act['id']]), 'approval' => ap }
  end

  # --- Scorecard Summary ---

  def self.scorecard(db, user: nil, fiscal_year: 2026, period_filter: 'YTD',
                     region: nil, mitra: nil, company: nil, district: nil)
    items = list_targets(
      db, user: user, fiscal_year: fiscal_year,
      region: region, mitra: mitra, company: company, district: district,
      period_filter: period_filter
    )

    with_score = items.reject { |i| i['eval']['achievement_pct'].nil? }
    green_cnt = items.count { |i| i['eval']['rag_status'] == 'GREEN' }
    yellow_cnt = items.count { |i| i['eval']['rag_status'] == 'YELLOW' }
    red_cnt = items.count { |i| i['eval']['rag_status'] == 'RED' }
    nodata_cnt = items.count { |i| i['eval']['rag_status'] == 'NO_DATA' }

    # Position scorecards (weighted sum per position)
    by_position = items.group_by { |i| i['position_id'] }.map do |pid, list|
      first = list.first
      total_w = list.sum { |x| x['weight_pct'].to_f }.round(1)
      scored = list.reject { |x| x['eval']['weighted_score'].nil? }
      w_sum = scored.empty? ? nil : scored.sum { |x| x['eval']['weighted_score'].to_f }.round(2)
      rag = if w_sum.nil?
              'NO_DATA'
            elsif w_sum >= DEFAULT_GREEN
              'GREEN'
            elsif w_sum >= DEFAULT_YELLOW
              'YELLOW'
            else
              'RED'
            end
      {
        'position_id' => pid,
        'position_code' => first['position_code'],
        'position_title' => first['position_title'],
        'position_level' => first['position_level'],
        'dept_name' => first['dept_name'],
        'district' => first['district'],
        'incumbents' => first['incumbents'],
        'kpi_count' => list.size,
        'total_weight' => total_w,
        'weighted_score' => w_sum,
        'rag_status' => rag
      }
    end.sort_by { |p| [p['weighted_score'].nil? ? -1 : p['weighted_score']] }.reverse

    by_department = items.group_by { |i| i['dept_id'] }.map do |did, list|
      sc = list.reject { |x| x['eval']['achievement_pct'].nil? }
      avg_ach = sc.empty? ? nil : (sc.sum { |x| x['eval']['achievement_pct'].to_f } / sc.size.to_f).round(2)
      {
        'dept_id' => did,
        'dept_name' => list.first['dept_name'],
        'dept_full_name' => list.first['dept_full_name'],
        'kpi_count' => list.size,
        'green' => list.count { |x| x['eval']['rag_status'] == 'GREEN' },
        'yellow' => list.count { |x| x['eval']['rag_status'] == 'YELLOW' },
        'red' => list.count { |x| x['eval']['rag_status'] == 'RED' },
        'no_data' => list.count { |x| x['eval']['rag_status'] == 'NO_DATA' },
        'avg_achievement' => avg_ach,
        'rag_status' => avg_ach.nil? ? 'NO_DATA' : (avg_ach >= DEFAULT_GREEN ? 'GREEN' : (avg_ach >= DEFAULT_YELLOW ? 'YELLOW' : 'RED'))
      }
    end

    avg_overall = with_score.empty? ? 0.0 : (with_score.sum { |x| x['eval']['achievement_pct'].to_f } / with_score.size.to_f).round(2)

    {
      'fiscal_year' => fiscal_year.to_i,
      'period_filter' => period_filter,
      'totals' => {
        'kpi_count' => items.size,
        'reported_count' => with_score.size,
        'avg_achievement' => avg_overall,
        'green' => green_cnt,
        'yellow' => yellow_cnt,
        'red' => red_cnt,
        'no_data' => nodata_cnt,
        'approved_targets' => items.count { |i| i['status'] == 'APPROVED' }
      },
      'by_department' => by_department,
      'by_position' => by_position,
      'top_kpis' => with_score.sort_by { |x| -x['eval']['achievement_pct'].to_f }.first(5),
      'bottom_kpis' => with_score.sort_by { |x| x['eval']['achievement_pct'].to_f }.first(5)
    }
  end

  # --- Excel / CSV Bulk Import (Targets & Actuals) ---

  def self.preview_target_import(db, parsed, fiscal_year: 2026)
    fy = (fiscal_year || 2026).to_i
    pos_by_code = db.query('SELECT id, code, title FROM positions WHERE is_active = 1').each_with_object({}) { |p, h| h[p['code'].upcase] = p }
    kpi_by_code = db.query('SELECT id, code FROM kpi_targets WHERE fiscal_year = ?', [fy]).each_with_object({}) { |k, h| h[k['code'].upcase] = k }
    batch_codes = {}
    (parsed['rows'] || []).each do |r|
      c = (r['code'] || r['kpi_code'] || '').strip.upcase
      batch_codes[c] = true unless c.empty?
    end

    preview = []
    valid_count = 0
    error_count = 0

    (parsed['rows'] || []).each do |r|
      code = (r['code'] || r['kpi_code'] || '').strip.upcase
      name = (r['name'] || r['kpi_name'] || '').strip
      pos_code = (r['position_code'] || r['kode_posisi'] || '').strip.upcase
      parent_code = (r['parent_kpi_code'] || r['parent_code'] || '').strip.upcase
      polarity = (r['polarity'] || 'HIGHER_BETTER').strip.upcase
      frequency = (r['frequency'] || 'MONTHLY').strip.upcase
      aggregation = (r['aggregation'] || 'AVG').strip.upcase
      perspective = (r['perspective'] || 'PLANNING_OPS').strip.upcase
      weight = (r['weight_pct'] || r['weight'] || '0').to_f
      target_ann = (r['target_annual'] || r['target'] || '0').to_f
      unit = (r['unit'] || '%').strip
      unit = '%' if unit.empty?

      errors = []
      errors << 'code kosong' if code.empty?
      errors << 'name kosong' if name.empty?
      errors << "position_code '#{pos_code}' tidak ditemukan" unless pos_by_code[pos_code]
      if !parent_code.empty? && !kpi_by_code[parent_code] && !batch_codes[parent_code]
        errors << "parent_kpi_code '#{parent_code}' tidak ditemukan"
      end
      errors << "polarity '#{polarity}' tidak valid" unless POLARITIES.include?(polarity)
      errors << "frequency '#{frequency}' tidak valid" unless FREQUENCIES.include?(frequency)
      errors << "aggregation '#{aggregation}' tidak valid" unless AGGREGATIONS.include?(aggregation)
      errors << 'weight_pct harus 0..100' unless weight >= 0 && weight <= 100

      action = errors.empty? ? (kpi_by_code[code] ? 'UPDATE' : 'CREATE') : 'ERROR'
      errors.empty? ? valid_count += 1 : error_count += 1

      preview << {
        'row' => r['_row'],
        'code' => code,
        'name' => name,
        'position_code' => pos_code,
        'parent_kpi_code' => parent_code,
        'perspective' => perspective,
        'unit' => unit,
        'polarity' => polarity,
        'frequency' => frequency,
        'aggregation' => aggregation,
        'weight_pct' => weight,
        'target_annual' => target_ann,
        'threshold_green' => r['threshold_green'].to_s.strip.empty? ? DEFAULT_GREEN : r['threshold_green'].to_f,
        'threshold_yellow' => r['threshold_yellow'].to_s.strip.empty? ? DEFAULT_YELLOW : r['threshold_yellow'].to_f,
        'score_cap' => r['score_cap'].to_s.strip.empty? ? DEFAULT_CAP : r['score_cap'].to_f,
        'action' => action,
        'errors' => errors
      }
    end

    {
      'mode' => 'targets',
      'fiscal_year' => fy,
      'total_rows' => preview.size,
      'valid_count' => valid_count,
      'error_count' => error_count,
      'preview' => preview
    }
  end

  def self.commit_target_import(db, parsed, fiscal_year: 2026, actor:)
    fy = (fiscal_year || 2026).to_i
    prev = preview_target_import(db, parsed, fiscal_year: fy)
    pos_by_code = db.query('SELECT id, code FROM positions WHERE is_active = 1').each_with_object({}) { |p, h| h[p['code'].upcase] = p['id'] }

    created = 0
    updated = 0
    skipped = 0
    parent_links = []

    # First pass: create/update targets
    prev['preview'].each do |item|
      if item['action'] == 'ERROR'
        skipped += 1
        next
      end
      existing = db.query_one('SELECT id FROM kpi_targets WHERE fiscal_year = ? AND upper(code) = ?', [fy, item['code']])
      payload = {
        'fiscal_year' => fy,
        'code' => item['code'],
        'name' => item['name'],
        'position_id' => pos_by_code[item['position_code']],
        'perspective' => item['perspective'],
        'unit' => item['unit'],
        'polarity' => item['polarity'],
        'frequency' => item['frequency'],
        'aggregation' => item['aggregation'],
        'weight_pct' => item['weight_pct'],
        'target_annual' => item['target_annual'],
        'threshold_green' => item['threshold_green'],
        'threshold_yellow' => item['threshold_yellow'],
        'score_cap' => item['score_cap']
      }
      if existing
        update_target(db, existing['id'], payload, actor: actor)
        updated += 1
      else
        create_target(db, payload, actor: actor)
        created += 1
      end
      parent_links << [item['code'], item['parent_kpi_code']] unless item['parent_kpi_code'].empty?
    end

    # Second pass: resolve parent_kpi_id links
    kpi_by_code = db.query('SELECT id, code FROM kpi_targets WHERE fiscal_year = ?', [fy]).each_with_object({}) { |k, h| h[k['code'].upcase] = k['id'] }
    parent_links.each do |child_code, pcode|
      cid = kpi_by_code[child_code]
      pid = kpi_by_code[pcode]
      db.update('kpi_targets', cid, { parent_kpi_id: pid }) if cid && pid && cid != pid
    end

    Audit.log(db, actor: actor, action: 'IMPORT', entity_type: 'kpi_target',
              summary: "Import Target KPI FY #{fy}: #{created} baru, #{updated} update, #{skipped} dilewati")
    { 'created' => created, 'updated' => updated, 'skipped' => skipped, 'total' => prev['total_rows'] }
  end

  def self.preview_actual_import(db, parsed, fiscal_year: 2026)
    fy = (fiscal_year || 2026).to_i
    kpi_by_code = db.query('SELECT * FROM kpi_targets WHERE fiscal_year = ?', [fy]).each_with_object({}) { |k, h| h[k['code'].upcase] = k }

    preview = []
    valid_count = 0
    error_count = 0

    (parsed['rows'] || []).each do |r|
      kcode = (r['kpi_code'] || r['code'] || '').strip.upcase
      pkey = (r['period_key'] || r['periode'] || '').strip.upcase
      act_s = (r['actual_value'] || r['actual'] || '').strip
      tgt_s = (r['target_value'] || r['target'] || '').strip
      errors = []

      kpi = kpi_by_code[kcode]
      errors << "kpi_code '#{kcode}' tidak ditemukan di FY #{fy}" unless kpi
      errors << 'period_key kosong (contoh: M01, Q1, S1, FY)' if pkey.empty?
      errors << 'actual_value kosong' if act_s.empty?

      sc = if errors.empty?
             tv = tgt_s.empty? ? period_target_value(kpi, pkey) : tgt_s.to_f
             compute_score(tv, act_s.to_f, polarity: kpi['polarity'], weight_pct: kpi['weight_pct'],
                           score_cap: kpi['score_cap'], threshold_green: kpi['threshold_green'], threshold_yellow: kpi['threshold_yellow'])
           else
             {}
           end

      errors.empty? ? valid_count += 1 : error_count += 1
      preview << {
        'row' => r['_row'],
        'kpi_code' => kcode,
        'kpi_name' => kpi ? kpi['name'] : '',
        'period_key' => pkey,
        'target_value' => tgt_s.empty? ? (kpi ? period_target_value(kpi, pkey) : nil) : tgt_s.to_f,
        'actual_value' => act_s.empty? ? nil : act_s.to_f,
        'achievement_pct' => sc['achievement_pct'],
        'rag_status' => sc['rag_status'],
        'notes' => (r['notes'] || r['catatan'] || '').strip,
        'evidence_url' => (r['evidence_url'] || '').strip,
        'action' => errors.empty? ? 'UPSERT' : 'ERROR',
        'errors' => errors
      }
    end

    {
      'mode' => 'actuals',
      'fiscal_year' => fy,
      'total_rows' => preview.size,
      'valid_count' => valid_count,
      'error_count' => error_count,
      'preview' => preview
    }
  end

  def self.commit_actual_import(db, parsed, fiscal_year: 2026, actor:)
    fy = (fiscal_year || 2026).to_i
    prev = preview_actual_import(db, parsed, fiscal_year: fy)
    kpi_by_code = db.query('SELECT id, code FROM kpi_targets WHERE fiscal_year = ?', [fy]).each_with_object({}) { |k, h| h[k['code'].upcase] = k['id'] }

    saved = 0
    skipped = 0
    prev['preview'].each do |item|
      if item['action'] == 'ERROR'
        skipped += 1
        next
      end
      upsert_actual(db, {
        'kpi_target_id' => kpi_by_code[item['kpi_code']],
        'fiscal_year' => fy,
        'period_key' => item['period_key'],
        'target_value' => item['target_value'],
        'actual_value' => item['actual_value'],
        'notes' => item['notes'],
        'evidence_url' => item['evidence_url']
      }, actor: actor)
      saved += 1
    end

    Audit.log(db, actor: actor, action: 'IMPORT', entity_type: 'kpi_actual',
              summary: "Import Realisasi KPI FY #{fy}: #{saved} tersimpan, #{skipped} dilewati")
    { 'saved' => saved, 'skipped' => skipped, 'total' => prev['total_rows'] }
  end

  def self.export_csv(db, user:, fiscal_year: 2026, period_filter: 'YTD', region: nil, mitra: nil, company: nil, district: nil)
    items = list_targets(
      db, user: user, fiscal_year: fiscal_year,
      region: region, mitra: mitra, company: company, district: district,
      period_filter: period_filter
    )
    CSV.generate do |csv|
      csv << %w[fiscal_year code name position_code position_title department region district perspective unit polarity frequency weight_pct target_annual period_filter period_target period_actual achievement_pct weighted_score rag_status target_status]
      items.each do |k|
        ev = k['eval']
        csv << [
          k['fiscal_year'], k['code'], k['name'], k['position_code'], k['position_title'],
          k['dept_name'], k['region'], k['district'], k['perspective'], k['unit'], k['polarity'],
          k['frequency'], k['weight_pct'], k['target_annual'], ev['period_filter'],
          ev['target_value'], ev['actual_value'], ev['achievement_pct'], ev['weighted_score'],
          ev['rag_status'], k['status']
        ]
      end
    end
  end
end
