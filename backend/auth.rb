# frozen_string_literal: true
require 'digest'
require 'securerandom'
require 'time'

module Auth
  ROLES = %w[
    super_admin
    hr_admin
    finance
    procurement
    division_head
    dept_head
    sub_dept_head
    section_head
    officer
    specialist
    viewer
  ].freeze

  ROLE_LABELS = {
    'super_admin' => 'Super Admin',
    'hr_admin' => 'HR / Planning Admin',
    'finance' => 'Finance Controller',
    'procurement' => 'Procurement Officer',
    'division_head' => 'Division Head',
    'dept_head' => 'Department Head',
    'sub_dept_head' => 'Sub Department Head',
    'section_head' => 'Section Head',
    'officer' => 'Officer',
    'specialist' => 'Specialist',
    'viewer' => 'Viewer / Auditor'
  }.freeze

  PERMISSIONS = {
    manage_users: %w[super_admin],
    manage_master: %w[super_admin hr_admin finance],
    manage_profile: %w[super_admin hr_admin division_head],
    manage_org: %w[super_admin hr_admin],
    manage_manpower: %w[super_admin hr_admin],
    view_sensitive_hr: %w[super_admin hr_admin],
    view_audit: %w[super_admin hr_admin division_head finance],
    manage_charter: %w[super_admin hr_admin division_head dept_head sub_dept_head section_head],
    manage_kpi: %w[super_admin hr_admin division_head dept_head sub_dept_head section_head],
    input_kpi_actual: %w[super_admin hr_admin division_head dept_head sub_dept_head section_head officer specialist],
    manage_budget: %w[super_admin finance division_head dept_head sub_dept_head section_head],
    create_pr: %w[super_admin finance procurement division_head dept_head sub_dept_head section_head officer specialist],
    manage_po: %w[super_admin procurement finance],
    manage_asset: %w[super_admin hr_admin finance procurement division_head dept_head sub_dept_head section_head],
    manage_development: %w[super_admin hr_admin division_head dept_head sub_dept_head section_head]
  }.freeze

  def self.hash_password(password, salt)
    Digest::SHA256.hexdigest("#{salt}:#{password}:neworg_planning_v1")
  end

  def self.can?(user, permission)
    return false unless user
    allowed = PERMISSIONS[permission.to_sym]
    return false unless allowed
    allowed.include?(user['role'])
  end

  def self.create_session(db, user_id, ttl_hours: 24 * 7)
    token = SecureRandom.hex(32)
    expires_at = (Time.now.utc + ttl_hours * 3600).strftime('%Y-%m-%d %H:%M:%S')
    db.insert('sessions', {
      token: token,
      user_id: user_id,
      expires_at: expires_at
    })
    { 'token' => token, 'expires_at' => expires_at }
  end

  def self.user_from_token(db, token)
    return nil if token.nil? || token.strip.empty?
    row = db.query_one(<<~SQL, [token.strip])
      SELECT u.id, u.username, u.full_name, u.email, u.role, u.position_id, u.org_unit_id, u.is_active,
             s.expires_at
      FROM sessions s
      JOIN users u ON u.id = s.user_id
      WHERE s.token = ? AND u.is_active = 1
    SQL
    return nil unless row
    if row['expires_at'] && Time.parse(row['expires_at'] + ' UTC') < Time.now.utc
      db.execute('DELETE FROM sessions WHERE token = ?', [token.strip])
      return nil
    end
    scopes = db.query('SELECT id, region, mitra, company, district FROM user_scopes WHERE user_id = ?', [row['id']])
    row['scopes'] = scopes
    row['role_label'] = ROLE_LABELS[row['role']] || row['role']
    row['permissions'] = PERMISSIONS.keys.each_with_object({}) { |k, h| h[k.to_s] = can?(row, k) }
    row.delete('expires_at')
    row
  end

  def self.authenticate(db, username, password)
    return nil if username.to_s.strip.empty? || password.to_s.empty?
    u = db.query_one('SELECT * FROM users WHERE lower(username) = ? AND is_active = 1', [username.strip.downcase])
    return nil unless u
    return nil unless hash_password(password, u['salt']) == u['password_hash']
    u
  end

  def self.destroy_session(db, token)
    return if token.nil? || token.empty?
    db.execute('DELETE FROM sessions WHERE token = ?', [token])
  end

  # Build SQL WHERE clause restricting a query joined with `locations` alias (e.g. "l")
  # according to user's 4-level location scopes (empty scopes = unrestricted).
  def self.location_scope_sql(user, loc_alias: 'l')
    return ['1=1', []] if user.nil? || %w[super_admin hr_admin division_head].include?(user['role'])
    scopes = user['scopes'] || []
    return ['1=1', []] if scopes.empty?

    clauses = []
    params = []
    scopes.each do |sc|
      sub = []
      %w[region mitra company district].each do |lvl|
        val = sc[lvl].to_s.strip
        next if val.empty? || val == '*'
        sub << "#{loc_alias}.#{lvl} = ?"
        params << val
      end
      clauses << (sub.empty? ? '1=1' : "(#{sub.join(' AND ')})")
    end
    ["(#{clauses.join(' OR ')})", params]
  end

  # Check if user has an explicit Org/Position subtree scope
  def self.position_allowed_ids(db, user)
    return nil if user.nil? || %w[super_admin hr_admin division_head viewer].include?(user['role'])
    return nil unless user['position_id']
    rows = db.query('SELECT descendant_id FROM position_path WHERE ancestor_id = ?', [user['position_id']])
    rows.map { |r| r['descendant_id'] }
  end

  def self.public_user_row(db, row)
    scopes = db.query('SELECT id, region, mitra, company, district FROM user_scopes WHERE user_id = ?', [row['id']])
    {
      'id' => row['id'],
      'username' => row['username'],
      'full_name' => row['full_name'],
      'email' => row['email'],
      'role' => row['role'],
      'role_label' => ROLE_LABELS[row['role']] || row['role'],
      'position_id' => row['position_id'],
      'org_unit_id' => row['org_unit_id'],
      'is_active' => row['is_active'].to_i == 1,
      'scopes' => scopes,
      'created_at' => row['created_at']
    }
  end
end
