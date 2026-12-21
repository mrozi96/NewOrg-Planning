# frozen_string_literal: true
require 'json'
require_relative 'audit'
require_relative 'auth'
require_relative 'workflow'

module RoleCharter
  def self.hydrate(row)
    return nil unless row
    {
      'id' => row['id'],
      'position_id' => row['position_id'],
      'position_code' => row['position_code'],
      'position_title' => row['position_title'],
      'position_level' => row['position_level'],
      'org_unit_name' => row['org_unit_name'],
      'org_unit_short' => row['org_unit_short'],
      'reports_to_position_id' => row['reports_to_position_id'],
      'reports_to_title' => row['reports_to_title'],
      'version' => row['version'],
      'fiscal_year' => row['fiscal_year'],
      'status' => row['status'],
      'job_purpose' => row['job_purpose'],
      'authority_notes' => row['authority_notes'],
      'qualifications' => row['qualifications'],
      'competencies' => safe_json(row['competencies_json']),
      'kpi_highlights' => safe_json(row['kpi_highlights_json']),
      'working_relationships' => safe_json(row['working_relationships_json']),
      'approval_request_id' => row['approval_request_id'],
      'updated_by' => row['updated_by'],
      'approved_by' => row['approved_by'],
      'approved_at' => row['approved_at'],
      'updated_at' => row['updated_at'],
      'accountability_count' => row['accountability_count'].to_i
    }
  end

  def self.safe_json(str)
    parsed = JSON.parse(str.to_s)
    parsed.is_a?(Array) ? parsed : []
  rescue
    []
  end

  def self.list_for_positions(db, fiscal_year: 2026)
    rows = db.query(<<~SQL, [fiscal_year.to_i])
      SELECT pos.id AS position_id, pos.code AS position_code, pos.title AS position_title,
             pos.position_level, pos.reports_to_position_id, pos.grade_min, pos.grade_max,
             ou.name AS org_unit_name, ou.short_name AS org_unit_short,
             sup.title AS reports_to_title,
             rc.id AS charter_id, rc.version, rc.status AS charter_status, rc.job_purpose, rc.approved_by, rc.updated_at,
             (SELECT COUNT(*) FROM jd_accountabilities a WHERE a.role_charter_id = rc.id) AS accountability_count,
             (SELECT GROUP_CONCAT(e.full_name, ', ')
              FROM assignments asg JOIN employees e ON e.id = asg.employee_id
              WHERE asg.position_id = pos.id AND asg.is_current = 1) AS incumbents
      FROM positions pos
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN positions sup ON sup.id = pos.reports_to_position_id
      LEFT JOIN role_charters rc ON rc.id = (
        SELECT id FROM role_charters
        WHERE position_id = pos.id AND fiscal_year = ?
        ORDER BY version DESC LIMIT 1
      )
      WHERE pos.is_active = 1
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
    rows
  end

  def self.get_by_position(db, position_id, fiscal_year: 2026)
    pos = db.query_one(<<~SQL, [position_id.to_i])
      SELECT pos.*, ou.name AS org_unit_name, ou.short_name AS org_unit_short,
             sup.title AS reports_to_title, sup.code AS reports_to_code,
             l.region, l.mitra, l.company, l.district, l.is_hq,
             (SELECT GROUP_CONCAT(e.full_name, ', ')
              FROM assignments asg JOIN employees e ON e.id = asg.employee_id
              WHERE asg.position_id = pos.id AND asg.is_current = 1) AS incumbents
      FROM positions pos
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN positions sup ON sup.id = pos.reports_to_position_id
      LEFT JOIN locations l ON l.id = pos.location_id
      WHERE pos.id = ?
    SQL
    raise ArgumentError, 'Posisi tidak ditemukan.' unless pos

    rc_row = db.query_one(<<~SQL, [position_id.to_i, fiscal_year.to_i])
      SELECT rc.*, pos.code AS position_code, pos.title AS position_title, pos.position_level,
             ou.name AS org_unit_name, ou.short_name AS org_unit_short,
             pos.reports_to_position_id, sup.title AS reports_to_title,
             (SELECT COUNT(*) FROM jd_accountabilities a WHERE a.role_charter_id = rc.id) AS accountability_count
      FROM role_charters rc
      JOIN positions pos ON pos.id = rc.position_id
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN positions sup ON sup.id = pos.reports_to_position_id
      WHERE rc.position_id = ? AND rc.fiscal_year = ?
      ORDER BY rc.version DESC LIMIT 1
    SQL

    accountabilities = []
    if rc_row
      accountabilities = db.query(<<~SQL, [rc_row['id']])
        SELECT a.*,
               pa.code AS parent_code, pa.area AS parent_area, pa.statement AS parent_statement,
               pp.title AS parent_position_title,
               (SELECT COUNT(*) FROM jd_accountabilities c WHERE c.parent_accountability_id = a.id) AS child_count
        FROM jd_accountabilities a
        LEFT JOIN jd_accountabilities pa ON pa.id = a.parent_accountability_id
        LEFT JOIN positions pp ON pp.id = pa.position_id
        WHERE a.role_charter_id = ?
        ORDER BY a.sort_order, a.id
      SQL
    end

    approval = nil
    if rc_row && rc_row['approval_request_id']
      approval = Workflow.get_request(db, rc_row['approval_request_id'])
    end

    {
      'position' => pos,
      'charter' => hydrate(rc_row),
      'accountabilities' => accountabilities,
      'parent_accountabilities' => fetch_parent_accountabilities(db, pos['reports_to_position_id'], fiscal_year),
      'approval' => approval
    }
  end

  def self.fetch_parent_accountabilities(db, parent_position_id, fiscal_year)
    return [] unless parent_position_id
    db.query(<<~SQL, [parent_position_id.to_i, fiscal_year.to_i, parent_position_id.to_i, fiscal_year.to_i])
      SELECT a.id, a.code, a.area, a.statement, p.title AS position_title
      FROM jd_accountabilities a
      JOIN role_charters rc ON rc.id = a.role_charter_id
      JOIN positions p ON p.id = rc.position_id
      WHERE rc.position_id = ? AND rc.fiscal_year = ?
        AND rc.id = (SELECT id FROM role_charters WHERE position_id = ? AND fiscal_year = ? ORDER BY version DESC LIMIT 1)
      ORDER BY a.sort_order, a.id
    SQL
  end

  # Full cascading tree starting from root_position_id (default: root DIVISION_HEAD)
  def self.cascading_tree(db, root_position_id: nil, fiscal_year: 2026)
    fy = fiscal_year.to_i
    if root_position_id.nil? || root_position_id.to_s.empty?
      root = db.query_one("SELECT id FROM positions WHERE is_active = 1 AND reports_to_position_id IS NULL ORDER BY id LIMIT 1")
      return { 'root' => nil } unless root
      root_position_id = root['id']
    end

    rows = db.query(<<~SQL, [fy, root_position_id.to_i])
      SELECT pos.id, pos.code, pos.title, pos.position_level, pos.grade_min, pos.grade_max,
             pos.reports_to_position_id, ou.name AS org_unit_name, ou.short_name AS org_unit_short,
             pp.depth,
             rc.id AS charter_id, rc.status AS charter_status, rc.job_purpose, rc.version, rc.approved_by,
             (SELECT GROUP_CONCAT(e.full_name, ', ')
              FROM assignments asg JOIN employees e ON e.id = asg.employee_id
              WHERE asg.position_id = pos.id AND asg.is_current = 1) AS incumbents
      FROM position_path pp
      JOIN positions pos ON pos.id = pp.descendant_id AND pos.is_active = 1
      JOIN org_units ou ON ou.id = pos.org_unit_id
      LEFT JOIN role_charters rc ON rc.id = (
        SELECT id FROM role_charters
        WHERE position_id = pos.id AND fiscal_year = ?
        ORDER BY version DESC LIMIT 1
      )
      WHERE pp.ancestor_id = ?
      ORDER BY pp.depth, ou.sort_order, pos.title
    SQL

    charter_ids = rows.map { |r| r['charter_id'] }.compact.uniq
    acc_by_charter = Hash.new { |h, k| h[k] = [] }
    unless charter_ids.empty?
      accs = db.query("SELECT * FROM jd_accountabilities WHERE role_charter_id IN (#{charter_ids.map(&:to_i).join(',')}) ORDER BY sort_order, id")
      accs.each { |a| acc_by_charter[a['role_charter_id'].to_i] << a }
    end

    by_id = {}
    rows.each do |r|
      by_id[r['id'].to_i] = r.merge(
        'accountabilities' => r['charter_id'] ? acc_by_charter[r['charter_id'].to_i] : [],
        'children' => []
      )
    end

    root_node = by_id[root_position_id.to_i]
    rows.each do |r|
      pid = r['reports_to_position_id'] ? r['reports_to_position_id'].to_i : nil
      next if r['id'].to_i == root_position_id.to_i
      by_id[pid]['children'] << by_id[r['id'].to_i] if pid && by_id[pid]
    end

    { 'root' => root_node, 'total_positions' => rows.size }
  end

  def self.upsert_charter(db, data, actor:)
    pos_id = data['position_id'].to_i
    fy = (data['fiscal_year'] || 2026).to_i
    raise ArgumentError, 'position_id wajib diisi.' if pos_id <= 0
    raise ArgumentError, 'Tujuan jabatan (job_purpose) wajib diisi.' if data['job_purpose'].to_s.strip.empty?

    pos = db.query_one('SELECT * FROM positions WHERE id = ?', [pos_id])
    raise ArgumentError, 'Posisi tidak ditemukan.' unless pos

    existing = db.query_one(
      'SELECT * FROM role_charters WHERE position_id = ? AND fiscal_year = ? ORDER BY version DESC LIMIT 1',
      [pos_id, fy]
    )

    payload = {
      job_purpose: data['job_purpose'].to_s.strip,
      authority_notes: data['authority_notes'].to_s.strip,
      qualifications: data['qualifications'].to_s.strip,
      competencies_json: JSON.generate(data['competencies'].is_a?(Array) ? data['competencies'] : []),
      kpi_highlights_json: JSON.generate(data['kpi_highlights'].is_a?(Array) ? data['kpi_highlights'] : []),
      working_relationships_json: JSON.generate(data['working_relationships'].is_a?(Array) ? data['working_relationships'] : []),
      updated_by: actor ? actor['username'] : 'system',
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }

    if existing && %w[DRAFT REVISION REJECTED].include?(existing['status'])
      db.update('role_charters', existing['id'], payload)
      cid = existing['id']
      Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'role_charter', entity_id: cid,
                summary: "Ubah Role Charter #{pos['code']} (v#{existing['version']})")
    elsif existing && existing['status'] == 'APPROVED'
      # Create next version cleanly preserving approved history
      new_ver = existing['version'].to_i + 1
      cid = db.insert('role_charters', payload.merge(
        position_id: pos_id, fiscal_year: fy, version: new_ver, status: 'DRAFT'
      ))
      # Copy previous accountabilities so user edits incrementally
      old_accs = db.query('SELECT * FROM jd_accountabilities WHERE role_charter_id = ?', [existing['id']])
      old_accs.each do |a|
        db.insert('jd_accountabilities', {
          role_charter_id: cid, position_id: pos_id,
          parent_accountability_id: a['parent_accountability_id'],
          code: a['code'], area: a['area'], statement: a['statement'],
          output_indicator: a['output_indicator'], weight_pct: a['weight_pct'], sort_order: a['sort_order']
        })
      end
      Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'role_charter', entity_id: cid,
                summary: "Buat versi baru Role Charter #{pos['code']} (v#{new_ver})")
    elsif existing
      raise ArgumentError, "Role Charter sedang dalam proses approval (#{existing['status']})."
    else
      cid = db.insert('role_charters', payload.merge(
        position_id: pos_id, fiscal_year: fy, version: 1, status: 'DRAFT'
      ))
      Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'role_charter', entity_id: cid,
                summary: "Buat Role Charter #{pos['code']} (FY #{fy})")
    end

    get_by_position(db, pos_id, fiscal_year: fy)
  end

  def self.save_accountability(db, charter_id, data, actor:)
    rc = db.query_one('SELECT * FROM role_charters WHERE id = ?', [charter_id.to_i])
    raise ArgumentError, 'Role Charter tidak ditemukan.' unless rc
    raise ArgumentError, 'Area dan pernyataan akuntabilitas wajib diisi.' if data['area'].to_s.strip.empty? || data['statement'].to_s.strip.empty?

    parent_id = data['parent_accountability_id'].to_s.strip.empty? ? nil : data['parent_accountability_id'].to_i
    fields = {
      parent_accountability_id: parent_id,
      code: (data['code'].to_s.strip.empty? ? "ACC-#{Time.now.to_i % 10000}" : data['code'].to_s.strip.upcase),
      area: data['area'].to_s.strip,
      statement: data['statement'].to_s.strip,
      output_indicator: data['output_indicator'].to_s.strip,
      weight_pct: (data['weight_pct'] || 0).to_f,
      sort_order: (data['sort_order'] || 0).to_i,
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }

    if data['id'] && !data['id'].to_s.empty?
      db.update('jd_accountabilities', data['id'].to_i, fields)
      aid = data['id'].to_i
      Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'jd_accountability', entity_id: aid,
                summary: "Ubah akuntabilitas #{fields[:code]}")
    else
      aid = db.insert('jd_accountabilities', fields.merge(role_charter_id: rc['id'], position_id: rc['position_id']))
      Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'jd_accountability', entity_id: aid,
                summary: "Tambah akuntabilitas #{fields[:code]}")
    end
    get_by_position(db, rc['position_id'], fiscal_year: rc['fiscal_year'])
  end

  def self.delete_accountability(db, id, actor:)
    row = db.query_one('SELECT * FROM jd_accountabilities WHERE id = ?', [id.to_i])
    raise ArgumentError, 'Akuntabilitas tidak ditemukan.' unless row
    db.execute('DELETE FROM jd_accountabilities WHERE id = ?', [id.to_i])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'jd_accountability', entity_id: id,
              summary: "Hapus akuntabilitas #{row['code']}")
    { 'ok' => true }
  end

  def self.submit_for_approval(db, charter_id, actor:, comment: nil)
    rc = db.query_one(<<~SQL, [charter_id.to_i])
      SELECT rc.*, pos.code AS position_code, pos.title AS position_title, pos.location_id
      FROM role_charters rc
      JOIN positions pos ON pos.id = rc.position_id
      WHERE rc.id = ?
    SQL
    raise ArgumentError, 'Role Charter tidak ditemukan.' unless rc
    raise ArgumentError, "Role Charter sudah berstatus #{rc['status']}." unless %w[DRAFT REVISION REJECTED].include?(rc['status'])

    Workflow.submit_request(
      db,
      doc_type: 'JD',
      entity_type: 'role_charter',
      entity_id: rc['id'],
      title: "Role Charter & JD: #{rc['position_title']} (v#{rc['version']})",
      summary: rc['job_purpose'].to_s[0, 180],
      position_id: rc['position_id'],
      location_id: rc['location_id'],
      actor: actor,
      comment: comment
    )
    get_by_position(db, rc['position_id'], fiscal_year: rc['fiscal_year'])
  end
end
