/* M10: People Development & Succession (Plan Suksesor, Standard Kompetensi, Assessment & 9-Box, Training & IDP) */
window.DevelopmentView = {
  fiscalYear: 2026,
  tab: 'succession',
  competencies: [],
  programs: [],
  employees: [],
  positions: [],

  async render(container) {
    const [compRes, progRes, empRes, posRes] = await Promise.all([
      API.get('/api/development/competencies'),
      API.get('/api/development/programs'),
      API.get('/api/employees'),
      API.get('/api/positions')
    ]);
    this.competencies = compRes.items || [];
    this.programs = progRes.items || [];
    this.employees = empRes.items || [];
    this.positions = posRes.items || [];

    container.innerHTML = `
      <div class="tabs">
        <button class="tab-btn ${this.tab === 'succession' ? 'active' : ''}" data-dtab="succession">Plan Suksesor</button>
        <button class="tab-btn ${this.tab === 'standards' ? 'active' : ''}" data-dtab="standards">Standard Kompetensi</button>
        <button class="tab-btn ${this.tab === 'assessment' ? 'active' : ''}" data-dtab="assessment">Assessment &amp; 9-Box</button>
        <button class="tab-btn ${this.tab === 'training' ? 'active' : ''}" data-dtab="training">Training &amp; IDP</button>
      </div>
      <div id="dev-content"></div>
    `;
    container.querySelectorAll('[data-dtab]').forEach((b) => {
      b.addEventListener('click', () => {
        this.tab = b.dataset.dtab;
        this.render(container);
      });
    });

    const content = document.getElementById('dev-content');
    if (this.tab === 'standards') return this.renderStandardsTab(content);
    if (this.tab === 'assessment') return this.renderAssessmentTab(content);
    if (this.tab === 'training') return this.renderTrainingTab(content);
    return this.renderSuccessionTab(content);
  },

  // --- TAB 1: PLAN SUKSESOR ---
  async renderSuccessionTab(container) {
    const canEdit = App.can('manage_development');
    const data = await API.get('/api/development/succession?fiscal_year=' + this.fiscalYear);
    const t = data.totals;
    const items = data.items || [];

    const benchBadge = (b) => ({
      GREEN: '<span class="badge badge-green">HIJAU (Ready Now)</span>',
      YELLOW: '<span class="badge badge-amber">KUNING (1-3 Thn)</span>',
      RED: '<span class="badge badge-red">MERAH (Kosong)</span>'
    }[b] || b);

    const readyBadge = (r) => ({
      READY_NOW: 'badge-green', READY_1_2Y: 'badge-blue',
      READY_2_3Y: 'badge-amber', EMERGENCY: 'badge-red'
    }[r] || 'badge-gray');

    container.innerHTML = `
      <div class="grid grid-4" style="margin-bottom:16px">
        <div class="kpi-card primary"><div class="kpi-label">Posisi Kritikal</div><div class="kpi-value">${t.critical_positions}</div><div class="kpi-sub">${t.total_candidates} kandidat suksesor</div></div>
        <div class="kpi-card"><div class="kpi-label">Bench Hijau (Ready Now)</div><div class="kpi-value" style="color:var(--primary)">${t.green_bench}</div><div class="kpi-sub">Ada kandidat siap sekarang</div></div>
        <div class="kpi-card warn"><div class="kpi-label">Bench Kuning (1–3 Thn)</div><div class="kpi-value">${t.yellow_bench}</div><div class="kpi-sub">Butuh akselerasi IDP</div></div>
        <div class="kpi-card"><div class="kpi-label">Bench Merah (Kosong)</div><div class="kpi-value" style="color:var(--red)">${t.red_bench}</div><div class="kpi-sub">Belum ada suksesor</div></div>
      </div>

      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Matriks Plan Suksesor Posisi Kritikal</h3>
            <div class="muted" style="font-size:12px">Menampilkan kesiapan kandidat, perbandingan Grade, Competency Fit %, Skor KPI, dan status approval (SUCCESSION_PLAN).</div>
          </div>
          ${canEdit ? '<button class="btn btn-primary btn-sm" id="btn-succ-add">+ Tambah Kandidat Suksesor</button>' : ''}
        </div>
        <div class="table-wrap"><table>
          <thead>
            <tr>
              <th>Posisi Target &amp; Pemegang</th><th>Bench</th><th>Kandidat Suksesor</th>
              <th>Kesiapan</th><th>Fit / KPI / Risk</th><th>Status</th>${canEdit ? '<th>Aksi</th>' : ''}
            </tr>
          </thead>
          <tbody>
            ${items.map((p) => {
              const cands = p.candidates || [];
              if (cands.length === 0) {
                return `
                  <tr>
                    <td>
                      <div class="mono" style="font-size:11px">${API.esc(p.code)}</div>
                      <strong>${API.esc(p.title)}</strong>
                      <div class="muted" style="font-size:11px">Pemegang: ${API.esc(p.incumbent_name || 'Vacant')} · G${p.grade_min}–${p.grade_max}</div>
                    </td>
                    <td>${benchBadge(p.bench_strength)}</td>
                    <td colspan="${canEdit ? 5 : 4}" class="muted">Belum ada kandidat suksesor terdaftar.</td>
                  </tr>`;
              }
              return cands.map((c, idx) => `
                <tr>
                  ${idx === 0 ? `
                    <td rowspan="${cands.length}">
                      <div class="mono" style="font-size:11px">${API.esc(p.code)}</div>
                      <strong>${API.esc(p.title)}</strong>
                      <div class="muted" style="font-size:11px">Pemegang: ${API.esc(p.incumbent_name || 'Vacant')} · G${p.grade_min}–${p.grade_max}</div>
                    </td>
                    <td rowspan="${cands.length}">${benchBadge(p.bench_strength)}</td>
                  ` : ''}
                  <td>
                    <strong>#${c.priority_rank} ${API.esc(c.candidate_name)}</strong> <span class="badge badge-blue">G${API.esc(c.candidate_grade ?? '-')}</span>
                    <div class="muted" style="font-size:11px">${API.esc(c.cur_position_title || '—')}</div>
                  </td>
                  <td><span class="badge ${readyBadge(c.readiness)}">${API.esc(c.readiness)}</span></td>
                  <td style="font-size:12px">
                    Fit: <strong>${c.cur_fit_pct ?? '-'}%</strong> · KPI: <strong>${c.kpi_score_pct ?? '-'}%</strong>
                    <div class="muted" style="font-size:11px">Flight Risk: <span class="badge ${c.flight_risk === 'HIGH' ? 'badge-red' : 'badge-gray'}">${API.esc(c.flight_risk)}</span></div>
                  </td>
                  <td><span class="badge ${c.status === 'APPROVED' ? 'badge-green' : (c.status === 'IN_REVIEW' ? 'badge-amber' : 'badge-gray')}">${API.esc(c.status)}</span></td>
                  ${canEdit ? `
                    <td>
                      <div class="btn-group">
                        ${['DRAFT', 'REVISION', 'REJECTED'].includes(c.status) ? `<button class="btn btn-primary btn-sm" data-sub-succ="${c.id}">Ajukan</button>` : ''}
                        ${c.status === 'DRAFT' ? `<button class="btn btn-danger btn-sm" data-del-succ="${c.id}">&times;</button>` : ''}
                      </div>
                    </td>` : ''}
                </tr>
              `).join('');
            }).join('')}
          </tbody>
        </table></div>
      </div>
    `;

    const addBtn = document.getElementById('btn-succ-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openSuccessionModal(container));
    container.querySelectorAll('[data-sub-succ]').forEach((b) => {
      b.addEventListener('click', async () => {
        if (!confirm('Ajukan Plan Suksesor ini ke Approval Workflow (SUCCESSION_PLAN)?')) return;
        try {
          await API.post(`/api/development/succession/${b.dataset.subSucc}/submit`, {});
          API.toast('Plan suksesor diajukan.');
          App.refreshApprovalBadge();
          this.renderSuccessionTab(container);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });
    container.querySelectorAll('[data-del-succ]').forEach((b) => {
      b.addEventListener('click', async () => {
        if (!confirm('Hapus kandidat suksesor ini?')) return;
        try {
          await API.del(`/api/development/succession/${b.dataset.delSucc}`);
          API.toast('Kandidat suksesor dihapus.');
          this.renderSuccessionTab(container);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });
  },

  openSuccessionModal(container) {
    const posOpts = this.positions.map((p) => `<option value="${p.id}">${API.esc(p.title)} (${API.esc(p.code)})${p.is_critical ? ' ★' : ''}</option>`).join('');
    const empOpts = this.employees.map((e) => `<option value="${e.id}">${API.esc(e.emp_no)} — ${API.esc(e.full_name)} (G${e.grade ?? '-'})</option>`).join('');
    App.openModal('Tambah Kandidat Suksesor', `
      <form id="succ-form" class="form-grid">
        <label class="full"><span>Posisi Target</span><select name="target_position_id">${posOpts}</select></label>
        <label class="full"><span>Kandidat Suksesor</span><select name="candidate_employee_id">${empOpts}</select></label>
        <label><span>Kesiapan (Readiness)</span>
          <select name="readiness">
            <option value="READY_NOW">READY_NOW (Siap Sekarang)</option>
            <option value="READY_1_2Y" selected>READY_1_2Y (1–2 Tahun)</option>
            <option value="READY_2_3Y">READY_2_3Y (2–3 Tahun)</option>
            <option value="EMERGENCY">EMERGENCY (Pengganti Darurat)</option>
          </select>
        </label>
        <label><span>Prioritas (#1 = Utama)</span><input name="priority_rank" type="number" min="1" value="1"></label>
        <label><span>Flight Risk</span>
          <select name="flight_risk">
            <option value="LOW">LOW</option><option value="MEDIUM">MEDIUM</option><option value="HIGH">HIGH</option>
          </select>
        </label>
        <label class="full"><span>Rencana Akselerasi / Catatan</span><textarea name="development_notes" rows="2"></textarea></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-succ-save">Simpan Kandidat</button>
    `);

    document.getElementById('btn-succ-save').addEventListener('click', async () => {
      const f = document.getElementById('succ-form');
      try {
        await API.post('/api/development/succession', {
          target_position_id: Number(f.target_position_id.value),
          candidate_employee_id: Number(f.candidate_employee_id.value),
          readiness: f.readiness.value,
          priority_rank: Number(f.priority_rank.value || 1),
          flight_risk: f.flight_risk.value,
          development_notes: f.development_notes.value
        });
        App.closeModal();
        API.toast('Kandidat suksesor ditambahkan.');
        this.renderSuccessionTab(container);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  // --- TAB 2: STANDARD KOMPETENSI ---
  async renderStandardsTab(container) {
    const canEdit = App.can('manage_development');
    const [stdRes, compRes] = await Promise.all([
      API.get('/api/development/standards'),
      API.get('/api/development/competencies?include_inactive=1')
    ]);
    const stds = stdRes.items || [];
    const comps = compRes.items || [];

    container.innerHTML = `
      <div class="card" style="margin-bottom:16px">
        <div class="card-header">
          <div>
            <h3 class="card-title">Kamus Kompetensi Planning (Skala 1–5)</h3>
            <div class="muted" style="font-size:12px">1 Basic · 2 Developing · 3 Competent · 4 Advanced · 5 Expert. Sepenuhnya dapat ditambah/diubah di sini.</div>
          </div>
          ${canEdit ? '<button class="btn btn-primary btn-sm" id="btn-comp-add">+ Tambah Kompetensi</button>' : ''}
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Kode</th><th>Nama Kompetensi</th><th>Kelompok</th><th class="num">Posisi Terkait</th><th>Status</th>${canEdit ? '<th></th>' : ''}</tr></thead>
          <tbody>
            ${comps.map((c) => `
              <tr>
                <td class="mono"><strong>${API.esc(c.code)}</strong></td>
                <td><strong>${API.esc(c.name)}</strong><div class="muted" style="font-size:11px">${API.esc(c.description || '')}</div></td>
                <td><span class="badge badge-blue">${API.esc(c.comp_group)}</span></td>
                <td class="num">${c.position_count || 0}</td>
                <td><span class="badge ${c.is_active ? 'badge-green' : 'badge-gray'}">${c.is_active ? 'AKTIF' : 'NONAKTIF'}</span></td>
                ${canEdit ? `<td><button class="btn btn-secondary btn-sm" data-edit-comp="${c.id}">Edit</button></td>` : ''}
              </tr>
            `).join('')}
          </tbody>
        </table></div>
      </div>

      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Matriks Standar Kompetensi per Posisi (${stds.length})</h3>
            <div class="muted" style="font-size:12px">Terapkan per posisi, secara massal (pola kode/level), atau import Excel/CSV.</div>
          </div>
          <div class="btn-group">
            <a class="btn btn-secondary btn-sm" href="/api/development/standards/template.csv" target="_blank">Template CSV</a>
            ${canEdit ? `
              <button class="btn btn-secondary btn-sm" id="btn-std-imp">Import Excel/CSV</button>
              <button class="btn btn-primary btn-sm" id="btn-std-bulk">+ Terapkan Massal</button>
            ` : ''}
          </div>
        </div>
        <div class="table-wrap" style="max-height:360px;overflow:auto"><table>
          <thead><tr><th>Posisi</th><th>Level</th><th>Kompetensi</th><th class="num">Target Level</th><th>Sifat</th>${canEdit ? '<th></th>' : ''}</tr></thead>
          <tbody>
            ${stds.slice(0, 200).map((s) => `
              <tr>
                <td><span class="mono" style="font-size:11px">${API.esc(s.position_code)}</span> <strong>${API.esc(s.position_title)}</strong></td>
                <td><span class="badge badge-gray">${API.esc(s.position_level)}</span></td>
                <td><span class="mono" style="font-size:11px">${API.esc(s.competency_code)}</span> ${API.esc(s.competency_name)}</td>
                <td class="num"><span class="badge badge-blue">Level ${s.target_level}</span></td>
                <td>${s.is_mandatory ? '<span class="badge badge-green">Mandatory</span>' : '<span class="badge badge-gray">Optional</span>'}</td>
                ${canEdit ? `<td><button class="btn btn-danger btn-sm" data-del-std="${s.id}">&times;</button></td>` : ''}
              </tr>
            `).join('')}
          </tbody>
        </table></div>
      </div>
    `;

    const addComp = document.getElementById('btn-comp-add');
    if (addComp) addComp.addEventListener('click', () => this.openCompModal(null, container));
    container.querySelectorAll('[data-edit-comp]').forEach((b) => {
      b.addEventListener('click', () => {
        const c = comps.find((x) => x.id === Number(b.dataset.editComp));
        this.openCompModal(c, container);
      });
    });
    const bulkBtn = document.getElementById('btn-std-bulk');
    if (bulkBtn) bulkBtn.addEventListener('click', () => this.openBulkStandardModal(container));
    const impBtn = document.getElementById('btn-std-imp');
    if (impBtn) impBtn.addEventListener('click', () => this.openImportModal('/api/development/standards/import', 'Import Standar Kompetensi (CSV/XLSX)', 'Kolom: <code>position_code</code>, <code>competency_code</code>, <code>target_level</code> (1-5), <code>is_mandatory</code>.', () => this.renderStandardsTab(container)));

    container.querySelectorAll('[data-del-std]').forEach((b) => {
      b.addEventListener('click', async () => {
        try {
          await API.del(`/api/development/standards/${b.dataset.delStd}`);
          this.renderStandardsTab(container);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });
  },

  openCompModal(c, container) {
    const isEdit = !!c;
    App.openModal(isEdit ? `Edit Kompetensi ${c.code}` : 'Tambah Kompetensi Baru', `
      <form id="comp-form" class="form-grid">
        <label><span>Kode Kompetensi</span><input name="code" value="${API.esc(c?.code || '')}" required placeholder="COMP-DRONE"></label>
        <label><span>Kelompok</span>
          <select name="comp_group">
            ${['TECHNICAL_PLANNING', 'LEADERSHIP', 'CORE'].map((g) => `<option value="${g}" ${c?.comp_group === g ? 'selected' : ''}>${g}</option>`).join('')}
          </select>
        </label>
        <label class="full"><span>Nama Kompetensi</span><input name="name" value="${API.esc(c?.name || '')}" required></label>
        <label class="full"><span>Deskripsi</span><textarea name="description" rows="2">${API.esc(c?.description || '')}</textarea></label>
        <label><span>Level 1</span><input name="level_1_desc" value="${API.esc(c?.level_1_desc || 'Basic / Awareness')}"></label>
        <label><span>Level 2</span><input name="level_2_desc" value="${API.esc(c?.level_2_desc || 'Developing / Guided')}"></label>
        <label><span>Level 3</span><input name="level_3_desc" value="${API.esc(c?.level_3_desc || 'Competent / Independent')}"></label>
        <label><span>Level 4</span><input name="level_4_desc" value="${API.esc(c?.level_4_desc || 'Advanced / Mentor')}"></label>
        <label class="full"><span>Level 5</span><input name="level_5_desc" value="${API.esc(c?.level_5_desc || 'Expert / Thought Leader')}"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-comp-save">Simpan</button>
    `);
    document.getElementById('btn-comp-save').addEventListener('click', async () => {
      const f = document.getElementById('comp-form');
      const payload = {
        code: f.code.value, name: f.name.value, comp_group: f.comp_group.value, description: f.description.value,
        level_1_desc: f.level_1_desc.value, level_2_desc: f.level_2_desc.value, level_3_desc: f.level_3_desc.value,
        level_4_desc: f.level_4_desc.value, level_5_desc: f.level_5_desc.value
      };
      try {
        if (isEdit) await API.put(`/api/development/competencies/${c.id}`, payload);
        else await API.post('/api/development/competencies', payload);
        App.closeModal();
        API.toast('Kompetensi disimpan.');
        this.render(container.parentElement);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openBulkStandardModal(container) {
    const compOpts = this.competencies.map((c) => `<option value="${c.id}">${API.esc(c.code)} — ${API.esc(c.name)}</option>`).join('');
    App.openModal('Terapkan Standar Kompetensi Massal', `
      <form id="std-bulk-form" class="form-grid">
        <label class="full"><span>Kompetensi</span><select name="competency_id">${compOpts}</select></label>
        <label><span>Tipe Pola Posisi</span>
          <select name="match_type">
            <option value="CODE_GLOB">CODE_GLOB (mis. POS-DP-*-FS)</option>
            <option value="LEVEL">LEVEL (mis. SECTION_HEAD)</option>
          </select>
        </label>
        <label><span>Pola Match</span><input name="match_value" required placeholder="POS-DP-*-FS"></label>
        <label><span>Target Level (1–5)</span><input name="target_level" type="number" min="1" max="5" value="3"></label>
        <label><span>Wajib</span><select name="is_mandatory"><option value="1">Mandatory</option><option value="0">Optional</option></select></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-std-bulk-save">Terapkan</button>
    `);
    document.getElementById('btn-std-bulk-save').addEventListener('click', async () => {
      const f = document.getElementById('std-bulk-form');
      try {
        const res = await API.post('/api/development/standards/bulk', {
          competency_id: Number(f.competency_id.value),
          match_type: f.match_type.value,
          match_value: f.match_value.value,
          target_level: Number(f.target_level.value || 3),
          is_mandatory: f.is_mandatory.value === '1'
        });
        App.closeModal();
        API.toast(`Standar diterapkan ke ${res.matched_positions} posisi.`);
        this.renderStandardsTab(container);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  // --- TAB 3: ASSESSMENT & 9-BOX ---
  async renderAssessmentTab(container) {
    const canEdit = App.can('manage_development');
    const data = await API.get('/api/development/assessments?fiscal_year=' + this.fiscalYear);
    const t = data.totals;
    const items = data.items || [];
    const nb = data.nine_box_counts || {};

    container.innerHTML = `
      <div class="grid grid-4" style="margin-bottom:16px">
        <div class="kpi-card primary"><div class="kpi-label">Karyawan Dinilai</div><div class="kpi-value">${t.assessed_count}</div><div class="kpi-sub">FY ${this.fiscalYear}</div></div>
        <div class="kpi-card"><div class="kpi-label">Rata-rata Competency Fit</div><div class="kpi-value">${t.avg_fit_pct}%</div><div class="kpi-sub">${t.ready_fit_count} karyawan &ge;90%</div></div>
        <div class="kpi-card warn"><div class="kpi-label">Memiliki Gap (&lt; Target)</div><div class="kpi-value">${t.with_gap_count}</div><div class="kpi-sub">Prioritas IDP / Training</div></div>
        <div class="kpi-card"><div class="kpi-label">Star / High Potential</div><div class="kpi-value">${(nb['Star (High Perf / High Pot)'] || 0) + (nb['High Potential'] || 0)}</div><div class="kpi-sub">9-Box Top Talent</div></div>
      </div>

      <div class="card">
        <div class="card-header">
          <h3 class="card-title">Hasil Assessment Kompetensi &amp; 9-Box Talent Matrix</h3>
          <div class="btn-group">
            <a class="btn btn-secondary btn-sm" href="/api/development/assessments/template.csv" target="_blank">Template CSV</a>
            <a class="btn btn-secondary btn-sm" href="/api/development/assessments/export.csv?fiscal_year=${this.fiscalYear}" target="_blank">Export Gap CSV</a>
            ${canEdit ? `
              <button class="btn btn-secondary btn-sm" id="btn-ass-imp">Import Excel/CSV</button>
              <button class="btn btn-primary btn-sm" id="btn-ass-add">+ Input Assessment</button>
            ` : ''}
          </div>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Karyawan</th><th>Posisi &amp; Lokasi</th><th class="num">Fit %</th><th class="num">KPI %</th><th>9-Box Talent</th><th class="num">Gap</th><th>Aksi</th></tr></thead>
          <tbody>
            ${items.map((a) => `
              <tr>
                <td><div class="mono" style="font-size:11px">${API.esc(a.emp_no)}</div><strong>${API.esc(a.full_name)}</strong> <span class="badge badge-blue">G${API.esc(a.grade ?? '-')}</span></td>
                <td>${API.esc(a.position_title || '—')}<div class="muted" style="font-size:11px">${API.esc(a.district || a.region || 'HQ')}</div></td>
                <td class="num"><strong>${a.competency_fit_pct}%</strong></td>
                <td class="num">${a.kpi_score_pct != null ? a.kpi_score_pct + '%' : '—'}</td>
                <td><span class="badge ${String(a.nine_box).includes('Star') || String(a.nine_box).includes('High') ? 'badge-green' : 'badge-amber'}">${API.esc(a.nine_box)}</span></td>
                <td class="num">${a.gap_count > 0 ? `<span class="badge badge-red">${a.gap_count} gap</span>` : '<span class="badge badge-green">0</span>'}</td>
                <td><button class="btn btn-secondary btn-sm" data-det-ass="${a.id}">Detail &amp; Rekomendasi</button></td>
              </tr>
            `).join('') || '<tr><td colspan="7" class="muted">Belum ada data assessment.</td></tr>'}
          </tbody>
        </table></div>
      </div>
    `;

    const addBtn = document.getElementById('btn-ass-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openAssessmentModal(container));
    const impBtn = document.getElementById('btn-ass-imp');
    if (impBtn) impBtn.addEventListener('click', () => this.openImportModal('/api/development/assessments/import', 'Import Assessment Kompetensi (CSV/XLSX)', 'Kolom wajib: <code>emp_no</code>, <code>competency_code</code>, <code>actual_level</code> (1-5). Opsional: <code>target_level</code>, <code>period_key</code>, <code>assessor_name</code>.', () => this.renderAssessmentTab(container)));

    container.querySelectorAll('[data-det-ass]').forEach((b) => {
      b.addEventListener('click', () => this.openAssessmentDetail(Number(b.dataset.detAss), canEdit, container));
    });
  },

  async openAssessmentDetail(id, canEdit, container) {
    const res = await API.get(`/api/development/assessments/${id}`);
    const a = res.item;
    App.openModal(`Detail Assessment — ${a.full_name}`, `
      <div class="btn-group" style="margin-bottom:10px">
        <span class="badge badge-blue">Fit: ${a.competency_fit_pct}%</span>
        <span class="badge badge-green">${API.esc(a.nine_box)}</span>
        <span class="muted">Penilai: ${API.esc(a.assessor_name || '-')} (${API.esc(a.assessed_date || '')})</span>
      </div>
      <div class="table-wrap" style="margin-bottom:12px"><table>
        <thead><tr><th>Kompetensi</th><th class="num">Target</th><th class="num">Aktual</th><th class="num">Gap</th></tr></thead>
        <tbody>
          ${(a.scores || []).map((s) => `
            <tr>
              <td><span class="mono" style="font-size:11px">${API.esc(s.competency_code)}</span> <strong>${API.esc(s.competency_name)}</strong></td>
              <td class="num">${s.target_level}</td>
              <td class="num"><strong>${s.actual_level}</strong></td>
              <td class="num"><span class="badge ${s.gap < 0 ? 'badge-red' : 'badge-green'}">${s.gap > 0 ? '+' : ''}${s.gap}</span></td>
            </tr>
          `).join('')}
        </tbody>
      </table></div>
      <h4 style="font-size:13px;margin:8px 0">Rekomendasi Training Penutup Gap</h4>
      ${(a.recommended_programs || []).length ? `
        <div class="table-wrap"><table>
          <thead><tr><th>Program Training</th><th>Kompetensi</th><th>Metode</th><th class="num">Estimasi</th>${canEdit ? '<th></th>' : ''}</tr></thead>
          <tbody>${a.recommended_programs.map((p) => `
            <tr>
              <td><strong>${API.esc(p.name)}</strong><div class="muted" style="font-size:11px">${API.esc(p.provider || '')}</div></td>
              <td>${API.esc(p.competency_name)}</td>
              <td><span class="badge badge-blue">${API.esc(p.delivery_method)}</span></td>
              <td class="num">${API.fmtRp(p.estimated_cost)}</td>
              ${canEdit ? `<td><button class="btn btn-primary btn-sm" data-add-idp="${p.id}">+ Buat IDP</button></td>` : ''}
            </tr>`).join('')}
          </tbody>
        </table></div>` : '<div class="muted">Tidak ada gap kompetensi negatif.</div>'}
    `, '<button class="btn btn-primary" onclick="App.closeModal()">Tutup</button>', true);

    document.querySelectorAll('[data-add-idp]').forEach((b) => {
      b.addEventListener('click', async () => {
        const p = a.recommended_programs.find((x) => x.id === Number(b.dataset.addIdp));
        try {
          await API.post('/api/development/trainings', {
            employee_id: a.employee_id, program_id: p.id, competency_id: p.competency_id,
            fiscal_year: this.fiscalYear, title: p.name, delivery_method: p.delivery_method,
            estimated_cost: p.estimated_cost, notes: `Auto-rekomendasi dari gap assessment ${a.full_name}`
          });
          App.closeModal();
          API.toast('IDP/Training ditambahkan ke tab Training & IDP.');
          this.tab = 'training';
          this.render(container.parentElement);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });
  },

  openAssessmentModal(container) {
    const empOpts = this.employees.map((e) => `<option value="${e.id}">${API.esc(e.emp_no)} — ${API.esc(e.full_name)}</option>`).join('');
    App.openModal('Input / Update Assessment Kompetensi', `
      <form id="ass-form" class="form-grid">
        <label class="full"><span>Karyawan</span><select name="employee_id">${empOpts}</select></label>
        <label><span>Penilai (Assessor)</span><input name="assessor_name" value="${API.esc(App.user?.full_name || '')}"></label>
        <label><span>Tanggal</span><input name="assessed_date" type="date" value="${new Date().toISOString().slice(0, 10)}"></label>
      </form>
      <div style="margin-top:12px">
        <strong style="font-size:13px">Skor Kompetensi (1=Basic .. 5=Expert)</strong>
        <div class="table-wrap" style="margin-top:6px;max-height:240px;overflow:auto"><table>
          <thead><tr><th>Kompetensi</th><th class="num">Target (1–5)</th><th class="num">Aktual (1–5)</th></tr></thead>
          <tbody>
            ${this.competencies.map((c) => `
              <tr data-ass-cid="${c.id}">
                <td><strong>${API.esc(c.name)}</strong> <span class="mono muted" style="font-size:11px">${API.esc(c.code)}</span></td>
                <td class="num"><input type="number" name="tgt" min="1" max="5" value="3" style="width:60px;text-align:center"></td>
                <td class="num"><input type="number" name="act" min="1" max="5" value="3" style="width:60px;text-align:center"></td>
              </tr>
            `).join('')}
          </tbody>
        </table></div>
      </div>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-ass-save">Simpan Assessment</button>
    `, true);

    document.getElementById('btn-ass-save').addEventListener('click', async () => {
      const f = document.getElementById('ass-form');
      const scores = [];
      document.querySelectorAll('[data-ass-cid]').forEach((tr) => {
        scores.push({
          competency_id: Number(tr.dataset.assCid),
          target_level: Number(tr.querySelector('[name=tgt]').value || 3),
          actual_level: Number(tr.querySelector('[name=act]').value || 3)
        });
      });
      try {
        await API.post('/api/development/assessments', {
          employee_id: Number(f.employee_id.value),
          fiscal_year: this.fiscalYear,
          period_key: 'FY',
          assessor_name: f.assessor_name.value,
          assessed_date: f.assessed_date.value,
          scores
        });
        App.closeModal();
        API.toast('Assessment disimpan.');
        this.renderAssessmentTab(container);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  // --- TAB 4: TRAINING & IDP ---
  async renderTrainingTab(container) {
    const canEdit = App.can('manage_development');
    const res = await API.get('/api/development/trainings?fiscal_year=' + this.fiscalYear);
    const items = res.items || [];
    const stBadge = (s) => ({
      DRAFT: 'badge-gray', IN_REVIEW: 'badge-amber', APPROVED: 'badge-blue',
      IN_PROGRESS: 'badge-blue', COMPLETED: 'badge-green', REJECTED: 'badge-red'
    }[s] || 'badge-gray');

    container.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Rencana &amp; Realisasi Training / IDP (FY ${this.fiscalYear})</h3>
            <div class="muted" style="font-size:12px">Pengajuan training disetujui melalui workflow <strong>TRAINING_PLAN</strong> (Dept Head &rarr; HR Admin).</div>
          </div>
          <div class="btn-group">
            <a class="btn btn-secondary btn-sm" href="/api/development/trainings/template.csv" target="_blank">Template CSV</a>
            ${canEdit ? `
              <button class="btn btn-secondary btn-sm" id="btn-trn-imp">Import Excel/CSV</button>
              <button class="btn btn-primary btn-sm" id="btn-trn-add">+ Tambah IDP / Training</button>
            ` : ''}
          </div>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Karyawan</th><th>Program Training &amp; Kompetensi</th><th>Metode</th><th class="num">Biaya</th><th>Sertifikat / Nilai</th><th>Status</th>${canEdit ? '<th>Aksi</th>' : ''}</tr></thead>
          <tbody>
            ${items.map((t) => `
              <tr>
                <td><div class="mono" style="font-size:11px">${API.esc(t.emp_no)}</div><strong>${API.esc(t.full_name)}</strong></td>
                <td><strong>${API.esc(t.title)}</strong><div class="muted" style="font-size:11px">${API.esc(t.competency_name || '—')} · Target ${API.esc(t.target_date || '-')}</div></td>
                <td><span class="badge badge-blue">${API.esc(t.delivery_method)}</span></td>
                <td class="num">${API.fmtRp(t.actual_cost > 0 ? t.actual_cost : t.estimated_cost)}</td>
                <td style="font-size:12px">${t.certificate_no ? `<div class="mono">${API.esc(t.certificate_no)}</div>` : ''}${t.post_test_score != null ? `Nilai: <strong>${t.post_test_score}</strong>` : '<span class="muted">—</span>'}</td>
                <td><span class="badge ${stBadge(t.status)}">${API.esc(t.status)}</span></td>
                ${canEdit ? `
                  <td>
                    <div class="btn-group">
                      ${['DRAFT', 'REVISION', 'REJECTED'].includes(t.status) ? `<button class="btn btn-primary btn-sm" data-sub-trn="${t.id}">Ajukan</button>` : ''}
                      ${['APPROVED', 'IN_PROGRESS'].includes(t.status) ? `<button class="btn btn-secondary btn-sm" data-cmp-trn="${t.id}">Selesai</button>` : ''}
                    </div>
                  </td>` : ''}
              </tr>
            `).join('') || '<tr><td colspan="7" class="muted">Belum ada data training.</td></tr>'}
          </tbody>
        </table></div>
      </div>
    `;

    const addBtn = document.getElementById('btn-trn-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openTrainingModal(container));
    const impBtn = document.getElementById('btn-trn-imp');
    if (impBtn) impBtn.addEventListener('click', () => this.openImportModal('/api/development/trainings/import', 'Import Riwayat Training (CSV/XLSX)', 'Kolom wajib: <code>emp_no</code>, <code>title</code> (atau <code>program_code</code>).', () => this.renderTrainingTab(container)));

    container.querySelectorAll('[data-sub-trn]').forEach((b) => {
      b.addEventListener('click', async () => {
        if (!confirm('Ajukan Training/IDP ini ke Approval Workflow (TRAINING_PLAN)?')) return;
        try {
          await API.post(`/api/development/trainings/${b.dataset.subTrn}/submit`, {});
          API.toast('Usulan training diajukan.');
          App.refreshApprovalBadge();
          this.renderTrainingTab(container);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });

    container.querySelectorAll('[data-cmp-trn]').forEach((b) => {
      b.addEventListener('click', () => {
        const t = items.find((x) => x.id === Number(b.dataset.cmpTrn));
        this.openCompleteTrainingModal(t, container);
      });
    });
  },

  openTrainingModal(container) {
    const empOpts = this.employees.map((e) => `<option value="${e.id}">${API.esc(e.emp_no)} — ${API.esc(e.full_name)}</option>`).join('');
    const progOpts = '<option value="">— Custom Training —</option>' + this.programs.map((p) => `<option value="${p.id}">${API.esc(p.code)} — ${API.esc(p.name)} (${API.fmtRp(p.estimated_cost)})</option>`).join('');
    App.openModal('Tambah Rencana Training / IDP', `
      <form id="trn-form" class="form-grid">
        <label class="full"><span>Karyawan</span><select name="employee_id">${empOpts}</select></label>
        <label class="full"><span>Dari Katalog Program</span><select name="program_id">${progOpts}</select></label>
        <label class="full"><span>Judul Training (opsional jika pilih katalog)</span><input name="title" placeholder="Nama pelatihan..."></label>
        <label><span>Target Tanggal</span><input name="target_date" type="date"></label>
        <label><span>Estimasi Biaya (Rp)</span><input name="estimated_cost" type="number" min="0" value="0"></label>
        <label class="full"><span>Catatan</span><input name="notes"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-trn-save">Simpan Draft IDP</button>
    `);
    document.getElementById('btn-trn-save').addEventListener('click', async () => {
      const f = document.getElementById('trn-form');
      try {
        await API.post('/api/development/trainings', {
          employee_id: Number(f.employee_id.value),
          program_id: f.program_id.value ? Number(f.program_id.value) : null,
          title: f.title.value,
          target_date: f.target_date.value,
          estimated_cost: f.estimated_cost.value ? Number(f.estimated_cost.value) : '',
          fiscal_year: this.fiscalYear,
          notes: f.notes.value
        });
        App.closeModal();
        API.toast('Rencana training disimpan.');
        this.renderTrainingTab(container);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openCompleteTrainingModal(t, container) {
    App.openModal(`Catat Penyelesaian — ${t.title}`, `
      <form id="trn-cmp-form" class="form-grid">
        <label><span>Tanggal Selesai</span><input name="completed_date" type="date" value="${new Date().toISOString().slice(0, 10)}"></label>
        <label><span>Biaya Aktual (Rp)</span><input name="actual_cost" type="number" value="${t.estimated_cost || 0}"></label>
        <label><span>Nilai Post-Test</span><input name="post_test_score" type="number" step="0.5" value="85"></label>
        <label><span>No. Sertifikat</span><input name="certificate_no" placeholder="CERT-..."></label>
        <label class="full"><span>Masa Berlaku Sertifikat</span><input name="valid_until" type="date"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-trn-cmp-save">Tandai Selesai</button>
    `);
    document.getElementById('btn-trn-cmp-save').addEventListener('click', async () => {
      const f = document.getElementById('trn-cmp-form');
      try {
        await API.put(`/api/development/trainings/${t.id}`, {
          status: 'COMPLETED',
          completed_date: f.completed_date.value,
          actual_cost: Number(f.actual_cost.value || 0),
          post_test_score: Number(f.post_test_score.value || 0),
          certificate_no: f.certificate_no.value,
          valid_until: f.valid_until.value
        });
        App.closeModal();
        API.toast('Training ditandai selesai.');
        this.renderTrainingTab(container);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openImportModal(baseUrl, title, hintHtml, onDone) {
    let lastPayload = null;
    App.openModal(title, `
      <div class="form-stack">
        <div class="muted" style="font-size:12px">${hintHtml}</div>
        <input type="file" id="dev-imp-file" accept=".csv,.xlsx">
        <div id="dev-imp-preview"></div>
      </div>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Tutup</button>
      <button class="btn btn-primary hidden" id="btn-dev-imp-commit">Konfirmasi &amp; Import</button>
    `, true);

    document.getElementById('dev-imp-file').addEventListener('change', async (e) => {
      const file = e.target.files[0];
      if (!file) return;
      const area = document.getElementById('dev-imp-preview');
      area.innerHTML = '<div class="muted">Memvalidasi file...</div>';
      try {
        const b64 = await new Promise((resolve, reject) => {
          const reader = new FileReader();
          reader.onload = () => {
            const res = String(reader.result || '');
            resolve(res.includes(',') ? res.split(',')[1] : res);
          };
          reader.onerror = reject;
          reader.readAsDataURL(file);
        });
        lastPayload = { filename: file.name, file_base64: b64, fiscal_year: this.fiscalYear };
        const prev = await API.post(baseUrl + '/preview', lastPayload);
        area.innerHTML = `
          <div class="btn-group" style="margin:10px 0">
            <span class="badge badge-blue">Total: ${prev.total_rows}</span>
            <span class="badge badge-green">Valid: ${prev.valid_count}</span>
            <span class="badge ${prev.error_count ? 'badge-red' : 'badge-gray'}">Error: ${prev.error_count}</span>
          </div>
          <div class="table-wrap" style="max-height:240px;overflow:auto"><table>
            <thead><tr><th>Baris</th><th>Aksi</th><th>Ringkasan</th><th>Catatan</th></tr></thead>
            <tbody>${prev.preview.map((r) => `
              <tr>
                <td>${r.row}</td>
                <td><span class="badge ${r.action === 'ERROR' ? 'badge-red' : 'badge-green'}">${r.action}</span></td>
                <td class="mono" style="font-size:11px">${API.esc(JSON.stringify({ emp: r.emp_no, pos: r.position_code, comp: r.competency_code, title: r.title }))}</td>
                <td class="muted" style="font-size:11px">${API.esc((r.errors || []).join('; '))}</td>
              </tr>`).join('')}
            </tbody>
          </table></div>
        `;
        document.getElementById('btn-dev-imp-commit').classList.toggle('hidden', prev.valid_count === 0);
      } catch (err) {
        area.innerHTML = `<div class="form-error">${API.esc(err.message)}</div>`;
      }
    });

    document.getElementById('btn-dev-imp-commit').addEventListener('click', async () => {
      if (!lastPayload) return;
      try {
        await API.post(baseUrl + '/commit', lastPayload);
        App.closeModal();
        API.toast('Import selesai.');
        if (onDone) onDone();
      } catch (err) { API.toast(err.message, 'error'); }
    });
  }
};
