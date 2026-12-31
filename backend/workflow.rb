# frozen_string_literal: true
require 'time'
require_relative 'audit'
require_relative 'auth'

module Workflow
  LEVEL_RANK = {
    'OFFICER' => 1,
    'SPECIALIST' => 1,
    'SECTION_HEAD' => 2,
    'SUB_DEPT_HEAD' => 3,
    'DEPT_HEAD' => 4,
    'DIVISION_HEAD' => 5
  }.freeze

  ROLE_TO_LEVEL = {
    'section_head' => 'SECTION_HEAD',
    'sub_dept_head' => 'SUB_DEPT_HEAD',
    'dept_head' => 'DEPT_HEAD',
    'division_head' => 'DIVISION_HEAD'
  }.freeze

  # Resolve the matching approval_limits rule for doc_type and amount
  def self.resolve_rule(db, doc_type:, amount: 0)
    amt = amount.to_f
    rules = db.query(
      'SELECT * FROM approval_limits WHERE doc_type = ? AND is_active = 1 ORDER BY tier_order, min_amount',
      [doc_type.to_s.upcase]
    )
    return nil if rules.empty?
    matched = rules.find do |r|
      amt >= r['min_amount'].to_f && (r['max_amount'].nil? || amt <= r['max_amount'].to_f)
    end
    matched || rules.last
  end

  # Walk positions.reports_to_position_id upward to build chain up to required_level
  def self.build_chain_steps(db, start_position_id:, required_level:, secondary_role: nil)
    target_rank = LEVEL_RANK[required_level.to_s.upcase] || 4
    steps = []
    seen_pos = {}
    cur_pos_id = start_position_id ? start_position_id.to_i : nil

    if cur_pos_id
      cur = db.query_one('SELECT id, code, title, position_level, reports_to_position_id FROM positions WHERE id = ?', [cur_pos_id])
      sup_id = cur ? cur['reports_to_position_id'] : nil
      while sup_id && !seen_pos[sup_id.to_i]
        seen_pos[sup_id.to_i] = true
        sup = db.query_one('SELECT id, code, title, position_level, reports_to_position_id FROM positions WHERE id = ? AND is_active = 1', [sup_id.to_i])
        break unless sup
        sup_rank = LEVEL_RANK[sup['position_level']] || 0
        steps << {
          'step_label' => "#{sup['title']} (#{sup['position_level'].tr('_', ' ')})",
          'approver_level' => sup['position_level'],
          'approver_role' => nil,
          'approver_position_id' => sup['id']
        }
        break if sup_rank >= target_rank
        sup_id = sup['reports_to_position_id']
      end
    end

    # Ensure at least one step for required_level if chain didn't reach it (e.g. top-level or admin submitter)
    if steps.empty? || (LEVEL_RANK[steps.last['approver_level']] || 0) < target_rank
      unless steps.any? { |s| s['approver_level'] == required_level.to_s.upcase }
        steps << {
          'step_label' => "Approval #{required_level.to_s.tr('_', ' ')}",
          'approver_level' => required_level.to_s.upcase,
          'approver_role' => nil,
          'approver_position_id' => nil
        }
      end
    end

    # Optional secondary role step (e.g., hr_admin, finance, procurement)
    if secondary_role && !secondary_role.to_s.strip.empty?
      sec = secondary_role.to_s.strip.downcase
      steps << {
        'step_label' => "Verifikasi #{Auth::ROLE_LABELS[sec] || sec.upcase}",
        'approver_level' => nil,
        'approver_role' => sec,
        'approver_position_id' => nil
      }
    end

    steps
  end

  def self.generate_request_no(db, doc_type)
    ym = Time.now.strftime('%Y%m')
    prefix = "APR-#{doc_type.to_s.upcase}-#{ym}-"
    row = db.query_one('SELECT COUNT(*) AS c FROM approval_requests WHERE request_no LIKE ?', ["#{prefix}%"])
    seq = (row ? row['c'].to_i : 0) + 1
    format('%s%03d', prefix, seq)
  end

  # Create & submit an approval request (or resubmit an existing REVISION request)
  def self.submit_request(db, doc_type:, entity_type:, entity_id:, title:, summary: nil, amount: 0,
                          special_justification: nil, position_id: nil, location_id: nil, actor:, comment: nil)
    doc_type_u = doc_type.to_s.upcase
    rule = resolve_rule(db, doc_type: doc_type_u, amount: amount)
    req_level = rule ? rule['required_level'] : 'DEPT_HEAD'
    sec_role = rule ? rule['secondary_role'] : nil
    sla_hours = rule ? rule['sla_hours'].to_i : 48
    if rule && rule['requires_special_justification'].to_i == 1 && special_justification.to_s.strip.empty?
      raise ArgumentError, 'Dokumen ini memerlukan justifikasi khusus sebelum diajukan.'
    end

    now = Time.now.utc
    now_s = now.strftime('%Y-%m-%d %H:%M:%S')
    sla_due = (now + sla_hours * 3600).strftime('%Y-%m-%d %H:%M:%S')
    actor_name = actor ? actor['full_name'] : 'System'
    start_pos = position_id || actor&.dig('position_id')

    # Check if there is an existing REVISION request for the same entity -> resubmit
    existing = db.query_one(
      "SELECT * FROM approval_requests WHERE entity_type = ? AND entity_id = ? AND status = 'REVISION' ORDER BY id DESC LIMIT 1",
      [entity_type.to_s, entity_id.to_i]
    )

    if existing
      req_id = existing['id'].to_i
      db.execute('DELETE FROM approval_steps WHERE request_id = ?', [req_id])
      db.update('approval_requests', req_id, {
        title: title,
        summary: summary,
        amount: amount.to_f,
        special_justification: special_justification,
        status: 'IN_REVIEW',
        current_step_order: 1,
        sla_due_at: sla_due,
        submitted_at: now_s,
        completed_at: nil,
        updated_at: now_s
      })
      action_type = 'RESUBMIT'
    else
      req_no = generate_request_no(db, doc_type_u)
      req_id = db.insert('approval_requests', {
        request_no: req_no,
        doc_type: doc_type_u,
        entity_type: entity_type.to_s,
        entity_id: entity_id.to_i,
        title: title,
        summary: summary,
        amount: amount.to_f,
        special_justification: special_justification,
        requester_user_id: actor&.dig('id'),
        requester_position_id: start_pos,
        location_id: location_id,
        status: 'IN_REVIEW',
        current_step_order: 1,
        sla_due_at: sla_due,
        submitted_at: now_s
      })
      action_type = 'SUBMIT'
    end

    chain = build_chain_steps(db, start_position_id: start_pos, required_level: req_level, secondary_role: sec_role)
    chain.each_with_index do |st, idx|
      order = idx + 1
      db.insert('approval_steps', {
        request_id: req_id,
        step_order: order,
        step_label: st['step_label'],
        approver_level: st['approver_level'],
        approver_role: st['approver_role'],
        approver_position_id: st['approver_position_id'],
        status: order == 1 ? 'PENDING' : 'WAITING'
      })
    end

    db.insert('approval_actions', {
      request_id: req_id,
      step_id: nil,
      actor_user_id: actor&.dig('id'),
      actor_name: actor_name,
      action: action_type,
      comment: comment || (action_type == 'RESUBMIT' ? 'Diajukan ulang setelah revisi.' : 'Diajukan untuk persetujuan.')
    })

    sync_entity_status(db, entity_type.to_s, entity_id.to_i, 'IN_REVIEW', req_id, actor_name)
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'approval_request', entity_id: req_id,
              summary: "#{action_type} #{doc_type_u}: #{title}")
    get_request(db, req_id, user: actor)
  end

  def self.can_user_act_on_step?(user, step)
    return false unless user && step && step['status'] == 'PENDING'
    return true if user['role'] == 'super_admin'

    if step['approver_role'] && !step['approver_role'].to_s.empty?
      return user['role'] == step['approver_role']
    end

    if step['approver_position_id'] && user['position_id']
      return true if user['position_id'].to_i == step['approver_position_id'].to_i
    end

    if step['approver_level'] && !step['approver_level'].to_s.empty?
      user_lvl = ROLE_TO_LEVEL[user['role']]
      return false unless user_lvl
      return (LEVEL_RANK[user_lvl] || 0) >= (LEVEL_RANK[step['approver_level']] || 99)
    end

    false
  end

  def self.act_on_request(db, request_id:, action:, comment: nil, actor:)
    act = action.to_s.upcase
    raise ArgumentError, 'Aksi tidak valid. Pilih APPROVE, REVISION, atau REJECT.' unless %w[APPROVE REVISION REJECT].include?(act)
    req = db.query_one('SELECT * FROM approval_requests WHERE id = ?', [request_id.to_i])
    raise ArgumentError, 'Pengajuan approval tidak ditemukan.' unless req
    raise ArgumentError, "Pengajuan sudah berstatus #{req['status']}." unless %w[SUBMITTED IN_REVIEW].include?(req['status'])

    step = db.query_one(
      "SELECT * FROM approval_steps WHERE request_id = ? AND status = 'PENDING' ORDER BY step_order LIMIT 1",
      [request_id.to_i]
    )
    raise ArgumentError, 'Tidak ada step aktif yang menunggu persetujuan.' unless step
    raise ArgumentError, 'Anda tidak memiliki wewenang untuk menyetujui tahap ini.' unless can_user_act_on_step?(actor, step)

    if %w[REVISION REJECT].include?(act) && comment.to_s.strip.empty?
      raise ArgumentError, 'Komentar/alasan wajib diisi untuk Revisi atau Tolak.'
    end

    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    actor_name = actor ? actor['full_name'] : 'System'

    db.update('approval_steps', step['id'], {
      status: act == 'APPROVE' ? 'APPROVED' : act,
      acted_by_user_id: actor&.dig('id'),
      acted_by_name: actor_name,
      comment: comment,
      acted_at: now_s
    })

    db.insert('approval_actions', {
      request_id: request_id.to_i,
      step_id: step['id'],
      actor_user_id: actor&.dig('id'),
      actor_name: actor_name,
      action: act,
      comment: comment
    })

    if act == 'APPROVE'
      next_step = db.query_one(
        "SELECT * FROM approval_steps WHERE request_id = ? AND step_order > ? ORDER BY step_order LIMIT 1",
        [request_id.to_i, step['step_order'].to_i]
      )
      if next_step
        db.update('approval_steps', next_step['id'], { status: 'PENDING' })
        db.update('approval_requests', request_id.to_i, {
          status: 'IN_REVIEW',
          current_step_order: next_step['step_order'],
          updated_at: now_s
        })
        sync_entity_status(db, req['entity_type'], req['entity_id'], 'IN_REVIEW', request_id.to_i, actor_name)
      else
        db.update('approval_requests', request_id.to_i, {
          status: 'APPROVED',
          completed_at: now_s,
          updated_at: now_s
        })
        sync_entity_status(db, req['entity_type'], req['entity_id'], 'APPROVED', request_id.to_i, actor_name)
      end
    elsif act == 'REVISION'
      db.update('approval_requests', request_id.to_i, { status: 'REVISION', updated_at: now_s })
      sync_entity_status(db, req['entity_type'], req['entity_id'], 'REVISION', request_id.to_i, actor_name)
    elsif act == 'REJECT'
      db.update('approval_requests', request_id.to_i, { status: 'REJECTED', completed_at: now_s, updated_at: now_s })
      sync_entity_status(db, req['entity_type'], req['entity_id'], 'REJECTED', request_id.to_i, actor_name)
    end

    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'approval_request', entity_id: request_id,
              summary: "#{act} #{req['request_no']} (step #{step['step_order']})")
    get_request(db, request_id.to_i, user: actor)
  end

  def self.sync_entity_status(db, entity_type, entity_id, new_status, request_id, actor_name)
    now_s = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    updates = { status: new_status, approval_request_id: request_id, updated_at: now_s }
    if new_status == 'APPROVED'
      updates[:approved_by] = actor_name
      updates[:approved_at] = now_s
    end
    case entity_type
    when 'role_charter'
      db.update('role_charters', entity_id, updates)
    when 'kpi_target'
      db.update('kpi_targets', entity_id, updates)
    when 'kpi_actual'
      db.update('kpi_actuals', entity_id, updates)
    when 'manning_simulation'
      db.update('manning_simulations', entity_id, updates)
    when 'budget_line'
      db.update('budget_lines', entity_id, updates)
    when 'purchase_request'
      db.update('purchase_requests', entity_id, updates)
    when 'asset_transfer'
      db.update('asset_transfers', entity_id, updates)
      if new_status == 'APPROVED' && defined?(Asset)
        Asset.apply_approved_transfer(db, entity_id, actor_name: actor_name)
      elsif %w[REJECTED REVISION].include?(new_status)
        tr = db.query_one('SELECT asset_id FROM asset_transfers WHERE id = ?', [entity_id])
        db.update('assets', tr['asset_id'], { status: 'ACTIVE', updated_at: now_s }) if tr
      end
    when 'employee_training'
      db.update('employee_trainings', entity_id, updates)
    when 'succession_plan'
      db.update('succession_plans', entity_id, updates)
    end
  end

  def self.list_requests(db, user:, scope: 'all', status: nil, doc_type: nil)
    where = []
    params = []
    if status && !status.to_s.strip.empty?
      where << 'r.status = ?'
      params << status.to_s.upcase
    end
    if doc_type && !doc_type.to_s.strip.empty?
      where << 'r.doc_type = ?'
      params << doc_type.to_s.upcase
    end

    sql = <<~SQL
      SELECT r.*,
             u.full_name AS requester_name, u.username AS requester_username,
             p.title AS requester_position_title,
             l.district, l.region
      FROM approval_requests r
      LEFT JOIN users u ON u.id = r.requester_user_id
      LEFT JOIN positions p ON p.id = r.requester_position_id
      LEFT JOIN locations l ON l.id = r.location_id
      #{where.empty? ? '' : 'WHERE ' + where.join(' AND ')}
      ORDER BY r.id DESC
      LIMIT 200
    SQL
    rows = db.query(sql, params)

    rows.map! do |r|
      steps = db.query('SELECT * FROM approval_steps WHERE request_id = ? ORDER BY step_order', [r['id']])
      cur_step = steps.find { |s| s['status'] == 'PENDING' }
      r['steps'] = steps
      r['current_step'] = cur_step
      r['can_act'] = cur_step ? can_user_act_on_step?(user, cur_step) : false
      r
    end

    if scope == 'inbox'
      rows = rows.select { |r| r['can_act'] }
    elsif scope == 'mine'
      rows = rows.select { |r| r['requester_user_id'].to_i == user['id'].to_i }
    end

    rows
  end

  def self.get_request(db, id, user: nil)
    r = db.query_one(<<~SQL, [id.to_i])
      SELECT r.*,
             u.full_name AS requester_name, u.username AS requester_username,
             p.title AS requester_position_title,
             l.district, l.region
      FROM approval_requests r
      LEFT JOIN users u ON u.id = r.requester_user_id
      LEFT JOIN positions p ON p.id = r.requester_position_id
      LEFT JOIN locations l ON l.id = r.location_id
      WHERE r.id = ?
    SQL
    raise ArgumentError, 'Pengajuan approval tidak ditemukan.' unless r
    steps = db.query(<<~SQL, [id.to_i])
      SELECT s.*, pos.title AS approver_position_title, pos.code AS approver_position_code
      FROM approval_steps s
      LEFT JOIN positions pos ON pos.id = s.approver_position_id
      WHERE s.request_id = ?
      ORDER BY s.step_order
    SQL
    actions = db.query('SELECT * FROM approval_actions WHERE request_id = ? ORDER BY id', [id.to_i])
    cur_step = steps.find { |s| s['status'] == 'PENDING' }
    r['steps'] = steps
    r['actions'] = actions
    r['current_step'] = cur_step
    r['can_act'] = user && cur_step ? can_user_act_on_step?(user, cur_step) : false
    r
  end

  def self.pending_count(db, user:)
    return 0 unless user
    rows = db.query(<<~SQL)
      SELECT s.*
      FROM approval_steps s
      JOIN approval_requests r ON r.id = s.request_id
      WHERE s.status = 'PENDING' AND r.status IN ('SUBMITTED', 'IN_REVIEW')
    SQL
    rows.count { |s| can_user_act_on_step?(user, s) }
  end
end
