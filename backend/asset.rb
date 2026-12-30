# frozen_string_literal: true
require 'csv'
require 'date'
require 'time'
require_relative 'audit'
require_relative 'auth'
require_relative 'workflow'

module Asset
  CONDITIONS = %w[GOOD MINOR_DAMAGE MAJOR_DAMAGE LOST DISPOSED].freeze
  STATUSES = %w[ACTIVE IN_MAINTENANCE IDLE IN_TRANSFER DISPOSED].freeze
  LOG_TYPES = %w[CALIBRATION MAINTENANCE AUDIT TRANSFER NOTE].freeze
  TRANSFER_TYPES = %w[TRANSFER DISPOSAL WRITE_OFF].freeze

  # --- Master Kategori Aset (Dynamic, zero hardcode) ---

  def self.list_categories(db, include_inactive: false)
    where = include_inactive ? '' : 'WHERE c.is_active = 1'
    db.query(<<~SQL)
      SELECT c.*,
             (SELECT COUNT(*) FROM assets a WHERE a.category_id = c.id) AS asset_count
      FROM asset_categories c
      #{where}
      ORDER BY c.sort_order, c.name
    SQL
  end

  def self.create_category(db, data, actor:)
    code = data['code'].to_s.strip.upcase.gsub(/\s+/, '_')
    name = data['name'].to_s.strip
    raise ArgumentError, 'Kode dan nama kategori aset wajib diisi.' if code.empty? || name.empty?
    prefix = (data['code_prefix'].to_s.strip.empty? ? code[0, 3] : data['code_prefix'].to_s.strip).upcase
    life = (data['default_useful_life_yr'] || 5).to_i
    cal_mo = (data['default_calibration_months'] || 12).to_i

    id = db.insert('asset_categories', {
      code: code,
      name: name,
      code_prefix: prefix,
      default_useful_life_yr: life > 0 ? life : 5,
      requires_calibration: truthy?(data['requires_calibration']) ? 1 : 0,
      default_calibration_months: cal_mo > 0 ? cal_mo : 12,
      sort_order: (data['sort_order'] || 50).to_i,
      is_active: 1,
      notes: blank_str(data['notes']),
      updated_by: actor ? actor['username'] : 'system'
    })
    row = db.query_one('SELECT * FROM asset_categories WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'asset_category', entity_id: id,
              summary: "Tambah kategori aset #{code} — #{name}", after: row)
    row
  end

  def self.update_category(db, id, data, actor:)
    before = db.query_one('SELECT * FROM asset_categories WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Kategori aset tidak ditemukan.' unless before

    updates = {
      updated_by: actor ? actor['username'] : 'system',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }
    updates[:code] = data['code'].to_s.strip.upcase.gsub(/\s+/, '_') if data.key?('code') && !data['code'].to_s.strip.empty?
    updates[:name] = data['name'].to_s.strip if data.key?('name') && !data['name'].to_s.strip.empty?
    updates[:code_prefix] = data['code_prefix'].to_s.strip.upcase if data.key?('code_prefix') && !data['code_prefix'].to_s.strip.empty?
    updates[:default_useful_life_yr] = [data['default_useful_life_yr'].to_i, 1].max if data.key?('default_useful_life_yr')
    updates[:requires_calibration] = truthy?(data['requires_calibration']) ? 1 : 0 if data.key?('requires_calibration')
    updates[:default_calibration_months] = [data['default_calibration_months'].to_i, 1].max if data.key?('default_calibration_months')
    updates[:sort_order] = data['sort_order'].to_i if data.key?('sort_order')
    updates[:is_active] = truthy?(data['is_active']) ? 1 : 0 if data.key?('is_active')
    updates[:notes] = blank_str(data['notes']) if data.key?('notes')

    db.update('asset_categories', id.to_i, updates)
    after = db.query_one('SELECT * FROM asset_categories WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'asset_category', entity_id: id.to_i,
              summary: "Update kategori aset #{after['code']}", before: before, after: after)
    after
  end

  def self.delete_category(db, id, actor:)
    before = db.query_one('SELECT * FROM asset_categories WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Kategori aset tidak ditemukan.' unless before
    cnt = db.query_one('SELECT COUNT(*) AS c FROM assets WHERE category_id = ?', [id.to_i])['c'].to_i
    if cnt > 0
      raise ArgumentError, "Kategori #{before['code']} masih dipakai oleh #{cnt} aset. Nonaktifkan saja bila tidak ingin dipakai lagi."
    end
    db.execute('DELETE FROM asset_categories WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'asset_category', entity_id: id.to_i,
              summary: "Hapus kategori aset #{before['code']}", before: before)
    { 'ok' => true }
  end

  # --- Register Aset ---

  def self.generate_asset_code(db, category_id)
    cat = db.query_one('SELECT code_prefix FROM asset_categories WHERE id = ?', [category_id.to_i])
    prefix = cat ? cat['code_prefix'].to_s.upcase : 'AST'
    yr = Time.now.strftime('%Y')
    base = "AST-#{prefix}-#{yr}-"
    row = db.query_one('SELECT COUNT(*) AS c FROM assets WHERE asset_code LIKE ?', ["#{base}%"])
    format('%s%04d', base, (row ? row['c'].to_i : 0) + 1)
  end

  def self.compute_book_value(cost, acq_date_str, useful_life_yr)
    c = cost.to_f
    return 0.0 if c <= 0
    life = useful_life_yr.to_i
    return c.round(0) if life <= 0 || acq_date_str.to_s.strip.empty?
    acq = Date.parse(acq_date_str.to_s)
    months_used = ((Date.today - acq).to_f / 30.4375)
    return c.round(0) if months_used <= 0
    total_months = life * 12.0
    rem = c * (1.0 - [months_used / total_months, 1.0].min)
    [rem, 0.0].max.round(0)
  rescue ArgumentError
    c.round(0)
  end

  def self.compute_calibration_alert(next_cal_str, requires_cal, status)
    return 'NONE' if status == 'DISPOSED'
    if next_cal_str.to_s.strip.empty?
      return requires_cal.to_i == 1 ? 'UNSCHEDULED' : 'NONE'
    end
    d = Date.parse(next_cal_str.to_s)
    days = (d - Date.today).to_i
    if days < 0
      'OVERDUE'
    elsif days <= 30
      'DUE_SOON'
    else
      'OK'
    end
  rescue ArgumentError
    'NONE'
  end

  def self.list_assets(db, user: nil, category_id: nil, condition: nil, status: nil, calib_alert: nil,
                       region: nil, mitra: nil, company: nil, district: nil, q: nil)
    where = ['1=1']
    params = []

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    if category_id && !category_id.to_s.strip.empty?
      where << 'a.category_id = ?'
      params << category_id.to_i
    end
    if condition && !condition.to_s.strip.empty?
      where << 'a.condition = ?'
      params << condition.to_s.strip.upcase
    end
    if status && !status.to_s.strip.empty?
      where << 'a.status = ?'
      params << status.to_s.strip.upcase
    end
    { 'region' => region, 'mitra' => mitra, 'company' => company, 'district' => district }.each do |k, v|
      next if v.nil? || v.to_s.strip.empty?
      where << "l.#{k} = ?"
      params << v.to_s.strip
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(a.asset_code) LIKE ? OR lower(a.name) LIKE ? OR lower(COALESCE(a.brand_model, \'\')) LIKE ? OR lower(COALESCE(a.serial_no, \'\')) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like, like)
    end

    rows = db.query(<<~SQL, params)
      SELECT a.*,
             c.code AS category_code, c.name AS category_name, c.requires_calibration, c.default_calibration_months,
             ou.code AS org_unit_code, ou.name AS org_unit_name, ou.short_name AS org_unit_short,
             l.code AS location_code, l.region, l.mitra, l.company, l.district, l.is_hq,
             e.emp_no AS pic_emp_no, e.full_name AS pic_name,
             po.po_no
      FROM assets a
      JOIN asset_categories c ON c.id = a.category_id
      LEFT JOIN org_units ou ON ou.id = a.org_unit_id
      LEFT JOIN locations l ON l.id = a.location_id
      LEFT JOIN employees e ON e.id = a.pic_employee_id
      LEFT JOIN purchase_orders po ON po.id = a.po_id
      WHERE #{where.join(' AND ')}
      ORDER BY a.id DESC
    SQL

    rows.each do |r|
      r['book_value'] = compute_book_value(r['acquisition_cost'], r['acquisition_date'], r['useful_life_yr'])
      r['calibration_alert'] = compute_calibration_alert(r['next_calibration_date'], r['requires_calibration'], r['status'])
    end

    if calib_alert && !calib_alert.to_s.strip.empty?
      rows = rows.select { |r| r['calibration_alert'] == calib_alert.to_s.strip.upcase }
    end

    totals = {
      'total_count' => rows.size,
      'active_count' => rows.count { |r| r['status'] == 'ACTIVE' },
      'maintenance_count' => rows.count { |r| r['status'] == 'IN_MAINTENANCE' },
      'disposed_count' => rows.count { |r| r['status'] == 'DISPOSED' },
      'good_count' => rows.count { |r| r['condition'] == 'GOOD' },
      'damaged_count' => rows.count { |r| %w[MINOR_DAMAGE MAJOR_DAMAGE].include?(r['condition']) },
      'total_cost' => rows.sum { |r| r['acquisition_cost'].to_f }.round(0),
      'total_book_value' => rows.sum { |r| r['book_value'].to_f }.round(0),
      'calib_overdue' => rows.count { |r| r['calibration_alert'] == 'OVERDUE' },
      'calib_due_soon' => rows.count { |r| r['calibration_alert'] == 'DUE_SOON' }
    }

    by_cat = rows.group_by { |r| r['category_name'] }.map do |cname, arr|
      {
        'category_name' => cname,
        'count' => arr.size,
        'total_cost' => arr.sum { |x| x['acquisition_cost'].to_f }.round(0),
        'book_value' => arr.sum { |x| x['book_value'].to_f }.round(0),
        'calib_overdue' => arr.count { |x| x['calibration_alert'] == 'OVERDUE' }
      }
    end

    {
      'totals' => totals,
      'by_category' => by_cat,
      'items' => rows
    }
  end

  def self.get_asset(db, id)
    r = db.query_one(<<~SQL, [id.to_i])
      SELECT a.*,
             c.code AS category_code, c.name AS category_name, c.requires_calibration, c.default_calibration_months,
             ou.code AS org_unit_code, ou.name AS org_unit_name,
             l.code AS location_code, l.region, l.company, l.district,
             e.emp_no AS pic_emp_no, e.full_name AS pic_name,
             po.po_no
      FROM assets a
      JOIN asset_categories c ON c.id = a.category_id
      LEFT JOIN org_units ou ON ou.id = a.org_unit_id
      LEFT JOIN locations l ON l.id = a.location_id
      LEFT JOIN employees e ON e.id = a.pic_employee_id
      LEFT JOIN purchase_orders po ON po.id = a.po_id
      WHERE a.id = ?
    SQL
    raise ArgumentError, 'Aset tidak ditemukan.' unless r
    r['book_value'] = compute_book_value(r['acquisition_cost'], r['acquisition_date'], r['useful_life_yr'])
    r['calibration_alert'] = compute_calibration_alert(r['next_calibration_date'], r['requires_calibration'], r['status'])
    r['logs'] = db.query('SELECT * FROM asset_logs WHERE asset_id = ? ORDER BY log_date DESC, id DESC', [id.to_i])
    r['transfers'] = db.query(<<~SQL, [id.to_i])
      SELECT t.*, lf.district AS from_district, lf.region AS from_region, lt.district AS to_district, lt.region AS to_region,
             ef.full_name AS from_pic_name, et.full_name AS to_pic_name
      FROM asset_transfers t
      LEFT JOIN locations lf ON lf.id = t.from_location_id
      LEFT JOIN locations lt ON lt.id = t.to_location_id
      LEFT JOIN employees ef ON ef.id = t.from_pic_id
      LEFT JOIN employees et ON et.id = t.to_pic_id
      WHERE t.asset_id = ?
      ORDER BY t.id DESC
    SQL
    r
  end

  def self.create_asset(db, data, actor:)
    name = data['name'].to_s.strip
    cat_id = data['category_id'].to_i
    raise ArgumentError, 'Nama aset dan kategori wajib diisi.' if name.empty? || cat_id <= 0
    cat = db.query_one('SELECT * FROM asset_categories WHERE id = ?', [cat_id])
    raise ArgumentError, 'Kategori aset tidak ditemukan.' unless cat

    code = data['asset_code'].to_s.strip.upcase
    code = generate_asset_code(db, cat_id) if code.empty?
    cond = (data['condition'] || 'GOOD').to_s.strip.upcase
    st = (data['status'] || 'ACTIVE').to_s.strip.upcase
    raise ArgumentError, 'Kondisi aset tidak valid.' unless CONDITIONS.include?(cond)
    raise ArgumentError, 'Status aset tidak valid.' unless STATUSES.include?(st)

    life = data['useful_life_yr'].to_s.strip.empty? ? cat['default_useful_life_yr'].to_i : [data['useful_life_yr'].to_i, 1].max
    id = db.insert('assets', {
      asset_code: code,
      name: name,
      category_id: cat_id,
      brand_model: blank_str(data['brand_model']),
      serial_no: blank_str(data['serial_no']),
      acquisition_date: blank_str(data['acquisition_date']),
      acquisition_cost: data['acquisition_cost'].to_f.round(0),
      useful_life_yr: life,
      org_unit_id: blank_int(data['org_unit_id']),
      location_id: blank_int(data['location_id']),
      pic_employee_id: blank_int(data['pic_employee_id']),
      po_id: blank_int(data['po_id']),
      condition: cond,
      status: st,
      last_calibration_date: blank_str(data['last_calibration_date']),
      next_calibration_date: blank_str(data['next_calibration_date']),
      notes: blank_str(data['notes']),
      created_by: actor ? actor['username'] : 'system',
      updated_by: actor ? actor['username'] : 'system'
    })

    row = get_asset(db, id)
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'asset', entity_id: id,
              summary: "Daftarkan aset #{code} — #{name} (#{cat['code']})", after: row)
    row
  end

  def self.update_asset(db, id, data, actor:)
    before = db.query_one('SELECT * FROM assets WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Aset tidak ditemukan.' unless before

    updates = {
      updated_by: actor ? actor['username'] : 'system',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }
    updates[:name] = data['name'].to_s.strip if data.key?('name') && !data['name'].to_s.strip.empty?
    updates[:category_id] = data['category_id'].to_i if data.key?('category_id') && data['category_id'].to_i > 0
    %w[brand_model serial_no acquisition_date last_calibration_date next_calibration_date notes].each do |f|
      updates[f.to_sym] = blank_str(data[f]) if data.key?(f)
    end
    updates[:acquisition_cost] = data['acquisition_cost'].to_f.round(0) if data.key?('acquisition_cost')
    updates[:useful_life_yr] = [data['useful_life_yr'].to_i, 1].max if data.key?('useful_life_yr')
    %w[org_unit_id location_id pic_employee_id po_id].each do |f|
      updates[f.to_sym] = blank_int(data[f]) if data.key?(f)
    end
    if data.key?('condition')
      c = data['condition'].to_s.strip.upcase
      raise ArgumentError, 'Kondisi aset tidak valid.' unless CONDITIONS.include?(c)
      updates[:condition] = c
    end
    if data.key?('status')
      s = data['status'].to_s.strip.upcase
      raise ArgumentError, 'Status aset tidak valid.' unless STATUSES.include?(s)
      updates[:status] = s
    end

    db.update('assets', id.to_i, updates)
    after = get_asset(db, id.to_i)
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'asset', entity_id: id.to_i,
              summary: "Update aset #{after['asset_code']} — #{after['name']}", before: before, after: after)
    after
  end

  def self.delete_asset(db, id, actor:)
    before = db.query_one('SELECT * FROM assets WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Aset tidak ditemukan.' unless before
    db.execute('DELETE FROM assets WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'asset', entity_id: id.to_i,
              summary: "Hapus aset #{before['asset_code']} — #{before['name']}", before: before)
    { 'ok' => true }
  end

  # --- 1-Klik Register from Received Capex PO (M7 Integration) ---

  def self.pending_capex_pos(db)
    db.query(<<~SQL)
      SELECT po.id AS po_id, po.po_no, po.vendor_name, po.po_date, po.received_date, po.po_amount, po.received_amount, po.status AS po_status,
             pr.pr_no, pr.title AS pr_title, pr.org_unit_id, pr.location_id,
             ou.name AS org_unit_name, l.district, l.region,
             b.code AS budget_code, b.budget_type,
             (SELECT COUNT(*) FROM assets a WHERE a.po_id = po.id) AS registered_count
      FROM purchase_orders po
      JOIN purchase_requests pr ON pr.id = po.pr_id
      LEFT JOIN budget_lines b ON b.id = po.budget_line_id
      LEFT JOIN org_units ou ON ou.id = pr.org_unit_id
      LEFT JOIN locations l ON l.id = pr.location_id
      WHERE po.status IN ('PARTIAL_RECEIVED', 'RECEIVED', 'CLOSED')
        AND (b.budget_type = 'CAPEX' OR EXISTS (SELECT 1 FROM pr_items i WHERE i.pr_id = pr.id AND i.is_capex = 1))
      ORDER BY po.id DESC
    SQL
  end

  # --- Calibration, Maintenance & Audit Logs ---

  def self.add_log(db, asset_id, data, actor:)
    a = db.query_one(<<~SQL, [asset_id.to_i])
      SELECT a.*, c.default_calibration_months
      FROM assets a JOIN asset_categories c ON c.id = a.category_id
      WHERE a.id = ?
    SQL
    raise ArgumentError, 'Aset tidak ditemukan.' unless a

    ltype = (data['log_type'] || 'CALIBRATION').to_s.strip.upcase
    raise ArgumentError, "log_type tidak valid: #{ltype}" unless LOG_TYPES.include?(ltype)
    ldate = blank_str(data['log_date']) || Time.now.strftime('%Y-%m-%d')
    cond_after = blank_str(data['condition_after'])&.upcase
    raise ArgumentError, 'condition_after tidak valid.' if cond_after && !CONDITIONS.include?(cond_after)

    next_cal = blank_str(data['next_calibration_date'])
    if ltype == 'CALIBRATION' && next_cal.nil?
      mo = [a['default_calibration_months'].to_i, 1].max
      next_cal = (Date.parse(ldate) >> mo).strftime('%Y-%m-%d') rescue nil
    end

    lid = db.insert('asset_logs', {
      asset_id: a['id'],
      log_type: ltype,
      log_date: ldate,
      vendor_or_pic: blank_str(data['vendor_or_pic']),
      cost: data['cost'].to_f.round(0),
      condition_after: cond_after,
      next_calibration_date: next_cal,
      notes: blank_str(data['notes']),
      created_by: actor ? actor['username'] : 'system'
    })

    # Sync asset state
    updates = { updated_by: actor ? actor['username'] : 'system', updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S') }
    if ltype == 'CALIBRATION'
      updates[:last_calibration_date] = ldate
      updates[:next_calibration_date] = next_cal if next_cal
    end
    updates[:condition] = cond_after if cond_after
    if ltype == 'MAINTENANCE' && cond_after == 'GOOD' && a['status'] == 'IN_MAINTENANCE'
      updates[:status] = 'ACTIVE'
    end
    db.update('assets', a['id'], updates)

    row = db.query_one('SELECT * FROM asset_logs WHERE id = ?', [lid])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'asset_log', entity_id: lid,
              summary: "#{ltype} aset #{a['asset_code']} (#{ldate})")
    row
  end

  # --- Asset Transfers & Disposal (Workflow ASSET_TRANSFER) ---

  def self.list_transfers(db, status: nil)
    where = []
    params = []
    if status && !status.to_s.strip.empty?
      where << 't.status = ?'
      params << status.to_s.strip.upcase
    end
    db.query(<<~SQL, params)
      SELECT t.*,
             a.asset_code, a.name AS asset_name, a.acquisition_cost,
             lf.code AS from_loc_code, lf.district AS from_district, lf.region AS from_region,
             lt.code AS to_loc_code, lt.district AS to_district, lt.region AS to_region,
             ef.full_name AS from_pic_name, et.full_name AS to_pic_name
      FROM asset_transfers t
      JOIN assets a ON a.id = t.asset_id
      LEFT JOIN locations lf ON lf.id = t.from_location_id
      LEFT JOIN locations lt ON lt.id = t.to_location_id
      LEFT JOIN employees ef ON ef.id = t.from_pic_id
      LEFT JOIN employees et ON et.id = t.to_pic_id
      #{where.empty? ? '' : 'WHERE ' + where.join(' AND ')}
      ORDER BY t.id DESC
      LIMIT 150
    SQL
  end

  def self.create_transfer(db, data, actor:)
    aid = data['asset_id'].to_i
    a = db.query_one('SELECT * FROM assets WHERE id = ?', [aid])
    raise ArgumentError, 'Aset tidak ditemukan.' unless a
    ttype = (data['transfer_type'] || 'TRANSFER').to_s.strip.upcase
    raise ArgumentError, 'transfer_type harus TRANSFER, DISPOSAL, atau WRITE_OFF.' unless TRANSFER_TYPES.include?(ttype)
    reason = data['reason'].to_s.strip
    raise ArgumentError, 'Alasan mutasi/penghapusan wajib diisi.' if reason.empty?

    yr = Time.now.strftime('%Y')
    prefix = "TRF-#{yr}-"
    seq = db.query_one('SELECT COUNT(*) AS c FROM asset_transfers WHERE transfer_no LIKE ?', ["#{prefix}%"])['c'].to_i + 1
    tno = format('%s%04d', prefix, seq)

    tid = db.insert('asset_transfers', {
      transfer_no: tno,
      asset_id: a['id'],
      transfer_type: ttype,
      from_location_id: a['location_id'],
      to_location_id: ttype == 'TRANSFER' ? (blank_int(data['to_location_id']) || a['location_id']) : nil,
      from_org_unit_id: a['org_unit_id'],
      to_org_unit_id: ttype == 'TRANSFER' ? (blank_int(data['to_org_unit_id']) || a['org_unit_id']) : nil,
      from_pic_id: a['pic_employee_id'],
      to_pic_id: ttype == 'TRANSFER' ? blank_int(data['to_pic_id']) : nil,
      reason: reason,
      status: 'DRAFT',
      created_by: actor ? actor['username'] : 'system'
    })

    row = db.query_one('SELECT * FROM asset_transfers WHERE id = ?', [tid])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'asset_transfer', entity_id: tid,
              summary: "Buat pengajuan #{tno} (#{ttype}) untuk #{a['asset_code']}")
    row
  end

  def self.submit_transfer(db, id, actor:, comment: nil)
    tr = db.query_one(<<~SQL, [id.to_i])
      SELECT t.*, a.asset_code, a.name AS asset_name, a.acquisition_cost, a.location_id AS asset_loc_id
      FROM asset_transfers t
      JOIN assets a ON a.id = t.asset_id
      WHERE t.id = ?
    SQL
    raise ArgumentError, 'Pengajuan mutasi tidak ditemukan.' unless tr
    raise ArgumentError, "Pengajuan berstatus #{tr['status']} tidak bisa diajukan." unless %w[DRAFT REVISION REJECTED].include?(tr['status'])

    db.update('assets', tr['asset_id'], { status: 'IN_TRANSFER', updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S') })

    ap = Workflow.submit_request(
      db,
      doc_type: 'ASSET_TRANSFER',
      entity_type: 'asset_transfer',
      entity_id: tr['id'],
      title: "#{tr['transfer_type']} Aset #{tr['transfer_no']}: #{tr['asset_code']} — #{tr['asset_name']}",
      summary: "Alasan: #{tr['reason']} | Nilai Perolehan: Rp #{tr['acquisition_cost'].to_i}",
      amount: tr['acquisition_cost'].to_f,
      location_id: tr['asset_loc_id'],
      actor: actor,
      comment: comment
    )
    { 'transfer' => db.query_one('SELECT * FROM asset_transfers WHERE id = ?', [tr['id']]), 'approval' => ap }
  end

  def self.apply_approved_transfer(db, transfer_id, actor_name: 'system')
    tr = db.query_one('SELECT * FROM asset_transfers WHERE id = ?', [transfer_id.to_i])
    return unless tr && tr['executed_at'].nil?

    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    today = Time.now.strftime('%Y-%m-%d')

    if tr['transfer_type'] == 'TRANSFER'
      db.update('assets', tr['asset_id'], {
        location_id: tr['to_location_id'] || tr['from_location_id'],
        org_unit_id: tr['to_org_unit_id'] || tr['from_org_unit_id'],
        pic_employee_id: tr['to_pic_id'],
        status: 'ACTIVE',
        updated_by: actor_name,
        updated_at: now_s
      })
    elsif tr['transfer_type'] == 'DISPOSAL'
      db.update('assets', tr['asset_id'], {
        status: 'DISPOSED',
        condition: 'DISPOSED',
        updated_by: actor_name,
        updated_at: now_s
      })
    elsif tr['transfer_type'] == 'WRITE_OFF'
      db.update('assets', tr['asset_id'], {
        status: 'DISPOSED',
        condition: 'LOST',
        updated_by: actor_name,
        updated_at: now_s
      })
    end

    db.update('asset_transfers', tr['id'], { executed_at: now_s, updated_at: now_s })
    db.insert('asset_logs', {
      asset_id: tr['asset_id'],
      log_type: 'TRANSFER',
      log_date: today,
      vendor_or_pic: actor_name,
      cost: 0,
      notes: "#{tr['transfer_no']} (#{tr['transfer_type']}) disetujui & diterapkan: #{tr['reason']}",
      created_by: actor_name
    })
  end

  # --- CSV / XLSX Import (Dynamic Category Lookup) ---

  def self.preview_import(db, parsed)
    cat_by_code = db.query('SELECT id, code, name FROM asset_categories WHERE is_active = 1').each_with_object({}) { |c, h| h[c['code'].upcase] = c }
    ou_by_code  = db.query('SELECT id, code FROM org_units WHERE is_active = 1').each_with_object({}) { |u, h| h[u['code'].upcase] = u }
    loc_by_code = db.query('SELECT id, code FROM locations WHERE is_active = 1').each_with_object({}) { |l, h| h[l['code'].upcase] = l }
    emp_by_no   = db.query('SELECT id, emp_no FROM employees WHERE is_active = 1').each_with_object({}) { |e, h| h[e['emp_no'].upcase] = e }
    existing    = db.query('SELECT asset_code FROM assets').each_with_object({}) { |a, h| h[a['asset_code'].upcase] = true }

    preview = []
    valid_count = 0
    error_count = 0

    (parsed['rows'] || []).each do |r|
      code = (r['asset_code'] || r['kode_aset'] || '').strip.upcase
      name = (r['name'] || r['nama_aset'] || '').strip
      cat_c = (r['category_code'] || r['kategori'] || '').strip.upcase
      ou_c  = (r['org_unit_code'] || '').strip.upcase
      loc_c = (r['location_code'] || r['kode_lokasi'] || '').strip.upcase
      emp_c = (r['pic_emp_no'] || r['nip_pic'] || '').strip.upcase
      cond  = (r['condition'] || 'GOOD').strip.upcase
      st    = (r['status'] || 'ACTIVE').strip.upcase

      errors = []
      errors << 'name/nama_aset kosong' if name.empty?
      errors << "category_code '#{cat_c}' tidak ditemukan di Master Kategori Aset" unless cat_by_code[cat_c]
      errors << "org_unit_code '#{ou_c}' tidak ditemukan" if !ou_c.empty? && !ou_by_code[ou_c]
      errors << "location_code '#{loc_c}' tidak ditemukan" if !loc_c.empty? && !loc_by_code[loc_c]
      errors << "pic_emp_no '#{emp_c}' tidak ditemukan" if !emp_c.empty? && !emp_by_no[emp_c]
      errors << "condition '#{cond}' tidak valid" unless CONDITIONS.include?(cond)
      errors << "status '#{st}' tidak valid" unless STATUSES.include?(st)

      action = errors.empty? ? (!code.empty? && existing[code] ? 'UPDATE' : 'CREATE') : 'ERROR'
      errors.empty? ? valid_count += 1 : error_count += 1

      preview << {
        'row' => r['_row'],
        'asset_code' => code,
        'name' => name,
        'category_code' => cat_c,
        'brand_model' => r['brand_model'].to_s.strip,
        'serial_no' => r['serial_no'].to_s.strip,
        'acquisition_date' => r['acquisition_date'].to_s.strip,
        'acquisition_cost' => (r['acquisition_cost'] || 0).to_f.round(0),
        'useful_life_yr' => r['useful_life_yr'].to_s.strip,
        'org_unit_code' => ou_c,
        'location_code' => loc_c,
        'pic_emp_no' => emp_c,
        'condition' => cond,
        'status' => st,
        'last_calibration_date' => r['last_calibration_date'].to_s.strip,
        'next_calibration_date' => r['next_calibration_date'].to_s.strip,
        'notes' => r['notes'].to_s.strip,
        'action' => action,
        'errors' => errors
      }
    end

    {
      'total_rows' => preview.size,
      'valid_count' => valid_count,
      'error_count' => error_count,
      'preview' => preview
    }
  end

  def self.commit_import(db, parsed, actor:)
    prev = preview_import(db, parsed)
    cat_by_code = db.query('SELECT id, code FROM asset_categories WHERE is_active = 1').each_with_object({}) { |c, h| h[c['code'].upcase] = c['id'].to_i }
    ou_by_code  = db.query('SELECT id, code FROM org_units WHERE is_active = 1').each_with_object({}) { |u, h| h[u['code'].upcase] = u['id'].to_i }
    loc_by_code = db.query('SELECT id, code FROM locations WHERE is_active = 1').each_with_object({}) { |l, h| h[l['code'].upcase] = l['id'].to_i }
    emp_by_no   = db.query('SELECT id, emp_no FROM employees WHERE is_active = 1').each_with_object({}) { |e, h| h[e['emp_no'].upcase] = e['id'].to_i }

    created = 0
    updated = 0
    skipped = 0
    prev['preview'].each do |item|
      if item['action'] == 'ERROR'
        skipped += 1
        next
      end
      payload = {
        'asset_code' => item['asset_code'],
        'name' => item['name'],
        'category_id' => cat_by_code[item['category_code']],
        'brand_model' => item['brand_model'],
        'serial_no' => item['serial_no'],
        'acquisition_date' => item['acquisition_date'],
        'acquisition_cost' => item['acquisition_cost'],
        'useful_life_yr' => item['useful_life_yr'],
        'org_unit_id' => item['org_unit_code'].empty? ? nil : ou_by_code[item['org_unit_code']],
        'location_id' => item['location_code'].empty? ? nil : loc_by_code[item['location_code']],
        'pic_employee_id' => item['pic_emp_no'].empty? ? nil : emp_by_no[item['pic_emp_no']],
        'condition' => item['condition'],
        'status' => item['status'],
        'last_calibration_date' => item['last_calibration_date'],
        'next_calibration_date' => item['next_calibration_date'],
        'notes' => item['notes']
      }
      existing = item['asset_code'].empty? ? nil : db.query_one('SELECT id FROM assets WHERE upper(asset_code) = ?', [item['asset_code']])
      if existing
        update_asset(db, existing['id'], payload, actor: actor)
        updated += 1
      else
        create_asset(db, payload, actor: actor)
        created += 1
      end
    end

    Audit.log(db, actor: actor, action: 'IMPORT', entity_type: 'asset',
              summary: "Import aset: #{created} baru, #{updated} update, #{skipped} dilewati")
    { 'created' => created, 'updated' => updated, 'skipped' => skipped, 'total' => prev['total_rows'] }
  end

  def self.export_csv(db, user: nil, **filters)
    data = list_assets(db, user: user, **filters)
    CSV.generate do |csv|
      csv << %w[asset_code name category_code category_name brand_model serial_no acquisition_date acquisition_cost book_value region district org_unit_code pic_name condition status last_calibration_date next_calibration_date calibration_alert po_no]
      (data['items'] || []).each do |r|
        csv << [
          r['asset_code'], r['name'], r['category_code'], r['category_name'],
          r['brand_model'], r['serial_no'], r['acquisition_date'], r['acquisition_cost'], r['book_value'],
          r['region'], r['district'], r['org_unit_code'], r['pic_name'],
          r['condition'], r['status'], r['last_calibration_date'], r['next_calibration_date'],
          r['calibration_alert'], r['po_no']
        ]
      end
    end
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
