# frozen_string_literal: true
require_relative 'audit'

module MasterData
  # --- Locations (4-level: Region -> Mitra -> Company -> District + HQ) ---

  def self.list_locations(db, region: nil, mitra: nil, company: nil, district: nil, include_inactive: false)
    where = []
    params = []
    where << 'is_active = 1' unless include_inactive
    { 'region' => region, 'mitra' => mitra, 'company' => company, 'district' => district }.each do |k, v|
      next if v.nil? || v.to_s.strip.empty?
      where << "#{k} = ?"
      params << v.to_s.strip
    end
    sql = 'SELECT * FROM locations'
    sql += " WHERE #{where.join(' AND ')}" unless where.empty?
    sql += ' ORDER BY is_hq DESC, region, mitra, company, district'
    db.query(sql, params)
  end

  def self.location_filter_options(db, region: nil, mitra: nil, company: nil)
    all = db.query('SELECT region, mitra, company, district, is_hq FROM locations WHERE is_active = 1 ORDER BY is_hq DESC, region, mitra, company, district')
    regions = all.map { |r| r['region'] }.uniq
    r_filtered = region && !region.empty? ? all.select { |r| r['region'] == region } : all
    mitras = r_filtered.map { |r| r['mitra'] }.uniq
    m_filtered = mitra && !mitra.empty? ? r_filtered.select { |r| r['mitra'] == mitra } : r_filtered
    companies = m_filtered.map { |r| r['company'] }.reject { |v| v.nil? || v.empty? || v == '-' }.uniq
    c_filtered = company && !company.empty? ? m_filtered.select { |r| r['company'] == company } : m_filtered
    districts = c_filtered.map { |r| r['district'] }.reject { |v| v.nil? || v.empty? || v == '-' }.uniq
    {
      'regions' => regions,
      'mitras' => mitras,
      'companies' => companies,
      'districts' => districts
    }
  end

  def self.create_location(db, data, actor:)
    code = data['code'].to_s.strip.upcase
    raise ArgumentError, 'Kode lokasi wajib diisi.' if code.empty?
    %w[region mitra company district].each do |f|
      raise ArgumentError, "Field #{f} wajib diisi." if data[f].to_s.strip.empty?
    end
    id = db.insert('locations', {
      code: code,
      region: data['region'].to_s.strip,
      mitra: data['mitra'].to_s.strip,
      company: data['company'].to_s.strip,
      district: data['district'].to_s.strip,
      is_hq: data['is_hq'] ? 1 : 0,
      is_active: data.key?('is_active') ? (data['is_active'] ? 1 : 0) : 1,
      notes: data['notes']
    })
    row = db.query_one('SELECT * FROM locations WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'location', entity_id: id,
              summary: "Tambah lokasi #{code} (#{row['region']}/#{row['mitra']}/#{row['company']}/#{row['district']})", after: row)
    row
  end

  def self.update_location(db, id, data, actor:)
    before = db.query_one('SELECT * FROM locations WHERE id = ?', [id])
    raise ArgumentError, 'Lokasi tidak ditemukan.' unless before
    updates = {}
    %w[code region mitra company district notes].each do |f|
      updates[f] = data[f].to_s.strip if data.key?(f) && !data[f].nil?
    end
    updates['code'] = updates['code'].upcase if updates['code']
    updates['is_hq'] = data['is_hq'] ? 1 : 0 if data.key?('is_hq')
    updates['is_active'] = data['is_active'] ? 1 : 0 if data.key?('is_active')
    updates['updated_at'] = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    db.update('locations', id, updates)
    after = db.query_one('SELECT * FROM locations WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'location', entity_id: id,
              summary: "Ubah lokasi #{after['code']}", before: before, after: after)
    after
  end

  def self.delete_location(db, id, actor:)
    before = db.query_one('SELECT * FROM locations WHERE id = ?', [id])
    raise ArgumentError, 'Lokasi tidak ditemukan.' unless before
    db.update('locations', id, { is_active: 0, updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S') })
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'location', entity_id: id,
              summary: "Nonaktifkan lokasi #{before['code']}", before: before)
    { 'ok' => true }
  end

  # --- Grade Bands (1-20) ---

  def self.list_grade_bands(db)
    db.query('SELECT * FROM grade_bands ORDER BY sort_order, id')
  end

  def self.update_grade_band(db, id, data, actor:)
    before = db.query_one('SELECT * FROM grade_bands WHERE id = ?', [id])
    raise ArgumentError, 'Grade band tidak ditemukan.' unless before
    gmin = (data['grade_min'] || before['grade_min']).to_i
    gmax = (data['grade_max'] || before['grade_max']).to_i
    raise ArgumentError, 'Grade harus antara 1 dan 20.' unless (1..20).cover?(gmin) && (1..20).cover?(gmax)
    raise ArgumentError, 'Grade minimum tidak boleh lebih besar dari maksimum.' if gmin > gmax

    updates = {
      label: data['label'] ? data['label'].to_s.strip : before['label'],
      grade_min: gmin,
      grade_max: gmax,
      notes: data.key?('notes') ? data['notes'] : before['notes'],
      updated_at: Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    }
    db.update('grade_bands', id, updates)
    after = db.query_one('SELECT * FROM grade_bands WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'grade_band', entity_id: id,
              summary: "Ubah grade band #{after['position_level']} (#{gmin}-#{gmax})", before: before, after: after)
    after
  end

  # --- Approval Limits Master ---

  def self.list_approval_limits(db, doc_type: nil)
    if doc_type && !doc_type.empty?
      db.query('SELECT * FROM approval_limits WHERE doc_type = ? ORDER BY tier_order, min_amount', [doc_type])
    else
      db.query('SELECT * FROM approval_limits ORDER BY doc_type, tier_order, min_amount')
    end
  end

  def self.create_approval_limit(db, data, actor:)
    raise ArgumentError, 'doc_type wajib diisi.' if data['doc_type'].to_s.strip.empty?
    raise ArgumentError, 'required_level wajib diisi.' if data['required_level'].to_s.strip.empty?
    id = db.insert('approval_limits', {
      doc_type: data['doc_type'].to_s.strip.upcase,
      doc_label: (data['doc_label'] || data['doc_type']).to_s.strip,
      tier_order: (data['tier_order'] || 1).to_i,
      min_amount: (data['min_amount'] || 0).to_f,
      max_amount: data['max_amount'].nil? || data['max_amount'].to_s.strip.empty? ? nil : data['max_amount'].to_f,
      required_level: data['required_level'].to_s.strip.upcase,
      secondary_role: data['secondary_role'].to_s.strip.empty? ? nil : data['secondary_role'].to_s.strip,
      requires_special_justification: data['requires_special_justification'] ? 1 : 0,
      sla_hours: (data['sla_hours'] || 48).to_i,
      is_active: data.key?('is_active') ? (data['is_active'] ? 1 : 0) : 1,
      notes: data['notes'],
      updated_by: actor.is_a?(Hash) ? actor['username'] : 'system'
    })
    row = db.query_one('SELECT * FROM approval_limits WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'CREATE', entity_type: 'approval_limit', entity_id: id,
              summary: "Tambah limit approval #{row['doc_type']} -> #{row['required_level']}", after: row)
    row
  end

  def self.update_approval_limit(db, id, data, actor:)
    before = db.query_one('SELECT * FROM approval_limits WHERE id = ?', [id])
    raise ArgumentError, 'Aturan limit approval tidak ditemukan.' unless before
    updates = {}
    %w[doc_type doc_label required_level secondary_role notes].each do |f|
      updates[f] = data[f].to_s.strip if data.key?(f)
    end
    updates['doc_type'] = updates['doc_type'].upcase if updates['doc_type']
    updates['required_level'] = updates['required_level'].upcase if updates['required_level']
    updates['secondary_role'] = nil if updates.key?('secondary_role') && updates['secondary_role'].empty?
    updates['tier_order'] = data['tier_order'].to_i if data.key?('tier_order')
    updates['min_amount'] = data['min_amount'].to_f if data.key?('min_amount')
    if data.key?('max_amount')
      updates['max_amount'] = data['max_amount'].nil? || data['max_amount'].to_s.strip.empty? ? nil : data['max_amount'].to_f
    end
    updates['sla_hours'] = data['sla_hours'].to_i if data.key?('sla_hours')
    updates['requires_special_justification'] = data['requires_special_justification'] ? 1 : 0 if data.key?('requires_special_justification')
    updates['is_active'] = data['is_active'] ? 1 : 0 if data.key?('is_active')
    updates['updated_by'] = actor.is_a?(Hash) ? actor['username'] : 'system'
    updates['updated_at'] = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
    db.update('approval_limits', id, updates)
    after = db.query_one('SELECT * FROM approval_limits WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'UPDATE', entity_type: 'approval_limit', entity_id: id,
              summary: "Ubah limit approval #{after['doc_type']} (#{after['min_amount']} - #{after['max_amount'] || '∞'})", before: before, after: after)
    after
  end

  def self.delete_approval_limit(db, id, actor:)
    before = db.query_one('SELECT * FROM approval_limits WHERE id = ?', [id])
    raise ArgumentError, 'Aturan limit approval tidak ditemukan.' unless before
    db.execute('DELETE FROM approval_limits WHERE id = ?', [id])
    Audit.log(db, actor: actor, action: 'DELETE', entity_type: 'approval_limit', entity_id: id,
              summary: "Hapus limit approval #{before['doc_type']} tier #{before['tier_order']}", before: before)
    { 'ok' => true }
  end
end
