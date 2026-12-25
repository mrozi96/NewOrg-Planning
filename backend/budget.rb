# frozen_string_literal: true
require 'csv'
require 'time'
require_relative 'audit'
require_relative 'auth'
require_relative 'workflow'

module Budget
  TYPES = %w[OPEX CAPEX].freeze
  CATEGORIES = [
    'Survei & Pemetaan',
    'Hardware GIS/GPS/Drone',
    'Lisensi FMIS/Software',
    'Operasional Mandah',
    'Monitoring TMA Gambut',
    'Inventarisasi & PSP',
    'Konsultansi & Modeling',
    'Perjalanan Dinas & Pelatihan',
    'Lain-lain Operasional'
  ].freeze

  # Real-time committed / actual / available calculation for a single budget_line
  def self.line_usage(db, budget_line_id, exclude_pr_id: nil)
    bid = budget_line_id.to_i
    b = db.query_one('SELECT * FROM budget_lines WHERE id = ?', [bid])
    return nil unless b

    pr_sql = "SELECT COALESCE(SUM(total_amount), 0) AS s FROM purchase_requests WHERE budget_line_id = ? AND status IN ('SUBMITTED', 'IN_REVIEW', 'APPROVED')"
    pr_params = [bid]
    if exclude_pr_id && exclude_pr_id.to_i > 0
      pr_sql += ' AND id != ?'
      pr_params << exclude_pr_id.to_i
    end
    committed_pr = db.query_one(pr_sql, pr_params)['s'].to_f

    po_comm = db.query_one(
      "SELECT COALESCE(SUM(CASE WHEN po_amount > received_amount THEN po_amount - received_amount ELSE 0 END), 0) AS s " \
      "FROM purchase_orders WHERE budget_line_id = ? AND status IN ('ISSUED', 'PARTIAL_RECEIVED')",
      [bid]
    )['s'].to_f

    actual_po = db.query_one(
      "SELECT COALESCE(SUM(received_amount), 0) AS s FROM purchase_orders WHERE budget_line_id = ? AND status IN ('PARTIAL_RECEIVED', 'RECEIVED', 'CLOSED')",
      [bid]
    )['s'].to_f

    actual_direct = db.query_one(
      'SELECT COALESCE(SUM(actual_direct), 0) AS s FROM budget_monthly WHERE budget_line_id = ?',
      [bid]
    )['s'].to_f

    committed = (committed_pr + po_comm).round(0)
    actual = (actual_po + actual_direct).round(0)
    annual = b['annual_budget'].to_f
    available = (annual - committed - actual).round(0)
    util = annual > 0 ? (((committed + actual) / annual) * 100.0).round(1) : 0.0

    {
      'budget_line_id' => bid,
      'status' => b['status'],
      'annual_budget' => annual,
      'committed_amount' => committed,
      'actual_amount' => actual,
      'available_amount' => available,
      'utilization_pct' => util
    }
  end

  def self.list_lines(db, user: nil, fiscal_year: 2026, budget_type: nil, org_unit_id: nil,
                      region: nil, mitra: nil, company: nil, district: nil, status: nil, q: nil)
    fy = fiscal_year.to_i
    where = ['b.fiscal_year = ?']
    params = [fy]

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    if budget_type && !budget_type.to_s.strip.empty?
      where << 'b.budget_type = ?'
      params << budget_type.to_s.strip.upcase
    end
    if status && !status.to_s.strip.empty?
      where << 'b.status = ?'
      params << status.to_s.strip.upcase
    end
    { 'region' => region, 'mitra' => mitra, 'company' => company, 'district' => district }.each do |k, v|
      next if v.nil? || v.to_s.strip.empty?
      where << "l.#{k} = ?"
      params << v.to_s.strip
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(b.code) LIKE ? OR lower(b.title) LIKE ? OR lower(b.category) LIKE ? OR lower(COALESCE(b.coa_code, \'\')) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like, like)
    end

    rows = db.query(<<~SQL, params)
      SELECT b.*,
             ou.code AS org_unit_code, ou.name AS org_unit_name, ou.short_name AS org_unit_short,
             l.code AS location_code, l.region, l.mitra, l.company, l.district, l.is_hq,
             COALESCE((SELECT SUM(pr.total_amount) FROM purchase_requests pr WHERE pr.budget_line_id = b.id AND pr.status IN ('SUBMITTED', 'IN_REVIEW', 'APPROVED')), 0) AS committed_pr,
             COALESCE((SELECT SUM(CASE WHEN po.po_amount > po.received_amount THEN po.po_amount - po.received_amount ELSE 0 END) FROM purchase_orders po WHERE po.budget_line_id = b.id AND po.status IN ('ISSUED', 'PARTIAL_RECEIVED')), 0) AS committed_po,
             COALESCE((SELECT SUM(po.received_amount) FROM purchase_orders po WHERE po.budget_line_id = b.id AND po.status IN ('PARTIAL_RECEIVED', 'RECEIVED', 'CLOSED')), 0) AS actual_po,
             COALESCE((SELECT SUM(bm.actual_direct) FROM budget_monthly bm WHERE bm.budget_line_id = b.id), 0) AS actual_direct
      FROM budget_lines b
      JOIN org_units ou ON ou.id = b.org_unit_id
      LEFT JOIN locations l ON l.id = b.location_id
      WHERE #{where.join(' AND ')}
      ORDER BY b.budget_type, b.code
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

    # Bulk-load monthly rows
    line_ids = rows.map { |r| r['id'].to_i }
    monthly_by_line = if line_ids.empty?
                        {}
                      else
                        db.query("SELECT * FROM budget_monthly WHERE budget_line_id IN (#{line_ids.join(',')}) ORDER BY month_no")
                          .group_by { |m| m['budget_line_id'].to_i }
                      end

    rows.each do |r|
      dept = find_dept.call(r['org_unit_id'])
      r['dept_id'] = dept ? dept['id'] : r['org_unit_id']
      r['dept_name'] = dept ? (dept['short_name'] || dept['name']) : r['org_unit_name']
      r['committed_amount'] = (r['committed_pr'].to_f + r['committed_po'].to_f).round(0)
      r['actual_amount'] = (r['actual_po'].to_f + r['actual_direct'].to_f).round(0)
      r['annual_budget'] = r['annual_budget'].to_f.round(0)
      r['available_amount'] = (r['annual_budget'] - r['committed_amount'] - r['actual_amount']).round(0)
      r['utilization_pct'] = r['annual_budget'] > 0 ? (((r['committed_amount'] + r['actual_amount']) / r['annual_budget']) * 100.0).round(1) : 0.0
      r['monthly'] = monthly_by_line[r['id'].to_i] || []
    end

    if org_unit_id && !org_unit_id.to_s.empty?
      oid = org_unit_id.to_i
      rows = rows.select { |r| r['org_unit_id'].to_i == oid || r['dept_id'].to_i == oid }
    end

    total_budget = rows.sum { |r| r['annual_budget'].to_f }
    total_approved = rows.select { |r| r['status'] == 'APPROVED' }.sum { |r| r['annual_budget'].to_f }
    total_committed = rows.sum { |r| r['committed_amount'].to_f }
    total_actual = rows.sum { |r| r['actual_amount'].to_f }
    total_avail = total_budget - total_committed - total_actual

    totals = {
      'line_count' => rows.size,
      'annual_budget' => total_budget.round(0),
      'approved_budget' => total_approved.round(0),
      'opex_budget' => rows.select { |r| r['budget_type'] == 'OPEX' }.sum { |r| r['annual_budget'].to_f }.round(0),
      'capex_budget' => rows.select { |r| r['budget_type'] == 'CAPEX' }.sum { |r| r['annual_budget'].to_f }.round(0),
      'committed_amount' => total_committed.round(0),
      'actual_amount' => total_actual.round(0),
      'available_amount' => total_avail.round(0),
      'utilization_pct' => total_budget > 0 ? (((total_committed + total_actual) / total_budget) * 100.0).round(1) : 0.0
    }

    by_dept = rows.group_by { |r| r['dept_name'] }.map do |dname, arr|
      b = arr.sum { |x| x['annual_budget'].to_f }
      c = arr.sum { |x| x['committed_amount'].to_f }
      a = arr.sum { |x| x['actual_amount'].to_f }
      {
        'dept_name' => dname,
        'lines' => arr.size,
        'opex' => arr.select { |x| x['budget_type'] == 'OPEX' }.sum { |x| x['annual_budget'].to_f }.round(0),
        'capex' => arr.select { |x| x['budget_type'] == 'CAPEX' }.sum { |x| x['annual_budget'].to_f }.round(0),
        'annual_budget' => b.round(0),
        'committed_amount' => c.round(0),
        'actual_amount' => a.round(0),
        'available_amount' => (b - c - a).round(0),
        'utilization_pct' => b > 0 ? (((c + a) / b) * 100.0).round(1) : 0.0
      }
    end

    by_region = rows.group_by { |r| r['region'] || 'HQ' }.map do |rname, arr|
      b = arr.sum { |x| x['annual_budget'].to_f }
      c = arr.sum { |x| x['committed_amount'].to_f }
      a = arr.sum { |x| x['actual_amount'].to_f }
      {
        'region' => rname,
        'lines' => arr.size,
        'annual_budget' => b.round(0),
        'committed_amount' => c.round(0),
        'actual_amount' => a.round(0),
        'available_amount' => (b - c - a).round(0),
        'utilization_pct' => b > 0 ? (((c + a) / b) * 100.0).round(1) : 0.0
      }
    end

    {
      'fiscal_year' => fy,
      'categories' => CATEGORIES,
      'totals' => totals,
      'by_department' => by_dept,
      'by_region' => by_region,
      'items' => rows
    }
  end

  def self.create_line(db, data, actor:)
    code = data['code'].to_s.strip.upcase
    btype = (data['budget_type'] || 'OPEX').to_s.strip.upcase
    title = data['title'].to_s.strip
    category = data['category'].to_s.strip
    ou_id = data['org_unit_id'].to_i
    fy = (data['fiscal_year'] || 2026).to_i

    raise ArgumentError, 'Kode, tipe (OPEX/CAPEX), unit organisasi, kategori, dan judul wajib diisi.' if code.empty? || title.empty? || category.empty? || ou_id <= 0
    raise ArgumentError, 'budget_type harus OPEX atau CAPEX.' unless TYPES.include?(btype)

    annual = data['annual_budget'].to_f
    raise ArgumentError, 'annual_budget tidak boleh negatif.' if annual < 0

    id = db.insert('budget_lines', {
      code: code,
      fiscal_year: fy,
      budget_type: btype,
      org_unit_id: ou_id,
      location_id: blank_int(data['location_id']),
      coa_code: blank_str(data['coa_code']),
      category: category,
      title: title,
      description: blank_str(data['description']),
      annual_budget: annual.round(0),
      status: 'DRAFT',
      created_by: actor ? actor['username'] : 'system',
      updated_by: actor ? actor['username'] : 'system'
    })

    if data['monthly'].is_a?(Array) && data['monthly'].size == 12
      save_monthly_rows(db, id, data['monthly'])
    else
      distribute_monthly(db, id, annual.round(0))
    end

    after = db.query_one('SELECT * FROM budget_lines WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'budget_line', entity_id: id,
              summary: "Buat budget #{code} (#{btype}) Rp #{annual.round(0)} — #{title}", after: after)
    after
  end

  def self.update_line(db, id, data, actor:)
    before = db.query_one('SELECT * FROM budget_lines WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Budget line tidak ditemukan.' unless before
    if before['status'] == 'APPROVED' && actor && !%w[super_admin finance].include?(actor['role'])
      raise ArgumentError, 'Budget yang sudah APPROVED hanya dapat diubah oleh Finance atau Super Admin.'
    end

    updates = {
      updated_by: actor ? actor['username'] : 'system',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }
    updates[:budget_type] = data['budget_type'].to_s.strip.upcase if data.key?('budget_type') && TYPES.include?(data['budget_type'].to_s.strip.upcase)
    updates[:org_unit_id] = data['org_unit_id'].to_i if data.key?('org_unit_id') && data['org_unit_id'].to_i > 0
    updates[:location_id] = blank_int(data['location_id']) if data.key?('location_id')
    updates[:coa_code] = blank_str(data['coa_code']) if data.key?('coa_code')
    updates[:category] = data['category'].to_s.strip if data.key?('category') && !data['category'].to_s.strip.empty?
    updates[:title] = data['title'].to_s.strip if data.key?('title') && !data['title'].to_s.strip.empty?
    updates[:description] = blank_str(data['description']) if data.key?('description')
    if data.key?('annual_budget')
      amt = data['annual_budget'].to_f
      raise ArgumentError, 'annual_budget tidak boleh negatif.' if amt < 0
      updates[:annual_budget] = amt.round(0)
    end

    db.update('budget_lines', id.to_i, updates)
    if data['monthly'].is_a?(Array) && data['monthly'].size == 12
      save_monthly_rows(db, id.to_i, data['monthly'])
    elsif data.key?('annual_budget') && data['annual_budget'].to_f.round(0) != before['annual_budget'].to_f.round(0)
      distribute_monthly(db, id.to_i, updates[:annual_budget])
    end

    after = db.query_one('SELECT * FROM budget_lines WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'budget_line', entity_id: id.to_i,
              summary: "Update budget #{after['code']} Rp #{after['annual_budget']}", before: before, after: after)
    after
  end

  def self.delete_line(db, id, actor:)
    before = db.query_one('SELECT * FROM budget_lines WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Budget line tidak ditemukan.' unless before
    pr_cnt = db.query_one('SELECT COUNT(*) AS c FROM purchase_requests WHERE budget_line_id = ?', [id.to_i])['c'].to_i
    raise ArgumentError, 'Budget line sudah digunakan oleh PR dan tidak dapat dihapus.' if pr_cnt > 0
    db.execute('DELETE FROM budget_lines WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'budget_line', entity_id: id.to_i,
              summary: "Hapus budget #{before['code']}", before: before)
    { 'ok' => true }
  end

  def self.save_monthly(db, line_id, months, actor:)
    b = db.query_one('SELECT * FROM budget_lines WHERE id = ?', [line_id.to_i])
    raise ArgumentError, 'Budget line tidak ditemukan.' unless b
    raise ArgumentError, 'Data bulanan harus berisi array 1..12.' unless months.is_a?(Array) && !months.empty?

    save_monthly_rows(db, line_id.to_i, months)
    total_plan = db.query_one('SELECT COALESCE(SUM(plan_amount), 0) AS s FROM budget_monthly WHERE budget_line_id = ?', [line_id.to_i])['s'].to_f.round(0)
    db.update('budget_lines', line_id.to_i, {
      annual_budget: total_plan,
      updated_by: actor ? actor['username'] : 'system',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    })
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'budget_line', entity_id: line_id.to_i,
              summary: "Update rencana bulanan #{b['code']} (total Rp #{total_plan})")
    {
      'item' => db.query_one('SELECT * FROM budget_lines WHERE id = ?', [line_id.to_i]),
      'monthly' => db.query('SELECT * FROM budget_monthly WHERE budget_line_id = ? ORDER BY month_no', [line_id.to_i])
    }
  end

  def self.submit_for_approval(db, id, actor:, comment: nil)
    b = db.query_one(<<~SQL, [id.to_i])
      SELECT b.*, ou.name AS org_unit_name
      FROM budget_lines b
      JOIN org_units ou ON ou.id = b.org_unit_id
      WHERE b.id = ?
    SQL
    raise ArgumentError, 'Budget line tidak ditemukan.' unless b
    raise ArgumentError, "Budget sudah berstatus #{b['status']}." unless %w[DRAFT REVISION REJECTED].include?(b['status'])

    doc_type = b['budget_type'] == 'CAPEX' ? 'BUDGET_CAPEX' : 'BUDGET_OPEX'
    ap = Workflow.submit_request(
      db,
      doc_type: doc_type,
      entity_type: 'budget_line',
      entity_id: b['id'],
      title: "Budget #{b['budget_type']} FY#{b['fiscal_year']}: #{b['code']} — #{b['title']}",
      summary: "Unit: #{b['org_unit_name']} | Kategori: #{b['category']} | Pagu: Rp #{b['annual_budget'].to_i}",
      amount: b['annual_budget'].to_f,
      location_id: b['location_id'],
      actor: actor,
      comment: comment
    )
    { 'budget' => db.query_one('SELECT * FROM budget_lines WHERE id = ?', [b['id']]), 'approval' => ap }
  end

  # --- CSV / XLSX Import ---

  def self.preview_import(db, parsed, fiscal_year: 2026)
    fy = fiscal_year.to_i
    ou_by_code = db.query('SELECT id, code, name FROM org_units WHERE is_active = 1').each_with_object({}) { |u, h| h[u['code'].upcase] = u }
    loc_by_code = db.query('SELECT id, code FROM locations WHERE is_active = 1').each_with_object({}) { |l, h| h[l['code'].upcase] = l }
    existing = db.query('SELECT code FROM budget_lines').each_with_object({}) { |b, h| h[b['code'].upcase] = true }

    preview = []
    valid_count = 0
    error_count = 0

    (parsed['rows'] || []).each do |r|
      code = (r['code'] || r['kode'] || '').strip.upcase
      btype = (r['budget_type'] || r['tipe'] || 'OPEX').strip.upcase
      ou_code = (r['org_unit_code'] || r['unit_code'] || '').strip.upcase
      loc_code = (r['location_code'] || r['kode_lokasi'] || '').strip.upcase
      category = (r['category'] || r['kategori'] || 'Lain-lain Operasional').strip
      title = (r['title'] || r['uraian'] || r['nama'] || '').strip
      coa = (r['coa_code'] || r['coa'] || '').strip

      months = (1..12).map do |m|
        k = format('m%02d', m)
        r.key?(k) && !r[k].to_s.strip.empty? ? r[k].to_f : nil
      end
      has_months = months.any? { |x| !x.nil? }
      annual = has_months ? months.sum { |x| x.to_f } : (r['annual_budget'] || r['budget'] || 0).to_f

      errors = []
      errors << 'code kosong' if code.empty?
      errors << 'title/uraian kosong' if title.empty?
      errors << "budget_type '#{btype}' harus OPEX atau CAPEX" unless TYPES.include?(btype)
      errors << "org_unit_code '#{ou_code}' tidak ditemukan" unless ou_by_code[ou_code]
      errors << "location_code '#{loc_code}' tidak ditemukan" if !loc_code.empty? && !loc_by_code[loc_code]
      errors << 'annual_budget tidak boleh negatif' if annual < 0

      action = errors.empty? ? (existing[code] ? 'UPDATE' : 'CREATE') : 'ERROR'
      errors.empty? ? valid_count += 1 : error_count += 1

      preview << {
        'row' => r['_row'],
        'code' => code,
        'budget_type' => btype,
        'org_unit_code' => ou_code,
        'location_code' => loc_code,
        'coa_code' => coa,
        'category' => category,
        'title' => title,
        'description' => r['description'].to_s.strip,
        'annual_budget' => annual.round(0),
        'monthly' => has_months ? months.each_with_index.map { |v, i| { 'month_no' => i + 1, 'plan_amount' => v.to_f.round(0) } } : nil,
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

  def self.commit_import(db, parsed, fiscal_year: 2026, actor:)
    fy = fiscal_year.to_i
    prev = preview_import(db, parsed, fiscal_year: fy)
    ou_by_code = db.query('SELECT id, code FROM org_units WHERE is_active = 1').each_with_object({}) { |u, h| h[u['code'].upcase] = u['id'].to_i }
    loc_by_code = db.query('SELECT id, code FROM locations WHERE is_active = 1').each_with_object({}) { |l, h| h[l['code'].upcase] = l['id'].to_i }

    created = 0
    updated = 0
    skipped = 0
    prev['preview'].each do |item|
      if item['action'] == 'ERROR'
        skipped += 1
        next
      end
      existing = db.query_one('SELECT id FROM budget_lines WHERE upper(code) = ?', [item['code']])
      payload = {
        'code' => item['code'],
        'fiscal_year' => fy,
        'budget_type' => item['budget_type'],
        'org_unit_id' => ou_by_code[item['org_unit_code']],
        'location_id' => item['location_code'].empty? ? nil : loc_by_code[item['location_code']],
        'coa_code' => item['coa_code'],
        'category' => item['category'],
        'title' => item['title'],
        'description' => item['description'],
        'annual_budget' => item['annual_budget'],
        'monthly' => item['monthly']
      }
      if existing
        update_line(db, existing['id'], payload, actor: actor)
        updated += 1
      else
        create_line(db, payload, actor: actor)
        created += 1
      end
    end

    Audit.log(db, actor: actor, action: 'IMPORT', entity_type: 'budget_line',
              summary: "Import budget FY#{fy}: #{created} baru, #{updated} update, #{skipped} dilewati")
    { 'created' => created, 'updated' => updated, 'skipped' => skipped, 'total' => prev['total_rows'] }
  end

  def self.export_csv(db, user: nil, fiscal_year: 2026, **filters)
    data = list_lines(db, user: user, fiscal_year: fiscal_year, **filters)
    CSV.generate do |csv|
      csv << %w[code fiscal_year budget_type dept_name org_unit_code region district coa_code category title status annual_budget committed_amount actual_amount available_amount utilization_pct]
      (data['items'] || []).each do |r|
        csv << [
          r['code'], r['fiscal_year'], r['budget_type'], r['dept_name'], r['org_unit_code'],
          r['region'], r['district'], r['coa_code'], r['category'], r['title'], r['status'],
          r['annual_budget'], r['committed_amount'], r['actual_amount'], r['available_amount'], r['utilization_pct']
        ]
      end
    end
  end

  def self.distribute_monthly(db, line_id, annual)
    per_mo = (annual.to_f / 12.0).round(0)
    stmts = ['BEGIN TRANSACTION;']
    (1..12).each do |m|
      val = m == 12 ? (annual.to_f - per_mo * 11).round(0) : per_mo
      stmts << "INSERT INTO budget_monthly (budget_line_id, month_no, plan_amount, actual_direct) VALUES (#{line_id.to_i}, #{m}, #{val}, 0) " \
               "ON CONFLICT(budget_line_id, month_no) DO UPDATE SET plan_amount = #{val};"
    end
    stmts << 'COMMIT;'
    db.exec_script(stmts.join("\n"))
  end

  def self.save_monthly_rows(db, line_id, months)
    stmts = ['BEGIN TRANSACTION;']
    months.each do |m|
      mno = (m['month_no'] || m[:month_no]).to_i
      next unless (1..12).cover?(mno)
      plan = (m['plan_amount'] || m[:plan_amount] || 0).to_f.round(0)
      act = m.key?('actual_direct') || m.key?(:actual_direct) ? (m['actual_direct'] || m[:actual_direct]).to_f.round(0) : nil
      if act.nil?
        stmts << "INSERT INTO budget_monthly (budget_line_id, month_no, plan_amount, actual_direct) VALUES (#{line_id.to_i}, #{mno}, #{plan}, 0) " \
                 "ON CONFLICT(budget_line_id, month_no) DO UPDATE SET plan_amount = #{plan};"
      else
        stmts << "INSERT INTO budget_monthly (budget_line_id, month_no, plan_amount, actual_direct) VALUES (#{line_id.to_i}, #{mno}, #{plan}, #{act}) " \
                 "ON CONFLICT(budget_line_id, month_no) DO UPDATE SET plan_amount = #{plan}, actual_direct = #{act};"
      end
    end
    stmts << 'COMMIT;'
    db.exec_script(stmts.join("\n"))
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
