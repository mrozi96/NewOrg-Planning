# frozen_string_literal: true
require 'time'
require_relative 'audit'
require_relative 'auth'
require_relative 'workflow'
require_relative 'budget'

module Procurement
  PR_TYPES = %w[PR_BUDGETED PR_SPECIAL].freeze
  PO_STATUSES = %w[ISSUED PARTIAL_RECEIVED RECEIVED CLOSED CANCELLED].freeze

  def self.generate_pr_no(db, fy)
    prefix = "PR-#{fy.to_i}-"
    row = db.query_one('SELECT COUNT(*) AS c FROM purchase_requests WHERE pr_no LIKE ?', ["#{prefix}%"])
    format('%s%04d', prefix, (row ? row['c'].to_i : 0) + 1)
  end

  def self.generate_po_no(db, fy)
    prefix = "PO-#{fy.to_i}-"
    row = db.query_one('SELECT COUNT(*) AS c FROM purchase_orders WHERE po_no LIKE ?', ["#{prefix}%"])
    format('%s%04d', prefix, (row ? row['c'].to_i : 0) + 1)
  end

  # Determine PR type & over-budget status based on budget_line availability
  def self.evaluate_budget_check(db, budget_line_id:, total_amount:, requested_type: 'PR_BUDGETED', exclude_pr_id: nil)
    req_t = requested_type.to_s.strip.upcase
    req_t = 'PR_BUDGETED' unless PR_TYPES.include?(req_t)
    amt = total_amount.to_f

    if budget_line_id.nil? || budget_line_id.to_i <= 0
      return {
        'pr_type' => 'PR_SPECIAL',
        'available' => 0.0,
        'over_budget_amount' => amt.round(0),
        'auto_escalated' => req_t == 'PR_BUDGETED',
        'reason' => 'Tidak ada Budget Line dipilih (Non-Budget) -> dialihkan ke Pengajuan Khusus (PR_SPECIAL).'
      }
    end

    usage = Budget.line_usage(db, budget_line_id.to_i, exclude_pr_id: exclude_pr_id)
    raise ArgumentError, 'Budget Line tidak ditemukan.' unless usage

    avail = usage['status'] == 'APPROVED' ? usage['available_amount'].to_f : 0.0
    if usage['status'] != 'APPROVED'
      return {
        'pr_type' => 'PR_SPECIAL',
        'available' => 0.0,
        'over_budget_amount' => amt.round(0),
        'auto_escalated' => req_t == 'PR_BUDGETED',
        'reason' => "Budget Line belum APPROVED (status: #{usage['status']}) -> dialihkan ke Pengajuan Khusus (PR_SPECIAL)."
      }
    end

    if amt > avail
      over = (amt - [avail, 0.0].max).round(0)
      return {
        'pr_type' => 'PR_SPECIAL',
        'available' => avail.round(0),
        'over_budget_amount' => over,
        'auto_escalated' => req_t == 'PR_BUDGETED',
        'reason' => "Nominal PR (Rp #{amt.round(0)}) melebihi sisa budget (Rp #{avail.round(0)}) sebesar Rp #{over} -> otomatis dialihkan ke Pengajuan Khusus (PR_SPECIAL)."
      }
    end

    {
      'pr_type' => req_t,
      'available' => avail.round(0),
      'over_budget_amount' => 0,
      'auto_escalated' => false,
      'reason' => nil
    }
  end

  def self.list_prs(db, user: nil, fiscal_year: 2026, pr_type: nil, status: nil,
                    region: nil, mitra: nil, company: nil, district: nil, q: nil)
    fy = fiscal_year.to_i
    where = ['pr.fiscal_year = ?']
    params = [fy]

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    if pr_type && !pr_type.to_s.strip.empty?
      where << 'pr.pr_type = ?'
      params << pr_type.to_s.strip.upcase
    end
    if status && !status.to_s.strip.empty?
      where << 'pr.status = ?'
      params << status.to_s.strip.upcase
    end
    { 'region' => region, 'mitra' => mitra, 'company' => company, 'district' => district }.each do |k, v|
      next if v.nil? || v.to_s.strip.empty?
      where << "l.#{k} = ?"
      params << v.to_s.strip
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(pr.pr_no) LIKE ? OR lower(pr.title) LIKE ? OR lower(COALESCE(b.code, \'\')) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like)
    end

    rows = db.query(<<~SQL, params)
      SELECT pr.*,
             ou.code AS org_unit_code, ou.name AS org_unit_name, ou.short_name AS org_unit_short,
             l.code AS location_code, l.region, l.company, l.district,
             b.code AS budget_code, b.title AS budget_title, b.budget_type,
             u.full_name AS requester_name,
             (SELECT COUNT(*) FROM pr_items i WHERE i.pr_id = pr.id) AS item_count,
             (SELECT po.po_no FROM purchase_orders po WHERE po.pr_id = pr.id ORDER BY po.id DESC LIMIT 1) AS po_no,
             (SELECT po.status FROM purchase_orders po WHERE po.pr_id = pr.id ORDER BY po.id DESC LIMIT 1) AS po_status
      FROM purchase_requests pr
      JOIN org_units ou ON ou.id = pr.org_unit_id
      LEFT JOIN locations l ON l.id = pr.location_id
      LEFT JOIN budget_lines b ON b.id = pr.budget_line_id
      LEFT JOIN users u ON u.id = pr.requester_user_id
      WHERE #{where.join(' AND ')}
      ORDER BY pr.id DESC
      LIMIT 200
    SQL
    rows
  end

  def self.get_pr(db, id)
    pr = db.query_one(<<~SQL, [id.to_i])
      SELECT pr.*,
             ou.code AS org_unit_code, ou.name AS org_unit_name,
             l.code AS location_code, l.region, l.company, l.district,
             b.code AS budget_code, b.title AS budget_title, b.budget_type,
             u.full_name AS requester_name
      FROM purchase_requests pr
      JOIN org_units ou ON ou.id = pr.org_unit_id
      LEFT JOIN locations l ON l.id = pr.location_id
      LEFT JOIN budget_lines b ON b.id = pr.budget_line_id
      LEFT JOIN users u ON u.id = pr.requester_user_id
      WHERE pr.id = ?
    SQL
    raise ArgumentError, 'Purchase Request tidak ditemukan.' unless pr
    pr['items'] = db.query('SELECT * FROM pr_items WHERE pr_id = ? ORDER BY line_no, id', [id.to_i])
    pr['budget_usage'] = pr['budget_line_id'] ? Budget.line_usage(db, pr['budget_line_id']) : nil
    pr['purchase_order'] = db.query_one('SELECT * FROM purchase_orders WHERE pr_id = ? ORDER BY id DESC LIMIT 1', [id.to_i])
    pr
  end

  def self.create_pr(db, data, user:)
    fy = (data['fiscal_year'] || 2026).to_i
    title = data['title'].to_s.strip
    ou_id = data['org_unit_id'].to_i
    ou_id = user['org_unit_id'].to_i if ou_id <= 0 && user && user['org_unit_id']
    raise ArgumentError, 'Judul PR dan Unit Organisasi wajib diisi.' if title.empty? || ou_id <= 0

    items = normalize_items(data['items'])
    raise ArgumentError, 'Minimal 1 item barang/jasa wajib diisi.' if items.empty?
    total = items.sum { |it| it[:subtotal] }.round(0)
    raise ArgumentError, 'Total nominal PR harus > 0.' if total <= 0

    bl_id = blank_int(data['budget_line_id'])
    chk = evaluate_budget_check(db, budget_line_id: bl_id, total_amount: total, requested_type: data['pr_type'] || 'PR_BUDGETED')

    pr_no = generate_pr_no(db, fy)
    pr_id = db.insert('purchase_requests', {
      pr_no: pr_no,
      fiscal_year: fy,
      pr_type: chk['pr_type'],
      budget_line_id: bl_id,
      org_unit_id: ou_id,
      location_id: blank_int(data['location_id']),
      requester_user_id: user&.dig('id'),
      requester_position_id: user&.dig('position_id'),
      title: title,
      description: blank_str(data['description']),
      needed_date: blank_str(data['needed_date']),
      total_amount: total,
      budget_available_at_submit: chk['available'],
      over_budget_amount: chk['over_budget_amount'],
      special_justification: blank_str(data['special_justification']),
      status: 'DRAFT',
      created_by: user ? user['username'] : 'system'
    })

    items.each_with_index do |it, idx|
      db.insert('pr_items', it.merge(pr_id: pr_id, line_no: idx + 1))
    end

    Audit.log(db, actor: user, action: 'CREATE', entity_type: 'purchase_request', entity_id: pr_id,
              summary: "Buat #{pr_no} (#{chk['pr_type']}) Rp #{total} — #{title}")
    {
      'item' => get_pr(db, pr_id),
      'auto_escalated' => chk['auto_escalated'],
      'escalation_reason' => chk['reason']
    }
  end

  def self.update_pr(db, id, data, user:)
    before = db.query_one('SELECT * FROM purchase_requests WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Purchase Request tidak ditemukan.' unless before
    raise ArgumentError, "PR berstatus #{before['status']} tidak bisa diedit." unless %w[DRAFT REVISION REJECTED].include?(before['status'])

    items = data.key?('items') ? normalize_items(data['items']) : nil
    raise ArgumentError, 'Minimal 1 item barang/jasa wajib diisi.' if items && items.empty?

    total = items ? items.sum { |it| it[:subtotal] }.round(0) : before['total_amount'].to_f.round(0)
    bl_id = data.key?('budget_line_id') ? blank_int(data['budget_line_id']) : before['budget_line_id']
    req_type = data['pr_type'] || before['pr_type']

    chk = evaluate_budget_check(db, budget_line_id: bl_id, total_amount: total, requested_type: req_type, exclude_pr_id: before['id'])

    updates = {
      pr_type: chk['pr_type'],
      budget_line_id: bl_id,
      total_amount: total,
      budget_available_at_submit: chk['available'],
      over_budget_amount: chk['over_budget_amount'],
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }
    updates[:title] = data['title'].to_s.strip if data.key?('title') && !data['title'].to_s.strip.empty?
    updates[:org_unit_id] = data['org_unit_id'].to_i if data.key?('org_unit_id') && data['org_unit_id'].to_i > 0
    updates[:location_id] = blank_int(data['location_id']) if data.key?('location_id')
    updates[:description] = blank_str(data['description']) if data.key?('description')
    updates[:needed_date] = blank_str(data['needed_date']) if data.key?('needed_date')
    updates[:special_justification] = blank_str(data['special_justification']) if data.key?('special_justification')

    db.update('purchase_requests', before['id'], updates)
    if items
      db.execute('DELETE FROM pr_items WHERE pr_id = ?', [before['id']])
      items.each_with_index do |it, idx|
        db.insert('pr_items', it.merge(pr_id: before['id'], line_no: idx + 1))
      end
    end

    Audit.log(db, actor: user, action: 'UPDATE', entity_type: 'purchase_request', entity_id: before['id'],
              summary: "Update #{before['pr_no']} (#{chk['pr_type']}) Rp #{total}")
    {
      'item' => get_pr(db, before['id']),
      'auto_escalated' => chk['auto_escalated'],
      'escalation_reason' => chk['reason']
    }
  end

  def self.submit_pr(db, id, actor:, comment: nil, special_justification: nil)
    pr = db.query_one('SELECT * FROM purchase_requests WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Purchase Request tidak ditemukan.' unless pr
    raise ArgumentError, "PR berstatus #{pr['status']} tidak dapat diajukan." unless %w[DRAFT REVISION REJECTED].include?(pr['status'])

    # Re-evaluate budget availability at submission time
    chk = evaluate_budget_check(db, budget_line_id: pr['budget_line_id'], total_amount: pr['total_amount'], requested_type: pr['pr_type'], exclude_pr_id: pr['id'])
    just = blank_str(special_justification) || blank_str(pr['special_justification'])

    if chk['pr_type'] == 'PR_SPECIAL' && just.nil?
      msg = chk['reason'] || 'Pengajuan Khusus (Non-Budget / Over-Budget) wajib menyertakan justifikasi khusus.'
      raise ArgumentError, "#{msg} Mohon isi Justifikasi Khusus terlebih dahulu."
    end

    db.update('purchase_requests', pr['id'], {
      pr_type: chk['pr_type'],
      budget_available_at_submit: chk['available'],
      over_budget_amount: chk['over_budget_amount'],
      special_justification: just,
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    })

    label = chk['pr_type'] == 'PR_SPECIAL' ? 'Pengajuan Khusus' : 'PR Budgeted'
    ap = Workflow.submit_request(
      db,
      doc_type: chk['pr_type'],
      entity_type: 'purchase_request',
      entity_id: pr['id'],
      title: "#{label} #{pr['pr_no']}: #{pr['title']}",
      summary: "Total: Rp #{pr['total_amount'].to_i}#{chk['over_budget_amount'] > 0 ? " | Over/Non-Budget: Rp #{chk['over_budget_amount'].to_i}" : ''}",
      amount: pr['total_amount'].to_f,
      special_justification: just,
      position_id: pr['requester_position_id'],
      location_id: pr['location_id'],
      actor: actor,
      comment: comment
    )

    {
      'pr' => get_pr(db, pr['id']),
      'approval' => ap,
      'auto_escalated' => chk['auto_escalated'],
      'escalation_reason' => chk['reason']
    }
  end

  # --- Purchase Orders (PO) & Goods Receipt ---

  def self.list_pos(db, user: nil, status: nil, q: nil)
    where = []
    params = []

    scope_sql, scope_params = Auth.location_scope_sql(user, loc_alias: 'l')
    where << scope_sql
    params.concat(scope_params)

    if status && !status.to_s.strip.empty?
      where << 'po.status = ?'
      params << status.to_s.strip.upcase
    end
    if q && !q.to_s.strip.empty?
      where << '(lower(po.po_no) LIKE ? OR lower(po.vendor_name) LIKE ? OR lower(pr.pr_no) LIKE ? OR lower(pr.title) LIKE ?)'
      like = "%#{q.strip.downcase}%"
      params.push(like, like, like, like)
    end

    db.query(<<~SQL, params)
      SELECT po.*,
             pr.pr_no, pr.pr_type, pr.title AS pr_title, pr.total_amount AS pr_amount,
             b.code AS budget_code, b.budget_type,
             ou.name AS org_unit_name,
             l.region, l.district
      FROM purchase_orders po
      JOIN purchase_requests pr ON pr.id = po.pr_id
      JOIN org_units ou ON ou.id = pr.org_unit_id
      LEFT JOIN budget_lines b ON b.id = po.budget_line_id
      LEFT JOIN locations l ON l.id = pr.location_id
      WHERE #{where.join(' AND ')}
      ORDER BY po.id DESC
      LIMIT 200
    SQL
  end

  def self.create_po_from_pr(db, pr_id, data, actor:)
    pr = db.query_one('SELECT * FROM purchase_requests WHERE id = ?', [pr_id.to_i])
    raise ArgumentError, 'Purchase Request tidak ditemukan.' unless pr
    raise ArgumentError, "PO hanya bisa dibuat dari PR berstatus APPROVED (saat ini: #{pr['status']})." unless pr['status'] == 'APPROVED'

    vendor = data['vendor_name'].to_s.strip
    raise ArgumentError, 'Nama vendor wajib diisi.' if vendor.empty?

    po_amount = data['po_amount'].to_s.strip.empty? ? pr['total_amount'].to_f : data['po_amount'].to_f
    raise ArgumentError, 'Nilai PO harus > 0.' if po_amount <= 0

    po_no = generate_po_no(db, pr['fiscal_year'])
    po_date = blank_str(data['po_date']) || Time.now.strftime('%Y-%m-%d')

    po_id = db.insert('purchase_orders', {
      po_no: po_no,
      pr_id: pr['id'],
      budget_line_id: pr['budget_line_id'],
      vendor_name: vendor,
      vendor_contact: blank_str(data['vendor_contact']),
      po_date: po_date,
      expected_delivery_date: blank_str(data['expected_delivery_date']),
      po_amount: po_amount.round(0),
      received_amount: 0,
      status: 'ISSUED',
      gr_notes: blank_str(data['gr_notes']),
      created_by: actor ? actor['username'] : 'system',
      updated_by: actor ? actor['username'] : 'system'
    })

    db.update('purchase_requests', pr['id'], {
      status: 'PO_CREATED',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    })

    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'purchase_order', entity_id: po_id,
              summary: "Terbitkan #{po_no} dari #{pr['pr_no']} — Vendor #{vendor} Rp #{po_amount.round(0)}")
    db.query_one('SELECT * FROM purchase_orders WHERE id = ?', [po_id])
  end

  def self.update_po_status(db, id, data, actor:)
    before = db.query_one('SELECT * FROM purchase_orders WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Purchase Order tidak ditemukan.' unless before

    new_status = (data['status'] || before['status']).to_s.strip.upcase
    raise ArgumentError, "Status PO tidak valid: #{new_status}" unless PO_STATUSES.include?(new_status)

    rec_amt = if data.key?('received_amount') && !data['received_amount'].to_s.strip.empty?
                data['received_amount'].to_f.round(0)
              elsif %w[RECEIVED CLOSED].include?(new_status)
                before['po_amount'].to_f.round(0)
              elsif new_status == 'CANCELLED'
                0
              else
                before['received_amount'].to_f.round(0)
              end

    rec_date = blank_str(data['received_date'])
    rec_date ||= Time.now.strftime('%Y-%m-%d') if %w[PARTIAL_RECEIVED RECEIVED CLOSED].include?(new_status) && before['received_date'].nil?

    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    db.update('purchase_orders', before['id'], {
      status: new_status,
      received_amount: rec_amt,
      received_date: rec_date || before['received_date'],
      gr_notes: data.key?('gr_notes') ? blank_str(data['gr_notes']) : before['gr_notes'],
      updated_by: actor ? actor['username'] : 'system',
      updated_at: now_s
    })

    if new_status == 'CLOSED'
      db.update('purchase_requests', before['pr_id'], { status: 'CLOSED', updated_at: now_s })
    elsif new_status == 'CANCELLED'
      db.update('purchase_requests', before['pr_id'], { status: 'APPROVED', updated_at: now_s })
    end

    after = db.query_one('SELECT * FROM purchase_orders WHERE id = ?', [before['id']])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'purchase_order', entity_id: before['id'],
              summary: "Update #{before['po_no']} -> #{new_status} (Realisasi Rp #{rec_amt})", before: before, after: after)
    after
  end

  def self.normalize_items(raw)
    return [] unless raw.is_a?(Array)
    raw.map do |it|
      name = (it['item_name'] || it[:item_name] || '').to_s.strip
      next if name.empty?
      qty = (it['qty'] || it[:qty] || 1).to_f
      price = (it['unit_price'] || it[:unit_price] || 0).to_f
      qty = 1.0 if qty <= 0
      price = 0.0 if price < 0
      {
        item_name: name,
        specification: blank_str(it['specification'] || it[:specification]),
        qty: qty,
        unit: blank_str(it['unit'] || it[:unit]) || 'Unit',
        unit_price: price.round(0),
        subtotal: (qty * price).round(0),
        is_capex: (it['is_capex'] == true || it['is_capex'].to_i == 1) ? 1 : 0
      }
    end.compact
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
