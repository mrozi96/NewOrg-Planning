/* M4: Role Charter & Job Description Cascading */
window.CharterView = {
  tab: 'cascade',
  rootPositionId: '',
  selectedPositionId: null,
  collapsed: new Set(),
  positions: [],

  statusBadge(st) {
    const map = {
      APPROVED: 'badge-green',
      IN_REVIEW: 'badge-blue',
      SUBMITTED: 'badge-blue',
      REVISION: 'badge-amber',
      REJECTED: 'badge-red',
      DRAFT: 'badge-gray'
    };
    return `<span class="badge ${map[st] || 'badge-gray'}">${API.esc(st || 'BELUM ADA')}</span>`;
  },

  async render(container) {
    const listRes = await API.get('/api/charters?fiscal_year=2026');
    this.positions = listRes.items || [];
    if (!this.rootPositionId && this.positions.length) {
      const root = this.positions.find((p) => !p.reports_to_position_id) || this.positions[0];
      this.rootPositionId = String(root.position_id);
    }

    container.innerHTML = `
      <div class="tabs">
        <button class="tab-btn ${this.tab === 'cascade' ? 'active' : ''}" data-tab="cascade">Cascading Tree (Atas → Bawah)</button>
        <button class="tab-btn ${this.tab === 'list' ? 'active' : ''}" data-tab="list">Daftar Semua Posisi (${this.positions.length})</button>
        ${this.selectedPositionId ? `<button class="tab-btn ${this.tab === 'detail' ? 'active' : ''}" data-tab="detail">Detail / Edit JD</button>` : ''}
      </div>
      <div id="charter-body"></div>
    `;
    container.querySelectorAll('.tab-btn').forEach((btn) => {
      btn.addEventListener('click', () => { this.tab = btn.dataset.tab; this.render(container); });
    });

    const body = document.getElementById('charter-body');
    if (this.tab === 'cascade') await this.renderCascade(body, container);
    else if (this.tab === 'detail' && this.selectedPositionId) await this.renderDetail(body, container, this.selectedPositionId);
    else this.renderList(body, container);
  },

  async renderCascade(body, rootContainer) {
    const res = await API.get('/api/charters/cascade' + API.qs({ root_position_id: this.rootPositionId, fiscal_year: 2026 }));
    const rootOpts = this.positions.map((p) =>
      `<option value="${p.position_id}" ${String(p.position_id) === String(this.rootPositionId) ? 'selected' : ''}>${API.esc(p.position_title)} (${API.esc(p.position_level)})</option>`
    ).join('');

    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div class="btn-group">
            <label style="flex-direction:row;align-items:center;gap:8px">
              <span>Mulai dari Posisi:</span>
              <select id="ch-root-sel" style="min-width:280px">${rootOpts}</select>
            </label>
          </div>
          <div class="btn-group">
            <button class="btn btn-secondary btn-sm" id="ch-expand-all">Expand Semua</button>
            <button class="btn btn-secondary btn-sm" id="ch-collapse-dept">Ringkas Dept</button>
          </div>
        </div>
        <div class="muted" style="font-size:12px;margin-bottom:12px">
          Klik <strong>Lihat / Edit JD</strong> pada posisi mana pun untuk membuka Role Charter lengkap, melihat kaitan akuntabilitas ke atasan, atau mengajukan approval.
        </div>
        <div class="cascade-wrap">
          ${res.root ? this.renderCascadeNode(res.root, 0) : '<div class="muted">Belum ada struktur posisi.</div>'}
        </div>
      </div>
    `;

    document.getElementById('ch-root-sel').addEventListener('change', (e) => {
      this.rootPositionId = e.target.value;
      this.collapsed.clear();
      this.renderCascade(body, rootContainer);
    });
    document.getElementById('ch-expand-all').addEventListener('click', () => {
      this.collapsed.clear();
      this.renderCascade(body, rootContainer);
    });
    document.getElementById('ch-collapse-dept').addEventListener('click', () => {
      this.collapsed.clear();
      this.positions.filter((p) => p.position_level === 'DEPT_HEAD').forEach((p) => this.collapsed.add(p.position_id));
      this.renderCascade(body, rootContainer);
    });
    body.querySelectorAll('[data-toggle-ch]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const id = Number(btn.dataset.toggleCh);
        if (this.collapsed.has(id)) this.collapsed.delete(id);
        else this.collapsed.add(id);
        this.renderCascade(body, rootContainer);
      });
    });
    body.querySelectorAll('[data-open-ch]').forEach((btn) => {
      btn.addEventListener('click', () => {
        this.selectedPositionId = Number(btn.dataset.openCh);
        this.tab = 'detail';
        this.render(rootContainer);
      });
    });
  },

  renderCascadeNode(node, depth) {
    const hasChildren = node.children && node.children.length > 0;
    const isCollapsed = this.collapsed.has(node.id);
    const accs = (node.accountabilities || []).slice(0, 5);
    const extraAcc = (node.accountabilities || []).length - accs.length;

    return `
      <div class="cascade-node depth-${Math.min(depth, 4)}">
        <div class="cascade-card">
          <div class="cascade-head">
            <div style="display:flex;align-items:center;gap:8px;flex-wrap:wrap">
              ${hasChildren ? `<button class="btn-icon" style="padding:0 5px;font-size:13px" data-toggle-ch="${node.id}">${isCollapsed ? '▸' : '▾'}</button>` : '<span style="width:18px;display:inline-block"></span>'}
              <span class="badge badge-blue">${API.esc(node.position_level.replace(/_/g, ' '))}</span>
              <strong>${API.esc(node.title)}</strong>
              <span class="muted" style="font-size:12px">(${API.esc(node.org_unit_short || node.org_unit_name)}${node.incumbents ? ' · ' + API.esc(node.incumbents) : ''})</span>
            </div>
            <div class="btn-group">
              ${this.statusBadge(node.charter_status)}
              ${node.version ? `<span class="mono muted" style="font-size:11px">v${node.version}</span>` : ''}
              <button class="btn btn-secondary btn-sm" data-open-ch="${node.id}">Lihat / Edit JD</button>
            </div>
          </div>
          ${node.job_purpose ? `<div class="cascade-purpose">${API.esc(node.job_purpose)}</div>` : '<div class="cascade-purpose muted">Role Charter belum diisi.</div>'}
          ${accs.length ? `
            <div class="cascade-accs">
              ${accs.map((a) => `
                <div class="acc-pill">
                  <span class="mono" style="font-weight:700">${API.esc(a.code)}</span>
                  <span>${API.esc(a.area)}</span>
                  ${a.weight_pct ? `<span class="muted">(${a.weight_pct}%)</span>` : ''}
                  ${a.parent_accountability_id ? '<span class="acc-link" title="Terhubung ke akuntabilitas atasan">↳ cascaded</span>' : ''}
                </div>
              `).join('')}
              ${extraAcc > 0 ? `<div class="acc-pill muted">+${extraAcc} lainnya</div>` : ''}
            </div>
          ` : ''}
        </div>
        ${hasChildren && !isCollapsed ? `<div class="cascade-children">${node.children.map((c) => this.renderCascadeNode(c, depth + 1)).join('')}</div>` : ''}
      </div>
    `;
  },

  renderList(body, rootContainer) {
    body.innerHTML = `
      <div class="card">
        <div class="card-header"><h3 class="card-title">Status Role Charter &amp; JD Seluruh Posisi (FY 2026)</h3></div>
        <div class="table-wrap"><table>
          <thead><tr><th>Kode</th><th>Posisi</th><th>Unit</th><th>Level</th><th>Pemegang</th><th>Status JD</th><th class="num">Versi</th><th class="num">Akunt.</th><th></th></tr></thead>
          <tbody>${this.positions.map((p) => `
            <tr>
              <td class="mono">${API.esc(p.position_code)}</td>
              <td><strong>${API.esc(p.position_title)}</strong></td>
              <td>${API.esc(p.org_unit_short || p.org_unit_name)}</td>
              <td><span class="badge badge-blue">${API.esc(p.position_level)}</span></td>
              <td class="muted">${API.esc(p.incumbents || 'Vacant')}</td>
              <td>${this.statusBadge(p.charter_status)}</td>
              <td class="num">${p.version ? 'v' + p.version : '—'}</td>
              <td class="num">${p.accountability_count || 0}</td>
              <td><button class="btn btn-secondary btn-sm" data-open-ch="${p.position_id}">Buka JD</button></td>
            </tr>`).join('')}
          </tbody>
        </table></div>
      </div>
    `;
    body.querySelectorAll('[data-open-ch]').forEach((btn) => {
      btn.addEventListener('click', () => {
        this.selectedPositionId = Number(btn.dataset.openCh);
        this.tab = 'detail';
        this.render(rootContainer);
      });
    });
  },

  async renderDetail(body, rootContainer, posId) {
    const res = await API.get(`/api/charters/position/${posId}?fiscal_year=2026`);
    const p = res.position;
    const rc = res.charter;
    const accs = res.accountabilities || [];
    const parentAccs = res.parent_accountabilities || [];
    const ap = res.approval;
    const canEdit = App.can('manage_charter');
    const isEditable = canEdit && (!rc || ['DRAFT', 'REVISION', 'REJECTED', 'APPROVED'].includes(rc.status));
    const canSubmit = canEdit && rc && ['DRAFT', 'REVISION', 'REJECTED'].includes(rc.status);

    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <div style="display:flex;align-items:center;gap:8px;flex-wrap:wrap">
              <button class="btn btn-secondary btn-sm" id="ch-back">← Kembali</button>
              <h3 class="card-title">${API.esc(p.title)}</h3>
              <span class="badge badge-blue">${API.esc(p.position_level)}</span>
              ${this.statusBadge(rc?.status)}
              ${rc ? `<span class="mono muted">v${rc.version}</span>` : ''}
            </div>
            <div class="muted" style="font-size:12px;margin-top:4px">
              ${API.esc(p.org_unit_name)} · Melapor ke: <strong>${API.esc(p.reports_to_title || 'Root / Top')}</strong> · Pemegang: ${API.esc(p.incumbents || 'Vacant')}
            </div>
          </div>
          <div class="btn-group">
            ${isEditable ? `<button class="btn btn-secondary btn-sm" id="ch-edit">${rc ? (rc.status === 'APPROVED' ? 'Buat Revisi Baru' : 'Edit Charter') : '+ Buat Role Charter'}</button>` : ''}
            ${canSubmit ? `<button class="btn btn-primary btn-sm" id="ch-submit">Ajukan Approval (Submit JD)</button>` : ''}
          </div>
        </div>

        ${ap ? `
          <div class="info-strip" style="margin-bottom:14px">
            <div><strong>Approval:</strong> <span class="mono">${API.esc(ap.request_no)}</span> — ${this.statusBadge(ap.status)}
              ${ap.current_step ? `<span class="muted">· Menunggu: ${API.esc(ap.current_step.step_label)}</span>` : ''}
            </div>
            <button class="btn btn-secondary btn-sm" id="ch-open-ap">Lihat Timeline</button>
          </div>
        ` : ''}

        ${rc ? `
          <div class="grid grid-2">
            <div style="background:var(--surface-alt);border:1px solid var(--border);border-radius:8px;padding:14px">
              <h4 style="margin:0 0 6px">Tujuan Jabatan (Job Purpose)</h4>
              <p style="margin:0">${API.esc(rc.job_purpose)}</p>
              <h4 style="margin:14px 0 6px">Wewenang &amp; Limit Keputusan</h4>
              <p style="margin:0" class="muted">${API.esc(rc.authority_notes || '-')}</p>
            </div>
            <div style="background:var(--surface-alt);border:1px solid var(--border);border-radius:8px;padding:14px">
              <h4 style="margin:0 0 6px">Kualifikasi</h4>
              <p style="margin:0" class="muted">${API.esc(rc.qualifications || '-')}</p>
              <h4 style="margin:14px 0 6px">Kompetensi Utama</h4>
              <div class="btn-group">${(rc.competencies || []).map((c) => `<span class="badge badge-green">${API.esc(c)}</span>`).join('') || '<span class="muted">-</span>'}</div>
              <h4 style="margin:14px 0 6px">Highlight KPI &amp; Hubungan Kerja</h4>
              <ul style="margin:0;padding-left:18px;font-size:12px">
                ${(rc.kpi_highlights || []).map((k) => `<li>${API.esc(k)}</li>`).join('')}
                ${(rc.working_relationships || []).map((w) => `<li class="muted">${API.esc(w)}</li>`).join('')}
              </ul>
            </div>
          </div>

          <div style="margin-top:18px">
            <div class="card-header">
              <h3 class="card-title">Akuntabilitas Utama (Cascading dari Atasan)</h3>
              ${canEdit && ['DRAFT', 'REVISION', 'REJECTED'].includes(rc.status) ? `<button class="btn btn-primary btn-sm" id="ch-add-acc">+ Tambah Akuntabilitas</button>` : ''}
            </div>
            <div class="table-wrap"><table>
              <thead><tr><th>Kode</th><th>Area</th><th>Pernyataan &amp; Indikator Output</th><th>Induk (Atasan)</th><th class="num">Bobot</th>${canEdit && ['DRAFT', 'REVISION', 'REJECTED'].includes(rc.status) ? '<th></th>' : ''}</tr></thead>
              <tbody>${accs.map((a) => `
                <tr>
                  <td class="mono"><strong>${API.esc(a.code)}</strong></td>
                  <td><strong>${API.esc(a.area)}</strong></td>
                  <td>${API.esc(a.statement)}${a.output_indicator ? `<div class="muted" style="font-size:11px">Output: ${API.esc(a.output_indicator)}</div>` : ''}</td>
                  <td>${a.parent_code ? `<span class="badge badge-green">↳ ${API.esc(a.parent_code)}</span><div class="muted" style="font-size:11px">${API.esc(a.parent_area || '')}</div>` : '<span class="muted">—</span>'}</td>
                  <td class="num">${a.weight_pct || 0}%</td>
                  ${canEdit && ['DRAFT', 'REVISION', 'REJECTED'].includes(rc.status) ? `<td><button class="btn btn-danger btn-sm" data-del-acc="${a.id}">Hapus</button></td>` : ''}
                </tr>`).join('') || '<tr><td colspan="6" class="muted">Belum ada akuntabilitas.</td></tr>'}
              </tbody>
            </table></div>
          </div>
        ` : '<div class="muted">Role Charter untuk posisi ini belum dibuat. Klik "+ Buat Role Charter" untuk memulai.</div>'}
      </div>
    `;

    document.getElementById('ch-back').addEventListener('click', () => { this.tab = 'cascade'; this.render(rootContainer); });
    const openAp = document.getElementById('ch-open-ap');
    if (openAp && ap) openAp.addEventListener('click', () => ApprovalView.openDetailDrawer(ap.id, () => this.render(rootContainer)));
    const editBtn = document.getElementById('ch-edit');
    if (editBtn) editBtn.addEventListener('click', () => this.openCharterModal(p, rc, rootContainer));
    const subBtn = document.getElementById('ch-submit');
    if (subBtn) subBtn.addEventListener('click', async () => {
      const comment = prompt('Catatan pengajuan (opsional):', 'Mohon review & persetujuan Role Charter.');
      if (comment === null) return;
      try {
        await API.post(`/api/charters/${rc.id}/submit`, { comment });
        API.toast('Role Charter berhasil diajukan ke alur approval.');
        App.refreshApprovalBadge();
        this.renderDetail(body, rootContainer, posId);
      } catch (err) { API.toast(err.message, 'error'); }
    });
    const addAcc = document.getElementById('ch-add-acc');
    if (addAcc) addAcc.addEventListener('click', () => this.openAccModal(rc.id, parentAccs, body, rootContainer, posId));
    body.querySelectorAll('[data-del-acc]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        if (!confirm('Hapus akuntabilitas ini?')) return;
        try {
          await API.del(`/api/accountabilities/${btn.dataset.delAcc}`);
          API.toast('Akuntabilitas dihapus.');
          this.renderDetail(body, rootContainer, posId);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });
  },

  openCharterModal(pos, rc, rootContainer) {
    App.openModal(rc ? `Edit Role Charter — ${pos.title}` : `Buat Role Charter — ${pos.title}`, `
      <form id="rc-form" class="form-stack">
        <label><span>Tujuan Jabatan (Job Purpose)</span><textarea name="job_purpose" required>${API.esc(rc?.job_purpose || '')}</textarea></label>
        <label><span>Wewenang &amp; Limit Keputusan</span><textarea name="authority_notes">${API.esc(rc?.authority_notes || '')}</textarea></label>
        <label><span>Kualifikasi (Pendidikan &amp; Pengalaman)</span><textarea name="qualifications">${API.esc(rc?.qualifications || '')}</textarea></label>
        <label><span>Kompetensi (pisahkan dengan koma)</span><input name="competencies" value="${API.esc((rc?.competencies || []).join(', '))}" placeholder="Forestry Planning, GIS, Leadership"></label>
        <label><span>Highlight KPI (satu per baris)</span><textarea name="kpi_highlights">${API.esc((rc?.kpi_highlights || []).join('\n'))}</textarea></label>
        <label><span>Hubungan Kerja (satu per baris)</span><textarea name="working_relationships">${API.esc((rc?.working_relationships || []).join('\n'))}</textarea></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-rc-save">Simpan Role Charter</button>
    `);

    document.getElementById('btn-rc-save').addEventListener('click', async () => {
      const f = document.getElementById('rc-form');
      try {
        await API.post('/api/charters', {
          position_id: pos.id,
          fiscal_year: 2026,
          job_purpose: f.job_purpose.value,
          authority_notes: f.authority_notes.value,
          qualifications: f.qualifications.value,
          competencies: f.competencies.value.split(',').map((s) => s.trim()).filter(Boolean),
          kpi_highlights: f.kpi_highlights.value.split('\n').map((s) => s.trim()).filter(Boolean),
          working_relationships: f.working_relationships.value.split('\n').map((s) => s.trim()).filter(Boolean)
        });
        App.closeModal();
        API.toast('Role Charter disimpan.');
        this.render(rootContainer);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openAccModal(charterId, parentAccs, body, rootContainer, posId) {
    const parentOpts = '<option value="">— Tanpa link atasan —</option>' + parentAccs.map((pa) =>
      `<option value="${pa.id}">${API.esc(pa.code)} — ${API.esc(pa.area)} (${API.esc(pa.position_title)})</option>`
    ).join('');

    App.openModal('Tambah Akuntabilitas Utama', `
      <form id="acc-form" class="form-grid">
        <label><span>Kode</span><input name="code" required placeholder="OP-A3"></label>
        <label><span>Bobot (%)</span><input name="weight_pct" type="number" min="0" max="100" value="25"></label>
        <label class="full"><span>Area Tanggung Jawab</span><input name="area" required placeholder="BPC & RO Distrik"></label>
        <label class="full"><span>Link ke Akuntabilitas Atasan (Cascading)</span><select name="parent_accountability_id">${parentOpts}</select></label>
        <label class="full"><span>Pernyataan Akuntabilitas</span><textarea name="statement" required></textarea></label>
        <label class="full"><span>Indikator Output</span><input name="output_indicator" placeholder="Dokumen BPC disahkan tepat waktu"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-acc-save">Simpan</button>
    `);

    document.getElementById('btn-acc-save').addEventListener('click', async () => {
      const f = document.getElementById('acc-form');
      try {
        await API.post(`/api/charters/${charterId}/accountabilities`, {
          code: f.code.value,
          weight_pct: Number(f.weight_pct.value || 0),
          area: f.area.value,
          parent_accountability_id: f.parent_accountability_id.value || null,
          statement: f.statement.value,
          output_indicator: f.output_indicator.value
        });
        App.closeModal();
        API.toast('Akuntabilitas ditambahkan.');
        this.renderDetail(body, rootContainer, posId);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  }
};
