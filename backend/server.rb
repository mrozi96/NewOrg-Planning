#!/usr/bin/env ruby
# frozen_string_literal: true
require 'webrick'
require 'json'
require 'uri'
require 'cgi'
require 'fileutils'
require 'tempfile'
require 'base64'
require 'time'

APP_ROOT = File.expand_path('..', __dir__)
$LOAD_PATH.unshift(File.join(APP_ROOT, 'backend'))

require 'db'
require 'audit'
require 'auth'
require 'master_data'
require 'organization'
require 'manpower'
require 'importer'
require 'workflow'
require 'role_charter'
require 'kpi'
require 'manning_calc'
require 'budget'
require 'procurement'
require 'asset'
require 'development'
require 'ai_agent'
require 'seed'

PORT = (ENV['PORT'] || 8090).to_i
DB_PATH = File.join(APP_ROOT, 'data', 'neworg_planning.db')
SCHEMA_PATH = File.join(APP_ROOT, 'db', 'schema.sql')
PUBLIC_DIR = File.join(APP_ROOT, 'public')
UPLOAD_DIR = File.join(APP_ROOT, 'uploads')

FileUtils.mkdir_p(UPLOAD_DIR)
FileUtils.mkdir_p(File.dirname(DB_PATH))

db = DB.new(DB_PATH)
db.init_schema(SCHEMA_PATH)
Seed.run!(db)

def json_res(res, status, payload)
  res.status = status
  res['Content-Type'] = 'application/json; charset=utf-8'
  res['Cache-Control'] = 'no-store'
  res.body = JSON.generate(payload)
end

def read_json(req)
  body = req.body.to_s
  return {} if body.strip.empty?
  JSON.parse(body)
rescue JSON::ParserError
  raise ArgumentError, 'Format JSON tidak valid.'
end

def extract_token(req)
  auth = req['Authorization'].to_s
  return auth.sub(/\ABearer\s+/i, '').strip if auth =~ /\ABearer\s+/i
  req.cookies.each do |c|
    return c.value if c.name == 'neworg_token'
  end
  nil
end

def require_auth(db, req, res)
  user = Auth.user_from_token(db, extract_token(req))
  unless user
    json_res(res, 401, { 'error' => 'Sesi tidak valid atau telah berakhir. Silakan login kembali.' })
    return nil
  end
  user
end

def require_perm(user, perm, res)
  unless Auth.can?(user, perm)
    json_res(res, 403, { 'error' => "Akses ditolak: butuh hak #{perm}." })
    return false
  end
  true
end

def parse_uploaded_table(payload)
  filename = payload['filename'].to_s.downcase
  if payload['csv_text'] && !payload['csv_text'].to_s.empty?
    return Importer.parse_csv_text(payload['csv_text'])
  elsif payload['file_base64'] && !payload['file_base64'].to_s.empty?
    raw = Base64.decode64(payload['file_base64'])
    if filename.end_with?('.xlsx')
      Tempfile.create(['import_', '.xlsx']) do |tf|
        tf.binmode
        tf.write(raw)
        tf.flush
        return Importer.parse_xlsx_file(tf.path)
      end
    else
      return Importer.parse_csv_text(raw.force_encoding('UTF-8'))
    end
  end
  raise ArgumentError, 'Tidak ada data file (csv_text atau file_base64) yang dikirim.'
end

MIME_TYPES = {
  '.html' => 'text/html; charset=utf-8',
  '.css' => 'text/css; charset=utf-8',
  '.js' => 'application/javascript; charset=utf-8',
  '.json' => 'application/json; charset=utf-8',
  '.svg' => 'image/svg+xml',
  '.png' => 'image/png',
  '.jpg' => 'image/jpeg',
  '.jpeg' => 'image/jpeg',
  '.ico' => 'image/x-icon',
  '.csv' => 'text/csv; charset=utf-8'
}.freeze

server = WEBrick::HTTPServer.new(
  Port: PORT,
  BindAddress: '0.0.0.0',
  Logger: WEBrick::Log.new($stdout, WEBrick::Log::INFO),
  AccessLog: []
)

class RouterServlet < WEBrick::HTTPServlet::AbstractServlet
  def initialize(server, handler)
    super(server)
    @handler = handler
  end

  %i[do_GET do_POST do_PUT do_PATCH do_DELETE do_OPTIONS].each do |m|
    define_method(m) { |req, res| @handler.call(req, res) }
  end
end

handler = proc do |req, res|
  path = req.path.sub(%r{/+}, '/')
  method = req.request_method.upcase
  q = req.query || {}

  begin
    # --- Health ---
    if path == '/api/health' && method == 'GET'
      next json_res(res, 200, { 'ok' => true, 'app' => 'NewOrg-Planning', 'time' => Time.now.utc.iso8601 })
    end

    # --- Auth ---
    if path == '/api/auth/login' && method == 'POST'
      data = read_json(req)
      u = Auth.authenticate(db, data['username'], data['password'])
      unless u
        next json_res(res, 401, { 'error' => 'Username atau password salah.' })
      end
      sess = Auth.create_session(db, u['id'])
      user = Auth.user_from_token(db, sess['token'])
      Audit.log(db, actor: user, action: 'LOGIN', entity_type: 'auth', entity_id: u['id'], summary: "Login #{u['username']}")
      next json_res(res, 200, { 'token' => sess['token'], 'expires_at' => sess['expires_at'], 'user' => user })
    end

    if path == '/api/auth/logout' && method == 'POST'
      tok = extract_token(req)
      u = Auth.user_from_token(db, tok)
      Auth.destroy_session(db, tok)
      Audit.log(db, actor: u, action: 'LOGOUT', entity_type: 'auth', entity_id: u&.dig('id'), summary: "Logout #{u&.dig('username')}") if u
      next json_res(res, 200, { 'ok' => true })
    end

    if path == '/api/auth/me' && method == 'GET'
      user = require_auth(db, req, res)
      next unless user
      next json_res(res, 200, { 'user' => user })
    end

    # --- API Routes (Authenticated) ---
    if path.start_with?('/api/')
      user = require_auth(db, req, res)
      next unless user

      # Dashboard Overview (Executive Integrated M1-M8)
      if path == '/api/dashboard' && method == 'GET'
        fy = (q['fiscal_year'] || 2026).to_i
        loc_args = { region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'] }
        summary = Manpower.manning_summary(db, user: user, fiscal_year: fy, **loc_args)
        kpi_sc = Kpi.scorecard(db, user: user, fiscal_year: fy, period_filter: 'YTD', **loc_args)
        bdg = Budget.list_lines(db, user: user, fiscal_year: fy, **loc_args)
        prs = Procurement.list_prs(db, user: user, fiscal_year: fy, **loc_args)
        ast = Asset.list_assets(db, user: user, **loc_args)
        profile = Organization.get_profile(db, fiscal_year: fy)
        org_counts = db.query('SELECT unit_type, COUNT(*) AS c FROM org_units WHERE is_active = 1 GROUP BY unit_type')
        loc_count = db.query_one('SELECT COUNT(*) AS c FROM locations WHERE is_active = 1')['c'].to_i
        emp_count = db.query_one('SELECT COUNT(*) AS c FROM employees WHERE is_active = 1')['c'].to_i
        recent_audits = Auth.can?(user, :view_audit) ? Audit.list(db, limit: 8) : []
        next json_res(res, 200, {
          'fiscal_year' => fy,
          'profile' => profile,
          'manning' => summary,
          'kpi_summary' => {
            'overall' => kpi_sc['overall'],
            'by_department' => kpi_sc['by_department']
          },
          'budget_summary' => {
            'totals' => bdg['totals'],
            'by_department' => bdg['by_department']
          },
          'pr_summary' => {
            'total_prs' => prs.size,
            'special_prs' => prs.count { |p| p['pr_type'] == 'PR_SPECIAL' },
            'in_review' => prs.count { |p| %w[SUBMITTED IN_REVIEW].include?(p['status']) },
            'approved_waiting_po' => prs.count { |p| p['status'] == 'APPROVED' }
          },
          'asset_summary' => {
            'totals' => ast['totals'],
            'by_category' => ast['by_category']
          },
          'org_counts' => org_counts.each_with_object({}) { |r, h| h[r['unit_type']] = r['c'].to_i },
          'location_count' => loc_count,
          'employee_count' => emp_count,
          'pending_approvals' => Workflow.pending_count(db, user: user),
          'recent_audits' => recent_audits
        })
      end

      # --- M1: Division Profile ---
      if path == '/api/profiles' && method == 'GET'
        next json_res(res, 200, { 'items' => Organization.list_profiles(db) })
      end

      if path == '/api/profiles' && method == 'POST'
        next unless require_perm(user, :manage_profile, res)
        next json_res(res, 200, { 'item' => Organization.upsert_profile(db, read_json(req), actor: user) })
      end

      # --- Master Data: Locations ---
      if path == '/api/locations/filters' && method == 'GET'
        next json_res(res, 200, MasterData.location_filter_options(db, region: q['region'], mitra: q['mitra'], company: q['company']))
      end

      if path == '/api/locations' && method == 'GET'
        items = MasterData.list_locations(db, region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'],
                                          include_inactive: q['include_inactive'] == '1')
        next json_res(res, 200, { 'items' => items })
      end

      if path == '/api/locations' && method == 'POST'
        next unless require_perm(user, :manage_master, res)
        next json_res(res, 201, { 'item' => MasterData.create_location(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/locations/(\d+)\z}))
        lid = m[1].to_i
        if method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_master, res)
          next json_res(res, 200, { 'item' => MasterData.update_location(db, lid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_master, res)
          next json_res(res, 200, MasterData.delete_location(db, lid, actor: user))
        end
      end

      # --- Master Data: Grade Bands ---
      if path == '/api/grade-bands' && method == 'GET'
        next json_res(res, 200, { 'items' => MasterData.list_grade_bands(db) })
      end

      if (m = path.match(%r{\A/api/grade-bands/(\d+)\z})) && (method == 'PUT' || method == 'PATCH')
        next unless require_perm(user, :manage_master, res)
        next json_res(res, 200, { 'item' => MasterData.update_grade_band(db, m[1].to_i, read_json(req), actor: user) })
      end

      # --- Master Data: Approval Limits ---
      if path == '/api/approval-limits' && method == 'GET'
        next json_res(res, 200, { 'items' => MasterData.list_approval_limits(db, doc_type: q['doc_type']) })
      end

      if path == '/api/approval-limits' && method == 'POST'
        next unless require_perm(user, :manage_master, res)
        next json_res(res, 201, { 'item' => MasterData.create_approval_limit(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/approval-limits/(\d+)\z}))
        aid = m[1].to_i
        if method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_master, res)
          next json_res(res, 200, { 'item' => MasterData.update_approval_limit(db, aid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_master, res)
          next json_res(res, 200, MasterData.delete_approval_limit(db, aid, actor: user))
        end
      end

      # --- M2: Org Units ---
      if path == '/api/org-units' && method == 'GET'
        next json_res(res, 200, { 'items' => Organization.list_org_units(db, include_inactive: q['include_inactive'] == '1') })
      end

      if path == '/api/org-units' && method == 'POST'
        next unless require_perm(user, :manage_org, res)
        next json_res(res, 201, { 'item' => Organization.create_org_unit(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/org-units/(\d+)\z}))
        ouid = m[1].to_i
        if method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_org, res)
          next json_res(res, 200, { 'item' => Organization.update_org_unit(db, ouid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_org, res)
          next json_res(res, 200, Organization.delete_org_unit(db, ouid, actor: user))
        end
      end

      # --- M2: Positions & OChart ---
      if path == '/api/positions/tree' && method == 'GET'
        fy = (q['fiscal_year'] || 2026).to_i
        next json_res(res, 200, { 'roots' => Organization.ochart_tree(db, user: user, fiscal_year: fy) })
      end

      if path == '/api/positions' && method == 'GET'
        items = Organization.list_positions(
          db, user: user,
          org_unit_id: q['org_unit_id'], position_level: q['position_level'],
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'],
          q: q['q'], fiscal_year: (q['fiscal_year'] || 2026).to_i
        )
        next json_res(res, 200, { 'items' => items })
      end

      if path == '/api/positions' && method == 'POST'
        next unless require_perm(user, :manage_org, res)
        next json_res(res, 201, { 'item' => Organization.create_position(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/positions/(\d+)\z}))
        pid = m[1].to_i
        if method == 'GET'
          next json_res(res, 200, Organization.position_detail(db, pid, user: user, fiscal_year: (q['fiscal_year'] || 2026).to_i))
        elsif method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_org, res)
          next json_res(res, 200, { 'item' => Organization.update_position(db, pid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_org, res)
          next json_res(res, 200, Organization.delete_position(db, pid, actor: user))
        end
      end

      # --- M3: Manning Standards & Gap Analysis ---
      if path == '/api/manning/summary' && method == 'GET'
        res_data = Manpower.manning_summary(
          db, user: user, fiscal_year: (q['fiscal_year'] || 2026).to_i,
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'],
          dept_id: q['dept_id']
        )
        next json_res(res, 200, res_data)
      end

      if path == '/api/manning/standards' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        next json_res(res, 200, { 'item' => Manpower.upsert_manning_standard(db, read_json(req), actor: user) })
      end

      # --- M3+: Standard Manning Calculator ---
      if path == '/api/manning-calc/drivers/template.csv' && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = 'attachment; filename="template_driver_manning_neworg.csv"'
        res.body = "location_code,gross_ha,effective_ha,compartment_count,annual_planting_ha,annual_harvest_ha,peat_ha,tma_points,psp_plots,roster_system,microplanning_mode,mandah_camp_count,mandah_distance_km,mandah_surveyor_per_camp,notes\n" \
                   "PLG-SIMPANG_TIGA,31360,24500,645,4655,4165,13475,42,54,22-8,FULL,2,40,1.0,Distrik kelas A dengan 2 camp mandah\n" \
                   "RIAU-DURI_II,23296,18200,479,3458,3094,10010,31,40,11-4,GUIDE_PANCANG,1,30,1.0,Contoh mode Guide Pancang\n"
        next
      end

      if path == '/api/manning-calc/drivers' && method == 'GET'
        items = ManningCalc.list_drivers(
          db, user: user, fiscal_year: (q['fiscal_year'] || 2026).to_i,
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'], q: q['q']
        )
        next json_res(res, 200, { 'items' => items })
      end

      if path == '/api/manning-calc/drivers' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        next json_res(res, 200, { 'item' => ManningCalc.upsert_driver(db, read_json(req), actor: user) })
      end

      if path == '/api/manning-calc/drivers/import/preview' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, ManningCalc.preview_driver_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i))
      end

      if path == '/api/manning-calc/drivers/import/commit' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, ManningCalc.commit_driver_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i, actor: user))
      end

      if path == '/api/manning-calc/drivers/sync-iop' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        d = read_json(req)
        res_sync = ManningCalc.sync_drivers_from_iop!(
          db,
          fiscal_year: (d['fiscal_year'] || 2026).to_i,
          planting_type: d['planting_type'] || 'bankable',
          iop_db_path: d['iop_db_path'],
          actor: user
        )
        next json_res(res, 200, res_sync)
      end

      if path == '/api/manning-calc/mandah-sites' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        next json_res(res, 200, { 'item' => ManningCalc.save_mandah_site(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/manning-calc/mandah-sites/(\d+)\z})) && method == 'DELETE'
        next unless require_perm(user, :manage_manpower, res)
        next json_res(res, 200, ManningCalc.delete_mandah_site(db, m[1].to_i, actor: user))
      end

      if path == '/api/manning-calc/norms' && method == 'GET'
        next json_res(res, 200, {
          'items' => ManningCalc.list_norms(db),
          'roster_factors' => ManningCalc::ROSTER_FACTORS,
          'driver_keys' => ManningCalc::DRIVER_KEYS
        })
      end

      if path == '/api/manning-calc/norms' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        next json_res(res, 201, { 'item' => ManningCalc.save_norm(db, nil, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/manning-calc/norms/(\d+)/wla-tasks\z})) && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        next json_res(res, 200, { 'item' => ManningCalc.save_wla_task(db, m[1].to_i, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/manning-calc/wla-tasks/(\d+)\z})) && method == 'DELETE'
        next unless require_perm(user, :manage_manpower, res)
        next json_res(res, 200, ManningCalc.delete_wla_task(db, m[1].to_i, actor: user))
      end

      if (m = path.match(%r{\A/api/manning-calc/norms/(\d+)\z}))
        nid = m[1].to_i
        if method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_manpower, res)
          next json_res(res, 200, { 'item' => ManningCalc.save_norm(db, nid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_manpower, res)
          next json_res(res, 200, ManningCalc.delete_norm(db, nid, actor: user))
        end
      end

      if path == '/api/manning-calc/preview' && method == 'GET'
        next json_res(res, 200, ManningCalc.compute_preview(
          db, user: user, fiscal_year: (q['fiscal_year'] || 2026).to_i,
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'],
          dept_id: q['dept_id']
        ))
      end

      if path == '/api/manning-calc/simulations' && method == 'GET'
        next json_res(res, 200, { 'items' => ManningCalc.list_simulations(db, fiscal_year: q['fiscal_year']) })
      end

      if path == '/api/manning-calc/simulations' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        next json_res(res, 201, { 'item' => ManningCalc.create_simulation(db, read_json(req), user: user) })
      end

      if (m = path.match(%r{\A/api/manning-calc/simulations/(\d+)/export\.csv\z})) && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = "attachment; filename=\"manning_simulation_#{m[1]}.csv\""
        res.body = ManningCalc.export_simulation_csv(db, m[1].to_i)
        next
      end

      if (m = path.match(%r{\A/api/manning-calc/simulations/(\d+)/submit\z})) && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        d = read_json(req)
        next json_res(res, 200, ManningCalc.submit_simulation(db, m[1].to_i, actor: user, comment: d['comment']))
      end

      if (m = path.match(%r{\A/api/manning-calc/simulations/(\d+)/apply\z})) && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        next json_res(res, 200, { 'item' => ManningCalc.apply_simulation(db, m[1].to_i, actor: user) })
      end

      if (m = path.match(%r{\A/api/manning-calc/simulations/(\d+)\z})) && method == 'GET'
        next json_res(res, 200, { 'item' => ManningCalc.get_simulation(db, m[1].to_i) })
      end

      # --- M3: Employees ---
      if path == '/api/employees/template.csv' && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = 'attachment; filename="template_karyawan_neworg.csv"'
        res.body = "emp_no,full_name,grade,position_code,location_code,employment_status,email,phone,education,major,join_date\n" \
                   "PLN-0101,Contoh Nama Karyawan,7,POS-DP-PLG-SIMPANG_TIGA-OP,PLG-SIMPANG_TIGA,PERMANENT,nama@planning.local,081200000000,S1,Kehutanan,2026-01-15\n"
        next
      end

      if path == '/api/employees/import/preview' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        parsed = parse_uploaded_table(read_json(req))
        next json_res(res, 200, Manpower.preview_employee_import(db, parsed))
      end

      if path == '/api/employees/import/commit' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        parsed = parse_uploaded_table(read_json(req))
        next json_res(res, 200, Manpower.commit_employee_import(db, parsed, actor: user))
      end

      if path == '/api/employees' && method == 'GET'
        items = Manpower.list_employees(
          db, user: user,
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'],
          status: q['status'], q: q['q']
        )
        next json_res(res, 200, { 'items' => items, 'sensitive_allowed' => Auth.can?(user, :view_sensitive_hr) })
      end

      if path == '/api/employees' && method == 'POST'
        next unless require_perm(user, :manage_manpower, res)
        next json_res(res, 201, { 'item' => Manpower.create_employee(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/employees/(\d+)\z}))
        eid = m[1].to_i
        if method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_manpower, res)
          next json_res(res, 200, { 'item' => Manpower.update_employee(db, eid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_manpower, res)
          next json_res(res, 200, Manpower.delete_employee(db, eid, actor: user))
        end
      end

      # --- Admin: Users & Scopes ---
      if path == '/api/users' && method == 'GET'
        next unless require_perm(user, :manage_users, res)
        rows = db.query('SELECT * FROM users ORDER BY id')
        next json_res(res, 200, { 'items' => rows.map { |r| Auth.public_user_row(db, r) }, 'roles' => Auth::ROLE_LABELS })
      end

      if path == '/api/users' && method == 'POST'
        next unless require_perm(user, :manage_users, res)
        d = read_json(req)
        uname = d['username'].to_s.strip.downcase
        raise ArgumentError, 'Username dan password wajib diisi.' if uname.empty? || d['password'].to_s.empty?
        raise ArgumentError, 'Role tidak valid.' unless Auth::ROLES.include?(d['role'].to_s)
        salt = SecureRandom.hex(8)
        uid = db.insert('users', {
          username: uname,
          password_hash: Auth.hash_password(d['password'], salt),
          salt: salt,
          full_name: (d['full_name'] || uname).to_s.strip,
          email: d['email'],
          role: d['role'].to_s,
          position_id: Organization.blank_to_nil(d['position_id']),
          org_unit_id: Organization.blank_to_nil(d['org_unit_id']),
          is_active: 1
        })
        (d['scopes'] || []).each do |sc|
          db.insert('user_scopes', {
            user_id: uid,
            region: sc['region'].to_s.strip.empty? ? nil : sc['region'].to_s.strip,
            mitra: sc['mitra'].to_s.strip.empty? ? nil : sc['mitra'].to_s.strip,
            company: sc['company'].to_s.strip.empty? ? nil : sc['company'].to_s.strip,
            district: sc['district'].to_s.strip.empty? ? nil : sc['district'].to_s.strip
          })
        end
        row = db.query_one('SELECT * FROM users WHERE id = ?', [uid])
        Audit.log(db, actor: user, action: 'CREATE', entity_type: 'user', entity_id: uid, summary: "Tambah user #{uname} (#{d['role']})")
        next json_res(res, 201, { 'item' => Auth.public_user_row(db, row) })
      end

      if (m = path.match(%r{\A/api/users/(\d+)\z})) && (method == 'PUT' || method == 'PATCH')
        next unless require_perm(user, :manage_users, res)
        uid = m[1].to_i
        d = read_json(req)
        updates = {}
        updates['full_name'] = d['full_name'].to_s.strip if d.key?('full_name')
        updates['email'] = d['email'] if d.key?('email')
        updates['role'] = d['role'] if d.key?('role') && Auth::ROLES.include?(d['role'].to_s)
        updates['position_id'] = Organization.blank_to_nil(d['position_id']) if d.key?('position_id')
        updates['org_unit_id'] = Organization.blank_to_nil(d['org_unit_id']) if d.key?('org_unit_id')
        updates['is_active'] = d['is_active'] ? 1 : 0 if d.key?('is_active')
        if d['password'] && !d['password'].to_s.empty?
          salt = SecureRandom.hex(8)
          updates['salt'] = salt
          updates['password_hash'] = Auth.hash_password(d['password'], salt)
        end
        updates['updated_at'] = Time.now.utc.strftime('%Y-%m-%d %H:%M:%S')
        db.update('users', uid, updates)
        if d.key?('scopes') && d['scopes'].is_a?(Array)
          db.execute('DELETE FROM user_scopes WHERE user_id = ?', [uid])
          d['scopes'].each do |sc|
            db.insert('user_scopes', {
              user_id: uid,
              region: sc['region'].to_s.strip.empty? ? nil : sc['region'].to_s.strip,
              mitra: sc['mitra'].to_s.strip.empty? ? nil : sc['mitra'].to_s.strip,
              company: sc['company'].to_s.strip.empty? ? nil : sc['company'].to_s.strip,
              district: sc['district'].to_s.strip.empty? ? nil : sc['district'].to_s.strip
            })
          end
        end
        row = db.query_one('SELECT * FROM users WHERE id = ?', [uid])
        Audit.log(db, actor: user, action: 'UPDATE', entity_type: 'user', entity_id: uid, summary: "Ubah user #{row['username']}")
        next json_res(res, 200, { 'item' => Auth.public_user_row(db, row) })
      end

      # --- Admin: Audit Logs ---
      if path == '/api/audit-logs' && method == 'GET'
        next unless require_perm(user, :view_audit, res)
        items = Audit.list(db, entity_type: q['entity_type'], action: q['action'], q: q['q'], limit: (q['limit'] || 100).to_i)
        next json_res(res, 200, { 'items' => items })
      end

      # --- M4: Role Charter & Job Description (Cascading) ---
      if path == '/api/charters' && method == 'GET'
        fy = (q['fiscal_year'] || 2026).to_i
        next json_res(res, 200, { 'items' => RoleCharter.list_for_positions(db, fiscal_year: fy) })
      end

      if path == '/api/charters/cascade' && method == 'GET'
        fy = (q['fiscal_year'] || 2026).to_i
        next json_res(res, 200, RoleCharter.cascading_tree(db, root_position_id: q['root_position_id'], fiscal_year: fy))
      end

      if (m = path.match(%r{\A/api/charters/position/(\d+)\z})) && method == 'GET'
        fy = (q['fiscal_year'] || 2026).to_i
        next json_res(res, 200, RoleCharter.get_by_position(db, m[1].to_i, fiscal_year: fy))
      end

      if path == '/api/charters' && method == 'POST'
        next unless require_perm(user, :manage_charter, res)
        next json_res(res, 200, RoleCharter.upsert_charter(db, read_json(req), actor: user))
      end

      if (m = path.match(%r{\A/api/charters/(\d+)/accountabilities\z})) && method == 'POST'
        next unless require_perm(user, :manage_charter, res)
        next json_res(res, 200, RoleCharter.save_accountability(db, m[1].to_i, read_json(req), actor: user))
      end

      if (m = path.match(%r{\A/api/accountabilities/(\d+)\z})) && method == 'DELETE'
        next unless require_perm(user, :manage_charter, res)
        next json_res(res, 200, RoleCharter.delete_accountability(db, m[1].to_i, actor: user))
      end

      if (m = path.match(%r{\A/api/charters/(\d+)/submit\z})) && method == 'POST'
        next unless require_perm(user, :manage_charter, res)
        d = read_json(req)
        next json_res(res, 200, RoleCharter.submit_for_approval(db, m[1].to_i, actor: user, comment: d['comment']))
      end

      # --- M9: Approval Workflow Engine ---
      if path == '/api/approvals/pending-count' && method == 'GET'
        next json_res(res, 200, { 'count' => Workflow.pending_count(db, user: user) })
      end

      if path == '/api/approvals' && method == 'GET'
        items = Workflow.list_requests(
          db, user: user,
          scope: (q['scope'] || 'all'),
          status: q['status'],
          doc_type: q['doc_type']
        )
        next json_res(res, 200, { 'items' => items, 'pending_count' => Workflow.pending_count(db, user: user) })
      end

      if (m = path.match(%r{\A/api/approvals/(\d+)\z})) && method == 'GET'
        next json_res(res, 200, { 'item' => Workflow.get_request(db, m[1].to_i, user: user) })
      end

      if (m = path.match(%r{\A/api/approvals/(\d+)/act\z})) && method == 'POST'
        d = read_json(req)
        item = Workflow.act_on_request(db, request_id: m[1].to_i, action: d['action'], comment: d['comment'], actor: user)
        next json_res(res, 200, { 'item' => item, 'pending_count' => Workflow.pending_count(db, user: user) })
      end

      # --- M5: KPI Management & Cascading ---
      if path == '/api/kpi/template-targets.csv' && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = 'attachment; filename="template_kpi_targets_neworg.csv"'
        res.body = "code,name,position_code,parent_kpi_code,perspective,unit,polarity,frequency,aggregation,weight_pct,target_annual,threshold_green,threshold_yellow,score_cap\n" \
                   "KPI-DIST-001,Akurasi Rencana Petak Distrik,POS-DP-PLG-SIMPANG_TIGA-H,KPI-PLG-01,PLANNING_OPS,%,HIGHER_BETTER,MONTHLY,AVG,50,95,99.9,80,120\n"
        next
      end

      if path == '/api/kpi/template-actuals.csv' && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = 'attachment; filename="template_kpi_actuals_neworg.csv"'
        res.body = "kpi_code,period_key,actual_value,target_value,notes,evidence_url\n" \
                   "KPI-BMH-01,M03,95.5,95,Closing Maret selesai tepat waktu,\n"
        next
      end

      if path == '/api/kpi/export.csv' && method == 'GET'
        fy = (q['fiscal_year'] || 2026).to_i
        pf = q['period_filter'] || 'YTD'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = "attachment; filename=\"kpi_scorecard_#{fy}_#{pf}.csv\""
        res.body = Kpi.export_csv(
          db, user: user, fiscal_year: fy, period_filter: pf,
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district']
        )
        next
      end

      if path == '/api/kpi/cascade' && method == 'GET'
        fy = (q['fiscal_year'] || 2026).to_i
        pf = q['period_filter'] || 'YTD'
        next json_res(res, 200, Kpi.cascading_tree(db, user: user, root_position_id: q['root_position_id'], fiscal_year: fy, period_filter: pf))
      end

      if path == '/api/kpi/scorecard' && method == 'GET'
        fy = (q['fiscal_year'] || 2026).to_i
        pf = q['period_filter'] || 'YTD'
        next json_res(res, 200, Kpi.scorecard(
          db, user: user, fiscal_year: fy, period_filter: pf,
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district']
        ))
      end

      if path == '/api/kpi/targets' && method == 'GET'
        items = Kpi.list_targets(
          db, user: user,
          fiscal_year: (q['fiscal_year'] || 2026).to_i,
          position_id: q['position_id'], dept_id: q['dept_id'],
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'],
          period_filter: (q['period_filter'] || 'YTD'), q: q['q']
        )
        next json_res(res, 200, { 'items' => items })
      end

      if path == '/api/kpi/targets' && method == 'POST'
        next unless require_perm(user, :manage_kpi, res)
        next json_res(res, 201, { 'item' => Kpi.create_target(db, read_json(req), actor: user) })
      end

      if path == '/api/kpi/import/targets/preview' && method == 'POST'
        next unless require_perm(user, :manage_kpi, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, Kpi.preview_target_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i))
      end

      if path == '/api/kpi/import/targets/commit' && method == 'POST'
        next unless require_perm(user, :manage_kpi, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, Kpi.commit_target_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i, actor: user))
      end

      if path == '/api/kpi/import/actuals/preview' && method == 'POST'
        next unless require_perm(user, :input_kpi_actual, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, Kpi.preview_actual_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i))
      end

      if path == '/api/kpi/import/actuals/commit' && method == 'POST'
        next unless require_perm(user, :input_kpi_actual, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, Kpi.commit_actual_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i, actor: user))
      end

      if (m = path.match(%r{\A/api/kpi/targets/(\d+)/submit\z})) && method == 'POST'
        next unless require_perm(user, :manage_kpi, res)
        d = read_json(req)
        next json_res(res, 200, Kpi.submit_target_approval(db, m[1].to_i, actor: user, comment: d['comment']))
      end

      if (m = path.match(%r{\A/api/kpi/targets/(\d+)\z}))
        kid = m[1].to_i
        if method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_kpi, res)
          next json_res(res, 200, { 'item' => Kpi.update_target(db, kid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_kpi, res)
          next json_res(res, 200, Kpi.delete_target(db, kid, actor: user))
        end
      end

      if path == '/api/kpi/actuals' && method == 'POST'
        next unless require_perm(user, :input_kpi_actual, res)
        next json_res(res, 200, { 'item' => Kpi.upsert_actual(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/kpi/actuals/(\d+)/submit\z})) && method == 'POST'
        next unless require_perm(user, :input_kpi_actual, res)
        d = read_json(req)
        next json_res(res, 200, Kpi.submit_actual_approval(db, m[1].to_i, actor: user, comment: d['comment']))
      end

      # --- M6: Budget Capex / Opex ---
      if path == '/api/budget/template.csv' && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = 'attachment; filename="template_budget_neworg.csv"'
        res.body = "code,budget_type,org_unit_code,location_code,coa_code,category,title,annual_budget,m01,m02,m03,m04,m05,m06,m07,m08,m09,m10,m11,m12,description\n" \
                   "BDG-2026-OP-010,OPEX,DEPT-OP,PLG-SIMPANG_TIGA,5101-SURV,Survei & Pemetaan,Contoh Biaya Survei Lapangan,120000000,10000000,10000000,10000000,10000000,10000000,10000000,10000000,10000000,10000000,10000000,10000000,10000000,Rencana bulanan rata\n" \
                   "BDG-2026-FMIS-010,CAPEX,DEPT-FMIS,HQ-JKT,1503-SRV,Hardware GIS/GPS/Drone,Contoh Pengadaan Laptop GIS,200000000,,,,,,,,,,,,,Isi annual_budget saja bila ingin dibagi rata 12 bulan\n"
        next
      end

      if path == '/api/budget/export.csv' && method == 'GET'
        fy = (q['fiscal_year'] || 2026).to_i
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = "attachment; filename=\"budget_neworg_#{fy}.csv\""
        res.body = Budget.export_csv(
          db, user: user, fiscal_year: fy,
          budget_type: q['budget_type'], org_unit_id: q['org_unit_id'],
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'],
          status: q['status'], q: q['q']
        )
        next
      end

      if path == '/api/budget/lines' && method == 'GET'
        next json_res(res, 200, Budget.list_lines(
          db, user: user, fiscal_year: (q['fiscal_year'] || 2026).to_i,
          budget_type: q['budget_type'], org_unit_id: q['org_unit_id'],
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'],
          status: q['status'], q: q['q']
        ))
      end

      if path == '/api/budget/lines' && method == 'POST'
        next unless require_perm(user, :manage_budget, res)
        next json_res(res, 201, { 'item' => Budget.create_line(db, read_json(req), actor: user) })
      end

      if path == '/api/budget/import/preview' && method == 'POST'
        next unless require_perm(user, :manage_budget, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, Budget.preview_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i))
      end

      if path == '/api/budget/import/commit' && method == 'POST'
        next unless require_perm(user, :manage_budget, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, Budget.commit_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i, actor: user))
      end

      if (m = path.match(%r{\A/api/budget/lines/(\d+)/monthly\z})) && method == 'POST'
        next unless require_perm(user, :manage_budget, res)
        d = read_json(req)
        next json_res(res, 200, Budget.save_monthly(db, m[1].to_i, d['months'], actor: user))
      end

      if (m = path.match(%r{\A/api/budget/lines/(\d+)/submit\z})) && method == 'POST'
        next unless require_perm(user, :manage_budget, res)
        d = read_json(req)
        next json_res(res, 200, Budget.submit_for_approval(db, m[1].to_i, actor: user, comment: d['comment']))
      end

      if (m = path.match(%r{\A/api/budget/lines/(\d+)\z}))
        bid = m[1].to_i
        if method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_budget, res)
          next json_res(res, 200, { 'item' => Budget.update_line(db, bid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_budget, res)
          next json_res(res, 200, Budget.delete_line(db, bid, actor: user))
        end
      end

      # --- M7: Purchase Requests, Pengajuan Khusus & Purchase Orders ---
      if path == '/api/procurement/prs' && method == 'GET'
        items = Procurement.list_prs(
          db, user: user, fiscal_year: (q['fiscal_year'] || 2026).to_i,
          pr_type: q['pr_type'], status: q['status'],
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'], q: q['q']
        )
        next json_res(res, 200, { 'items' => items })
      end

      if path == '/api/procurement/prs' && method == 'POST'
        next unless require_perm(user, :create_pr, res)
        next json_res(res, 201, Procurement.create_pr(db, read_json(req), user: user))
      end

      if (m = path.match(%r{\A/api/procurement/prs/(\d+)/submit\z})) && method == 'POST'
        next unless require_perm(user, :create_pr, res)
        d = read_json(req)
        next json_res(res, 200, Procurement.submit_pr(db, m[1].to_i, actor: user, comment: d['comment'], special_justification: d['special_justification']))
      end

      if (m = path.match(%r{\A/api/procurement/prs/(\d+)/create-po\z})) && method == 'POST'
        next unless require_perm(user, :manage_po, res)
        next json_res(res, 201, { 'item' => Procurement.create_po_from_pr(db, m[1].to_i, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/procurement/prs/(\d+)\z}))
        prid = m[1].to_i
        if method == 'GET'
          next json_res(res, 200, { 'item' => Procurement.get_pr(db, prid) })
        elsif method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :create_pr, res)
          next json_res(res, 200, Procurement.update_pr(db, prid, read_json(req), user: user))
        end
      end

      if path == '/api/procurement/pos' && method == 'GET'
        next json_res(res, 200, { 'items' => Procurement.list_pos(db, user: user, status: q['status'], q: q['q']) })
      end

      if (m = path.match(%r{\A/api/procurement/pos/(\d+)/status\z})) && method == 'POST'
        next unless require_perm(user, :manage_po, res)
        next json_res(res, 200, { 'item' => Procurement.update_po_status(db, m[1].to_i, read_json(req), actor: user) })
      end

      # --- Master Data: Asset Categories (Dynamic, zero hardcode) ---
      if path == '/api/asset-categories' && method == 'GET'
        next json_res(res, 200, { 'items' => Asset.list_categories(db, include_inactive: q['include_inactive'] == '1') })
      end

      if path == '/api/asset-categories' && method == 'POST'
        next unless require_perm(user, :manage_master, res)
        next json_res(res, 201, { 'item' => Asset.create_category(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/asset-categories/(\d+)\z}))
        cid = m[1].to_i
        if method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_master, res)
          next json_res(res, 200, { 'item' => Asset.update_category(db, cid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_master, res)
          next json_res(res, 200, Asset.delete_category(db, cid, actor: user))
        end
      end

      # --- M8: Monitoring Aset Planning ---
      if path == '/api/assets/template.csv' && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = 'attachment; filename="template_aset_neworg.csv"'
        res.body = "asset_code,name,category_code,brand_model,serial_no,acquisition_date,acquisition_cost,useful_life_yr,org_unit_code,location_code,pic_emp_no,condition,status,last_calibration_date,next_calibration_date,notes\n" \
                   ",GPS Handheld Garmin 67i,GPS_RTK,Garmin GPSMAP 67i,SN-GM-001,2026-01-15,9500000,5,DEPT-OP,PLG-SIMPANG_TIGA,PLN-0009,GOOD,ACTIVE,2026-01-15,2027-01-15,Kosongkan asset_code untuk auto-generate\n"
        next
      end

      if path == '/api/assets/export.csv' && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = 'attachment; filename="aset_planning_neworg.csv"'
        res.body = Asset.export_csv(
          db, user: user,
          category_id: q['category_id'], condition: q['condition'], status: q['status'], calib_alert: q['calib_alert'],
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'], q: q['q']
        )
        next
      end

      if path == '/api/assets/pending-pos' && method == 'GET'
        next json_res(res, 200, { 'items' => Asset.pending_capex_pos(db) })
      end

      if path == '/api/assets/import/preview' && method == 'POST'
        next unless require_perm(user, :manage_asset, res)
        parsed = parse_uploaded_table(read_json(req))
        next json_res(res, 200, Asset.preview_import(db, parsed))
      end

      if path == '/api/assets/import/commit' && method == 'POST'
        next unless require_perm(user, :manage_asset, res)
        parsed = parse_uploaded_table(read_json(req))
        next json_res(res, 200, Asset.commit_import(db, parsed, actor: user))
      end

      if path == '/api/assets/transfers' && method == 'GET'
        next json_res(res, 200, { 'items' => Asset.list_transfers(db, status: q['status']) })
      end

      if path == '/api/assets/transfers' && method == 'POST'
        next unless require_perm(user, :manage_asset, res)
        next json_res(res, 201, { 'item' => Asset.create_transfer(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/assets/transfers/(\d+)/submit\z})) && method == 'POST'
        next unless require_perm(user, :manage_asset, res)
        d = read_json(req)
        next json_res(res, 200, Asset.submit_transfer(db, m[1].to_i, actor: user, comment: d['comment']))
      end

      if path == '/api/assets' && method == 'GET'
        next json_res(res, 200, Asset.list_assets(
          db, user: user,
          category_id: q['category_id'], condition: q['condition'], status: q['status'], calib_alert: q['calib_alert'],
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'], q: q['q']
        ))
      end

      if path == '/api/assets' && method == 'POST'
        next unless require_perm(user, :manage_asset, res)
        next json_res(res, 201, { 'item' => Asset.create_asset(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/assets/(\d+)/logs\z})) && method == 'POST'
        next unless require_perm(user, :manage_asset, res)
        next json_res(res, 201, { 'item' => Asset.add_log(db, m[1].to_i, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/assets/(\d+)\z}))
        aid = m[1].to_i
        if method == 'GET'
          next json_res(res, 200, { 'item' => Asset.get_asset(db, aid) })
        elsif method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_asset, res)
          next json_res(res, 200, { 'item' => Asset.update_asset(db, aid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_asset, res)
          next json_res(res, 200, Asset.delete_asset(db, aid, actor: user))
        end
      end

      # --- M10: People Development & Succession ---
      if path == '/api/development/competencies' && method == 'GET'
        next json_res(res, 200, { 'items' => Development.list_competencies(db, include_inactive: q['include_inactive'] == '1') })
      end

      if path == '/api/development/competencies' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 201, { 'item' => Development.save_competency(db, nil, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/development/competencies/(\d+)\z}))
        cid = m[1].to_i
        if method == 'PUT' || method == 'PATCH'
          next unless require_perm(user, :manage_development, res)
          next json_res(res, 200, { 'item' => Development.save_competency(db, cid, read_json(req), actor: user) })
        elsif method == 'DELETE'
          next unless require_perm(user, :manage_development, res)
          next json_res(res, 200, Development.delete_competency(db, cid, actor: user))
        end
      end

      if path == '/api/development/standards/template.csv' && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = 'attachment; filename="template_standar_kompetensi.csv"'
        res.body = "position_code,competency_code,target_level,is_mandatory,notes\n" \
                   "POS-DP-PLG-SIMPANG_TIGA-H,COMP-MKP,4,1,Wajib level 4 untuk Planning Distrik Head\n"
        next
      end

      if path == '/api/development/standards/import/preview' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        parsed = parse_uploaded_table(read_json(req))
        next json_res(res, 200, Development.preview_standards_import(db, parsed))
      end

      if path == '/api/development/standards/import/commit' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        parsed = parse_uploaded_table(read_json(req))
        next json_res(res, 200, Development.commit_standards_import(db, parsed, actor: user))
      end

      if path == '/api/development/standards/bulk' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 200, Development.apply_standard_bulk(db, read_json(req), actor: user))
      end

      if path == '/api/development/standards' && method == 'GET'
        next json_res(res, 200, { 'items' => Development.list_position_standards(db, position_id: q['position_id'], q: q['q']) })
      end

      if path == '/api/development/standards' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 200, { 'item' => Development.upsert_position_standard(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/development/standards/(\d+)\z})) && method == 'DELETE'
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 200, Development.delete_position_standard(db, m[1].to_i, actor: user))
      end

      if path == '/api/development/assessments/template.csv' && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = 'attachment; filename="template_assessment_kompetensi.csv"'
        res.body = "emp_no,competency_code,actual_level,target_level,period_key,assessor_name\n" \
                   "PLN-0009,COMP-MKP,3,3,FY,Budi Santoso\n" \
                   "PLN-0009,COMP-DATA,2,3,FY,Budi Santoso\n"
        next
      end

      if path == '/api/development/assessments/export.csv' && method == 'GET'
        fy = (q['fiscal_year'] || 2026).to_i
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = "attachment; filename=\"gap_kompetensi_#{fy}.csv\""
        res.body = Development.export_gap_csv(db, user: user, fiscal_year: fy)
        next
      end

      if path == '/api/development/assessments/import/preview' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, Development.preview_assessment_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i))
      end

      if path == '/api/development/assessments/import/commit' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, Development.commit_assessment_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i, actor: user))
      end

      if path == '/api/development/assessments' && method == 'GET'
        next json_res(res, 200, Development.list_assessments(
          db, user: user, fiscal_year: (q['fiscal_year'] || 2026).to_i,
          region: q['region'], mitra: q['mitra'], company: q['company'], district: q['district'], q: q['q']
        ))
      end

      if path == '/api/development/assessments' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 200, { 'item' => Development.upsert_assessment(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/development/assessments/(\d+)\z})) && method == 'GET'
        next json_res(res, 200, { 'item' => Development.get_assessment(db, m[1].to_i) })
      end

      if path == '/api/development/programs' && method == 'GET'
        next json_res(res, 200, { 'items' => Development.list_programs(db, include_inactive: q['include_inactive'] == '1') })
      end

      if path == '/api/development/programs' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 201, { 'item' => Development.save_program(db, nil, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/development/programs/(\d+)\z})) && (method == 'PUT' || method == 'PATCH')
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 200, { 'item' => Development.save_program(db, m[1].to_i, read_json(req), actor: user) })
      end

      if path == '/api/development/trainings/template.csv' && method == 'GET'
        res.status = 200
        res['Content-Type'] = 'text/csv; charset=utf-8'
        res['Content-Disposition'] = 'attachment; filename="template_training_neworg.csv"'
        res.body = "emp_no,program_code,competency_code,title,delivery_method,completed_date,actual_cost,post_test_score,certificate_no,valid_until,status\n" \
                   "PLN-0010,TRN-GIS-01,COMP-GIS,ArcGIS Pro & WebGIS Enterprise,IN_CLASS,2026-04-20,12000000,90,CERT-GIS-2026-01,2029-04-20,COMPLETED\n"
        next
      end

      if path == '/api/development/trainings/import/preview' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, Development.preview_training_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i))
      end

      if path == '/api/development/trainings/import/commit' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        d = read_json(req)
        parsed = parse_uploaded_table(d)
        next json_res(res, 200, Development.commit_training_import(db, parsed, fiscal_year: (d['fiscal_year'] || 2026).to_i, actor: user))
      end

      if path == '/api/development/trainings' && method == 'GET'
        next json_res(res, 200, { 'items' => Development.list_trainings(
          db, user: user, fiscal_year: (q['fiscal_year'] || 2026).to_i,
          status: q['status'], employee_id: q['employee_id'], q: q['q']
        ) })
      end

      if path == '/api/development/trainings' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 201, { 'item' => Development.create_training(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/development/trainings/(\d+)/submit\z})) && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        d = read_json(req)
        next json_res(res, 200, Development.submit_training_approval(db, m[1].to_i, actor: user, comment: d['comment']))
      end

      if (m = path.match(%r{\A/api/development/trainings/(\d+)\z})) && (method == 'PUT' || method == 'PATCH')
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 200, { 'item' => Development.update_training(db, m[1].to_i, read_json(req), actor: user) })
      end

      if path == '/api/development/succession' && method == 'GET'
        next json_res(res, 200, Development.list_succession(db, fiscal_year: (q['fiscal_year'] || 2026).to_i))
      end

      if path == '/api/development/succession' && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 201, { 'item' => Development.create_succession(db, read_json(req), actor: user) })
      end

      if (m = path.match(%r{\A/api/development/succession/(\d+)/submit\z})) && method == 'POST'
        next unless require_perm(user, :manage_development, res)
        d = read_json(req)
        next json_res(res, 200, Development.submit_succession_approval(db, m[1].to_i, actor: user, comment: d['comment']))
      end

      if (m = path.match(%r{\A/api/development/succession/(\d+)\z})) && method == 'DELETE'
        next unless require_perm(user, :manage_development, res)
        next json_res(res, 200, Development.delete_succession(db, m[1].to_i, actor: user))
      end

      # --- Fase 7: AI Assistant (Function Calling) ---
      if path == '/api/ai/status' && method == 'GET'
        next json_res(res, 200, AiAgent.status_info.merge('tools' => AiAgent::TOOL_DECLARATIONS.map { |t| { 'name' => t[:name], 'description' => t[:description] } }))
      end

      if path == '/api/ai/chat' && method == 'POST'
        d = read_json(req)
        next json_res(res, 200, AiAgent.chat(db, message: d['message'], history: d['history'], user: user))
      end

      next json_res(res, 404, { 'error' => "Endpoint tidak ditemukan: #{method} #{path}" })
    end

    # --- Static Files ---
    rel = path == '/' ? 'index.html' : path.sub(%r{\A/+}, '')
    file_path = File.expand_path(File.join(PUBLIC_DIR, rel))
    if !file_path.start_with?(PUBLIC_DIR) || !File.file?(file_path)
      file_path = File.join(PUBLIC_DIR, 'index.html')
    end
    ext = File.extname(file_path).downcase
    res.status = 200
    res['Content-Type'] = MIME_TYPES[ext] || 'application/octet-stream'
    res.body = File.binread(file_path)
  rescue ArgumentError => e
    json_res(res, 400, { 'error' => e.message })
  rescue => e
    warn "[Error] #{method} #{path}: #{e.class}: #{e.message}\n#{e.backtrace&.first(6)&.join("\n")}"
    if e.message.include?('UNIQUE constraint')
      json_res(res, 409, { 'error' => 'Data duplikat (kode/NIP/username sudah ada).' })
    else
      json_res(res, 500, { 'error' => "Terjadi kesalahan server: #{e.message}" })
    end
  end
end

server.mount('/', RouterServlet, handler)

trap('INT') { server.shutdown }
trap('TERM') { server.shutdown }

puts "[NewOrg-Planning] Ready on http://127.0.0.1:#{PORT} (DB: #{DB_PATH})"
server.start
