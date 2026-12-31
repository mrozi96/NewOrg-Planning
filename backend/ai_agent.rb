# frozen_string_literal: true
require 'json'
require 'net/http'
require 'uri'
require_relative 'audit'
require_relative 'auth'
require_relative 'manpower'
require_relative 'manning_calc'
require_relative 'kpi'
require_relative 'budget'
require_relative 'procurement'
require_relative 'asset'
require_relative 'development'
require_relative 'workflow'

module AiAgent
  DEFAULT_MODEL = 'gemini-3.5-flash-lite'

  def self.status_info
    key = ENV['GEMINI_API_KEY'].to_s.strip
    {
      'llm_configured' => !key.empty?,
      'provider' => key.empty? ? 'local_fallback' : 'gemini',
      'model' => (ENV['GEMINI_MODEL'].to_s.strip.empty? ? DEFAULT_MODEL : ENV['GEMINI_MODEL'].to_s.strip),
      'tool_count' => TOOL_DECLARATIONS.size
    }
  end

  TOOL_DECLARATIONS = [
    {
      name: 'get_manning_summary',
      description: 'Ambil ringkasan Standard Manning vs Aktual Manpower, fill rate, vacant, dan posisi kritikal kosong. Mendukung filter region atau district.',
      parameters: {
        type: 'OBJECT',
        properties: {
          region: { type: 'STRING', description: 'Nama region, mis. Palembang, Riau, Jambi' },
          district: { type: 'STRING', description: 'Nama distrik, mis. D.SIMPANG_TIGA' },
          fiscal_year: { type: 'INTEGER', description: 'Tahun anggaran, default 2026' }
        }
      }
    },
    {
      name: 'preview_manning_calc',
      description: 'Jalankan kalkulasi simulasi Standard Manning berdasarkan driver lokasi (Ha, petak, roster 22-8/11-4/5-2, mandah, mikroplanning FULL/GUIDE_PANCANG).',
      parameters: {
        type: 'OBJECT',
        properties: {
          region: { type: 'STRING', description: 'Filter region' },
          district: { type: 'STRING', description: 'Filter distrik' },
          fiscal_year: { type: 'INTEGER' }
        }
      }
    },
    {
      name: 'get_kpi_scorecard',
      description: 'Ambil scorecard KPI divisi/region/distrik, skor rata-rata YTD, dan jumlah KPI Hijau (>=99.9), Kuning (80-99.8), Merah (<80).',
      parameters: {
        type: 'OBJECT',
        properties: {
          region: { type: 'STRING' },
          district: { type: 'STRING' },
          period_filter: { type: 'STRING', description: 'YTD, Q1, M01..M12, atau FY' },
          fiscal_year: { type: 'INTEGER' }
        }
      }
    },
    {
      name: 'get_budget_summary',
      description: 'Cek pagu Budget Capex/Opex, Committed (PR/PO), Actual realisasi, dan sisa budget (Available).',
      parameters: {
        type: 'OBJECT',
        properties: {
          budget_type: { type: 'STRING', description: 'OPEX atau CAPEX' },
          region: { type: 'STRING' },
          district: { type: 'STRING' },
          q: { type: 'STRING', description: 'Kata kunci kode atau uraian budget' },
          fiscal_year: { type: 'INTEGER' }
        }
      }
    },
    {
      name: 'get_procurement_status',
      description: 'Lihat daftar Purchase Request (PR Budgeted & Pengajuan Khusus PR_SPECIAL) beserta status approval dan PO.',
      parameters: {
        type: 'OBJECT',
        properties: {
          pr_type: { type: 'STRING', description: 'PR_BUDGETED atau PR_SPECIAL' },
          status: { type: 'STRING', description: 'DRAFT, IN_REVIEW, APPROVED, PO_CREATED, CLOSED, REJECTED' },
          region: { type: 'STRING' },
          q: { type: 'STRING' }
        }
      }
    },
    {
      name: 'get_asset_monitoring',
      description: 'Cek daftar aset Planning, nilai perolehan/buku, kondisi, dan alert kalibrasi (OVERDUE atau DUE_SOON).',
      parameters: {
        type: 'OBJECT',
        properties: {
          calib_alert: { type: 'STRING', description: 'OVERDUE, DUE_SOON, atau OK' },
          condition: { type: 'STRING', description: 'GOOD, MINOR_DAMAGE, MAJOR_DAMAGE' },
          region: { type: 'STRING' },
          q: { type: 'STRING' }
        }
      }
    },
    {
      name: 'get_succession_plan',
      description: 'Lihat matriks Plan Suksesor posisi kritikal, Bench Strength (Hijau/Kuning/Merah), dan kesiapan kandidat.',
      parameters: {
        type: 'OBJECT',
        properties: {
          fiscal_year: { type: 'INTEGER' }
        }
      }
    },
    {
      name: 'get_pending_approvals',
      description: 'Lihat daftar pengajuan yang sedang menunggu persetujuan (Approval Inbox) milik pengguna saat ini.',
      parameters: {
        type: 'OBJECT',
        properties: {}
      }
    },
    {
      name: 'create_pr_draft',
      description: 'Buat DRAFT Purchase Request (PR) baru. Otomatis mendeteksi apakah sesuai budget atau masuk jalur Pengajuan Khusus (PR_SPECIAL). Hanya membuat DRAFT (tidak langsung submit).',
      parameters: {
        type: 'OBJECT',
        properties: {
          title: { type: 'STRING', description: 'Judul pengadaan' },
          budget_code: { type: 'STRING', description: 'Kode Budget Line (opsional, kosongkan bila Non-Budget)' },
          item_name: { type: 'STRING', description: 'Nama barang/jasa utama' },
          qty: { type: 'NUMBER', description: 'Jumlah' },
          unit: { type: 'STRING', description: 'Satuan, mis. Unit, Paket, Bulan' },
          unit_price: { type: 'NUMBER', description: 'Estimasi harga satuan (Rp)' },
          special_justification: { type: 'STRING', description: 'Justifikasi khusus jika non-budget/over-budget' }
        },
        required: %w[title item_name qty unit_price]
      }
    }
  ].freeze

  def self.execute_tool(db, name, args, user:)
    a = args.is_a?(Hash) ? args : {}
    fy = (a['fiscal_year'] || 2026).to_i

    case name
    when 'get_manning_summary'
      res = Manpower.manning_summary(db, user: user, fiscal_year: fy, region: a['region'], district: a['district'])
      {
        'fiscal_year' => res['fiscal_year'],
        'totals' => res['totals'],
        'by_department' => res['by_department'],
        'vacant_samples' => (res['rows'] || []).select { |r| r['status'] == 'VACANT' }.first(8).map { |r|
          { 'code' => r['position_code'], 'title' => r['position_title'], 'dept' => r['dept_name'], 'std' => r['standard_hc'], 'act' => r['actual_hc'], 'critical' => r['is_critical'] }
        }
      }
    when 'preview_manning_calc'
      res = ManningCalc.compute_preview(db, user: user, fiscal_year: fy, region: a['region'], district: a['district'])
      {
        'fiscal_year' => res['fiscal_year'],
        'totals' => res['totals'],
        'by_region' => res['by_region'],
        'sample_lines' => (res['lines'] || []).first(8).map { |l|
          { 'code' => l['position_code'], 'title' => l['position_title'], 'fte' => l['fte_final'], 'rec_hc' => l['recommended_hc'], 'std_kini' => l['current_std_hc'], 'roster' => l['roster_system'], 'mikro' => l['microplanning_mode'], 'mandah' => l['mandah_add'] }
        }
      }
    when 'get_kpi_scorecard'
      res = Kpi.scorecard(db, user: user, fiscal_year: fy, period_filter: a['period_filter'] || 'YTD', region: a['region'], district: a['district'])
      {
        'overall' => res['overall'],
        'by_department' => res['by_department'],
        'red_kpis' => (res['items'] || []).select { |k| k['rag_status'] == 'RED' }.first(8).map { |k|
          { 'code' => k['code'], 'name' => k['name'], 'position' => k['position_title'], 'score' => k['score_pct'] }
        }
      }
    when 'get_budget_summary'
      res = Budget.list_lines(db, user: user, fiscal_year: fy, budget_type: a['budget_type'], region: a['region'], district: a['district'], q: a['q'])
      {
        'totals' => res['totals'],
        'by_department' => res['by_department'],
        'lines' => (res['items'] || []).first(10).map { |b|
          { 'code' => b['code'], 'type' => b['budget_type'], 'title' => b['title'], 'annual' => b['annual_budget'], 'committed' => b['committed_amount'], 'actual' => b['actual_amount'], 'available' => b['available_amount'], 'status' => b['status'] }
        }
      }
    when 'get_procurement_status'
      items = Procurement.list_prs(db, user: user, fiscal_year: fy, pr_type: a['pr_type'], status: a['status'], region: a['region'], q: a['q'])
      {
        'count' => items.size,
        'items' => items.first(10).map { |p|
          { 'pr_no' => p['pr_no'], 'type' => p['pr_type'], 'title' => p['title'], 'total' => p['total_amount'], 'status' => p['status'], 'po_no' => p['po_no'] }
        }
      }
    when 'get_asset_monitoring'
      res = Asset.list_assets(db, user: user, calib_alert: a['calib_alert'], condition: a['condition'], region: a['region'], q: a['q'])
      {
        'totals' => res['totals'],
        'by_category' => res['by_category'],
        'items' => (res['items'] || []).first(10).map { |x|
          { 'code' => x['asset_code'], 'name' => x['name'], 'category' => x['category_name'], 'district' => x['district'] || x['region'], 'condition' => x['condition'], 'calib_alert' => x['calibration_alert'], 'next_cal' => x['next_calibration_date'] }
        }
      }
    when 'get_succession_plan'
      res = Development.list_succession(db, fiscal_year: fy)
      {
        'totals' => res['totals'],
        'positions' => (res['items'] || []).first(10).map { |p|
          { 'code' => p['code'], 'title' => p['title'], 'bench' => p['bench_strength'], 'candidates' => (p['candidates'] || []).map { |c| { 'name' => c['candidate_name'], 'readiness' => c['readiness'], 'fit' => c['cur_fit_pct'] } } }
        }
      }
    when 'get_pending_approvals'
      items = Workflow.list_requests(db, user: user, scope: 'inbox')
      {
        'pending_count' => items.size,
        'items' => items.first(10).map { |r|
          { 'request_no' => r['request_no'], 'doc_type' => r['doc_type'], 'title' => r['title'], 'requester' => r['requester_name'], 'amount' => r['amount'] }
        }
      }
    when 'create_pr_draft'
      raise ArgumentError, 'Anda tidak memiliki hak akses create_pr.' unless Auth.can?(user, :create_pr)
      bl = a['budget_code'] && !a['budget_code'].to_s.strip.empty? ? db.query_one('SELECT id, org_unit_id, location_id FROM budget_lines WHERE upper(code) = ?', [a['budget_code'].to_s.strip.upcase]) : nil
      ou_id = bl&.dig('org_unit_id') || user['org_unit_id'] || db.query_one("SELECT id FROM org_units WHERE code = 'DIV-PLN'")&.dig('id')
      res = Procurement.create_pr(db, {
        'fiscal_year' => fy,
        'title' => a['title'].to_s,
        'org_unit_id' => ou_id,
        'location_id' => bl&.dig('location_id'),
        'budget_line_id' => bl&.dig('id'),
        'special_justification' => a['special_justification'],
        'items' => [{
          'item_name' => a['item_name'].to_s,
          'qty' => (a['qty'] || 1).to_f,
          'unit' => a['unit'] || 'Unit',
          'unit_price' => (a['unit_price'] || 0).to_f
        }]
      }, user: user)
      {
        'pr_no' => res['item']['pr_no'],
        'pr_type' => res['item']['pr_type'],
        'total_amount' => res['item']['total_amount'],
        'status' => res['item']['status'],
        'auto_escalated' => res['auto_escalated'],
        'escalation_reason' => res['escalation_reason']
      }
    else
      { 'error' => "Tool '#{name}' tidak dikenal." }
    end
  rescue => e
    { 'error' => e.message }
  end

  # --- Main Chat Entrypoint ---

  def self.chat(db, message:, history: [], user:)
    msg = message.to_s.strip
    raise ArgumentError, 'Pesan tidak boleh kosong.' if msg.empty?

    api_key = ENV['GEMINI_API_KEY'].to_s.strip
    result = if api_key.empty?
               local_fallback_chat(db, msg, user: user)
             else
               gemini_function_calling_chat(db, msg, history, user: user, api_key: api_key)
             end

    Audit.log(db, actor: user, action: 'AI_QUERY', entity_type: 'ai_agent',
              summary: "AI (#{result['mode']}): #{msg[0, 80]} [tools: #{result['tools_used'].join(',')}]")
    result
  end

  def self.gemini_function_calling_chat(db, message, history, user:, api_key:)
    model = ENV['GEMINI_MODEL'].to_s.strip
    model = DEFAULT_MODEL if model.empty?
    uri = URI("https://generativelanguage.googleapis.com/v1beta/models/#{model}:generateContent?key=#{api_key}")

    sys_prompt = <<~TXT
      Anda adalah Asisten AI resmi untuk aplikasi enterprise NewOrg-Planning (Divisi Planning HTI).
      Jawab selalu dalam Bahasa Indonesia yang ringkas, akurat, dan berbasis data dari tool (jangan mengarang angka).
      Pengguna saat ini: #{user['full_name']} (role: #{user['role']}).
      Jika user meminta membuat PR, gunakan create_pr_draft (hanya membuat DRAFT, tidak langsung submit) lalu beri tahu nomor PR-nya.
    TXT

    contents = []
    (history || []).last(8).each do |h|
      role = h['role'] == 'model' ? 'model' : 'user'
      txt = h['text'].to_s.strip
      next if txt.empty?
      contents << { role: role, parts: [{ text: txt }] }
    end
    contents << { role: 'user', parts: [{ text: message }] }

    tools_used = []
    5.times do
      payload = {
        systemInstruction: { parts: [{ text: sys_prompt }] },
        contents: contents,
        tools: [{ functionDeclarations: TOOL_DECLARATIONS }]
      }
      res_json = post_json(uri, payload)
      cand = (res_json['candidates'] || []).first
      raise "Gemini API tidak mengembalikan respons: #{res_json.dig('error', 'message') || res_json}" unless cand

      content = cand['content'] || {}
      parts = content['parts'] || []
      contents << content

      fn_calls = parts.select { |p| p.key?('functionCall') }
      if fn_calls.empty?
        reply = parts.map { |p| p['text'] }.compact.join("\n").strip
        return { 'reply' => reply, 'tools_used' => tools_used.uniq, 'mode' => 'gemini' }
      end

      fn_responses = fn_calls.map do |p|
        fc = p['functionCall']
        tname = fc['name']
        tools_used << tname
        t_out = execute_tool(db, tname, fc['args'] || {}, user: user)
        {
          functionResponse: {
            name: tname,
            response: { result: t_out }
          }
        }
      end
      contents << { role: 'user', parts: fn_responses }
    end

    { 'reply' => 'Maaf, batas pemanggilan fungsi tercapai. Silakan persempit pertanyaan Anda.', 'tools_used' => tools_used.uniq, 'mode' => 'gemini' }
  end

  def self.post_json(uri, payload)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == 'https'
    http.read_timeout = 30
    req = Net::HTTP::Post.new(uri.request_uri, { 'Content-Type' => 'application/json' })
    req.body = JSON.generate(payload)
    res = http.request(req)
    JSON.parse(res.body)
  end

  # Local rule-based function calling fallback when GEMINI_API_KEY is not set
  def self.local_fallback_chat(db, message, user:)
    low = message.downcase
    tools = []
    sections = []

    if low.include?('approval') || low.include?('inbox') || low.include?('persetujuan')
      tools << 'get_pending_approvals'
      d = execute_tool(db, 'get_pending_approvals', {}, user: user)
      list = d['items'].first(5).map { |r| "• `#{r['request_no']}` (#{r['doc_type']}) — #{r['title']}" }.join("\n")
      sections << "**Approval Inbox Anda**: #{d['pending_count']} menunggu.\n#{list.empty? ? 'Tidak ada antrian.' : list}"
    end

    if low.include?('aset') || low.include?('kalibrasi') || low.include?('overdue') || low.include?('drone') || low.include?('gps')
      tools << 'get_asset_monitoring'
      alert = low.include?('overdue') ? 'OVERDUE' : nil
      d = execute_tool(db, 'get_asset_monitoring', { 'calib_alert' => alert }, user: user)
      t = d['totals']
      list = d['items'].first(5).map { |a| "• `#{a['code']}` #{a['name']} — #{a['calib_alert']} (#{a['next_cal'] || '-'})" }.join("\n")
      sections << "**Monitoring Aset**: #{t['total_count']} unit (Overdue: #{t['calib_overdue']}, Due Soon: #{t['calib_due_soon']}).\n#{list}"
    end

    if low.include?('budget') || low.include?('anggaran') || low.include?('capex') || low.include?('opex') || low.include?('serapan')
      tools << 'get_budget_summary'
      btype = low.include?('capex') && !low.include?('opex') ? 'CAPEX' : (low.include?('opex') && !low.include?('capex') ? 'OPEX' : nil)
      d = execute_tool(db, 'get_budget_summary', { 'budget_type' => btype }, user: user)
      t = d['totals']
      sections << "**Budget FY 2026**: Pagu Rp #{fmt(t['annual_budget'])} | Committed Rp #{fmt(t['committed_amount'])} | Actual Rp #{fmt(t['actual_amount'])} | Available Rp #{fmt(t['available_amount'])} (#{t['utilization_pct']}%)."
    end

    if low.include?('pr') || low.include?('po') || low.include?('pengadaan') || low.include?('khusus')
      tools << 'get_procurement_status'
      d = execute_tool(db, 'get_procurement_status', {}, user: user)
      list = d['items'].first(5).map { |p| "• `#{p['pr_no']}` [#{p['type']}] #{p['title']} — #{p['status']} (Rp #{fmt(p['total'])})" }.join("\n")
      sections << "**Purchase Request**: #{d['count']} dokumen.\n#{list}"
    end

    if low.include?('suksesor') || low.include?('succession') || low.include?('kader') || low.include?('bench')
      tools << 'get_succession_plan'
      d = execute_tool(db, 'get_succession_plan', {}, user: user)
      t = d['totals']
      sections << "**Plan Suksesor**: #{t['critical_positions']} posisi kritikal — Bench Hijau: #{t['green_bench']}, Kuning: #{t['yellow_bench']}, Merah: #{t['red_bench']} (#{t['total_candidates']} kandidat)."
    end

    if low.include?('kpi') || low.include?('kinerja') || low.include?('skor')
      tools << 'get_kpi_scorecard'
      d = execute_tool(db, 'get_kpi_scorecard', {}, user: user)
      o = d['overall']
      sections << "**KPI Scorecard YTD**: Rata-rata #{o['avg_score']}% (Hijau: #{o['green_count']}, Kuning: #{o['yellow_count']}, Merah: #{o['red_count']})."
    end

    if low.include?('manning') || low.include?('vacant') || low.include?('kosong') || low.include?('hc') || low.include?('simulasi')
      tools << 'get_manning_summary'
      d = execute_tool(db, 'get_manning_summary', {}, user: user)
      t = d['totals']
      sections << "**Standard Manning vs Aktual**: Aktual #{t['actual_hc']} / Std #{t['standard_hc']} HC (Fill Rate #{t['fill_rate_pct']}%, Vacant #{t['vacant_hc']}, Kritikal kosong: #{t['critical_vacant']})."
    end

    if sections.empty?
      tools << 'get_manning_summary'
      d = execute_tool(db, 'get_manning_summary', {}, user: user)
      t = d['totals']
      sections << "Saya siap membantu cek **Manning** (#{t['fill_rate_pct']}% terisi), **KPI**, **Budget Capex/Opex**, **PR/PO**, **Aset & Kalibrasi**, **Plan Suksesor**, dan **Approval Inbox**. Coba tanyakan misalnya: *\"Cek aset kalibrasi overdue\"* atau *\"Bagaimana serapan budget dan plan suksesor?\"*"
    end

    sections << "_Mode Lokal (Function Calling aktif). Set `GEMINI_API_KEY` di environment server untuk penalaran bebas Gemini LLM._"
    { 'reply' => sections.join("\n\n"), 'tools_used' => tools.uniq, 'mode' => 'local_fallback' }
  end

  def self.fmt(n)
    n.to_i.to_s.reverse.gsub(/(\d{3})(?=\d)/, '\\1.').reverse
  end
end
