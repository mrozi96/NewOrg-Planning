/* M6: Budget Capex / Opex, Monthly Plan, Real-time Absorption & Import CSV/XLSX */
window.BudgetView = {
  fiscalYear: 2026,
  tab: 'lines',
  filter: { region: '', mitra: '', company: '', district: '' },
  budgetType: '',
  statusFilter: '',
  query: '',
  orgUnits: [],
  locations: [],
  lastData: null,

  async render(container) {
    const [ouRes, locRes] = await Promise.all([API.get('/api/org-units'), API.get('/api/locations')]);
    this.orgUnits = ouRes.items || [];
    this.locations = locRes.items || [];
    const canEdit = App.can('manage_budget');

    container.innerHTML = `
      <div class="tabs">
        <button class="tab-btn ${this.tab === 'lines' ? 'active' : ''}" data-btab="lines">Daftar Budget Line</button>
        <button class="tab-btn ${this.tab === 'summary' ? 'active' : ''}" data-btab="summary">Ringkasan Serapan</button>
        <button class="tab-btn ${this.tab === 'monthly' ? 'active' : ''}" data-btab="monthly">Rencana Bulanan (M01–M12)</button>
      </div>
      <div class="filter-bar">
        <div id="bdg-loc-filter" style="display:flex;flex-wrap:wrap;gap:10px;flex:3"></div>
        <label style="flex:0 1 130px"><span>Tipe</span>
          <select id="bdg-type">
            <option value="">Semua</option>
            <option value="OPEX" ${this.budgetType === 'OPEX' ? 'selected' : ''}>OPEX</option>
            <option value="CAPEX" ${this.budgetType === 'CAPEX' ? 'selected' : ''}>CAPEX</option>
          </select>
        </label>
        <label style="flex:0 1 140px"><span>Status</span>
          <select id="bdg-status">
            <option value="">Semua</option>
            ${['DRAFT', 'IN_REVIEW', 'REVISION', 'APPROVED', 'REJECTED'].map((s) => `<option value="${s}" ${this.statusFilter === s ? 'selected' : ''}>${s}</option>`).join('')}
          </select>
        </label>
        <label style="flex:1 1 170px"><span>Cari Kode / Uraian</span><input id="bdg-q" type="search" value="${API.esc(this.query)}" placeholder="Kode / kategori..."></label>
      </div>
      <div id="bdg-kpi-cards"></div>
      <div id="bdg-body"><div class="card muted">Memuat data budget...</div></div>
    `;

    container.querySelectorAll('[data-btab]').forEach((b) => {
      b.addEventListener('click', () => {
        this.tab = b.dataset.btab;
        this.render(container);
      });
    });

    await App.renderLocationFilter(document.getElementById('bdg-loc-filter'), this.filter, () => this.load(canEdit));
    document.getElementById('bdg-type').addEventListener('change', (e) => { this.budgetType = e.target.value; this.load(canEdit); });
    document.getElementById('bdg-status').addEventListener('change', (e) => { this.statusFilter = e.target.value; this.load(canEdit); });
    document.getElementById('bdg-q').addEventListener('input', (e) => {
      this.query = e.target.value;
      clearTimeout(this._deb);
      this._deb = setTimeout(() => this.load(canEdit), 250);
    });

    await this.load(canEdit);
  },

  async load(canEdit) {
    const qs = API.qs({
      ...this.filter, fiscal_year: this.fiscalYear,
      budget_type: this.budgetType, status: this.statusFilter, q: this.query
    });
    const data = await API.get('/api/budget/lines' + qs);
    this.lastData = data;
    const t = data.totals;

    document.getElementById('bdg-kpi-cards').innerHTML = `
      <div class="grid grid-4" style="margin-bottom:16px">
        <div class="kpi-card primary">
          <div class="kpi-label">Total Budget FY ${this.fiscalYear}</div>
          <div class="kpi-value" style="font-size:20px">${API.fmtRp(t.annual_budget)}</div>
          <div class="kpi-sub">Opex ${API.fmtRp(t.opex_budget)} · Capex ${API.fmtRp(t.capex_budget)}</div>
        </div>
        <div class="kpi-card warn">
          <div class="kpi-label">Committed (PR / PO)</div>
          <div class="kpi-value" style="font-size:20px">${API.fmtRp(t.committed_amount)}</div>
          <div class="kpi-sub">PR/PO berjalan belum diterima</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Actual Realisasi</div>
          <div class="kpi-value" style="font-size:20px">${API.fmtRp(t.actual_amount)}</div>
          <div class="kpi-sub">Serapan total ${t.utilization_pct}%</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Sisa Budget (Available)</div>
          <div class="kpi-value" style="font-size:20px;color:${t.available_amount < 0 ? 'var(--red)' : 'var(--primary)'}">${API.fmtRp(t.available_amount)}</div>
          <div class="kpi-sub">${t.line_count} budget line</div>
        </div>
      </div>
    `;

    const body = document.getElementById('bdg-body');
    if (this.tab === 'summary') return this.renderSummaryTab(body, data);
    if (this.tab === 'monthly') return this.renderMonthlyTab(body, data, canEdit);
    return this.renderLinesTab(body, data, canEdit, qs);
  },

  renderLinesTab(body, data, canEdit, qs) {
    const items = data.items || [];
    const stBadge = (s) => ({
      DRAFT: 'badge-gray', IN_REVIEW: 'badge-amber', REVISION: 'badge-amber',
      APPROVED: 'badge-green', REJECTED: 'badge-red'
    }[s] || 'badge-gray');

    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <h3 class="card-title">Daftar Budget Capex &amp; Opex (FY ${this.fiscalYear})</h3>
          <div class="btn-group">
            <a class="btn btn-secondary btn-sm" href="/api/budget/template.csv" target="_blank">Template CSV</a>
            <a class="btn btn-secondary btn-sm" href="/api/budget/export.csv${qs}" target="_blank">Export CSV</a>
            ${canEdit ? `
              <button class="btn btn-secondary btn-sm" id="btn-bdg-imp">Import Excel/CSV</button>
              <button class="btn btn-primary btn-sm" id="btn-bdg-add">+ Budget Line</button>
            ` : ''}
          </div>
        </div>
        <div class="table-wrap"><table>
          <thead>
            <tr>
              <th>Kode / Tipe</th><th>Uraian &amp; Kategori</th><th>Unit / Lokasi</th>
              <th class="num">Pagu Budget</th><th class="num">Committed</th><th class="num">Actual</th>
              <th class="num">Sisa (Avail)</th><th class="num">%</th><th>Status</th>${canEdit ? '<th>Aksi</th>' : ''}
            </tr>
          </thead>
          <tbody>
            ${items.map((r) => `
              <tr>
                <td>
                  <div class="mono" style="font-size:11px">${API.esc(r.code)}</div>
                  <span class="badge ${r.budget_type === 'CAPEX' ? 'badge-blue' : 'badge-gray'}">${API.esc(r.budget_type)}</span>
                </td>
                <td>
                  <strong>${API.esc(r.title)}</strong>
                  <div class="muted" style="font-size:11px">${API.esc(r.category)}${r.coa_code ? ' · COA ' + API.esc(r.coa_code) : ''}</div>
                </td>
                <td>
                  <div>${API.esc(r.dept_name)}</div>
                  <div class="muted" style="font-size:11px">${API.esc(r.district || r.region || 'HQ')}</div>
                </td>
                <td class="num"><strong>${API.fmtRp(r.annual_budget)}</strong></td>
                <td class="num">${API.fmtRp(r.committed_amount)}</td>
                <td class="num">${API.fmtRp(r.actual_amount)}</td>
                <td class="num" style="color:${r.available_amount < 0 ? 'var(--red)' : 'inherit'}"><strong>${API.fmtRp(r.available_amount)}</strong></td>
                <td class="num"><span class="badge ${r.utilization_pct > 100 ? 'badge-red' : (r.utilization_pct >= 80 ? 'badge-amber' : 'badge-green')}">${r.utilization_pct}%</span></td>
                <td><span class="badge ${stBadge(r.status)}">${API.esc(r.status)}</span></td>
                ${canEdit ? `
                  <td>
                    <div class="btn-group">
                      <button class="btn btn-secondary btn-sm" data-edit-bdg="${r.id}">Edit</button>
                      <button class="btn btn-secondary btn-sm" data-mo-bdg="${r.id}">M01–12</button>
                      ${['DRAFT', 'REVISION', 'REJECTED'].includes(r.status) ? `<button class="btn btn-primary btn-sm" data-sub-bdg="${r.id}">Ajukan</button>` : ''}
                    </div>
                  </td>` : ''}
              </tr>
            `).join('') || '<tr><td colspan="10" class="muted">Belum ada budget line pada filter ini.</td></tr>'}
          </tbody>
        </table></div>
      </div>
    `;

    const addBtn = document.getElementById('btn-bdg-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openLineModal(null, canEdit));
    const impBtn = document.getElementById('btn-bdg-imp');
    if (impBtn) impBtn.addEventListener('click', () => this.openImportModal(canEdit));

    body.querySelectorAll('[data-edit-bdg]').forEach((b) => {
      b.addEventListener('click', () => {
        const item = items.find((x) => x.id === Number(b.dataset.editBdg));
        this.openLineModal(item, canEdit);
      });
    });
    body.querySelectorAll('[data-mo-bdg]').forEach((b) => {
      b.addEventListener('click', () => {
        const item = items.find((x) => x.id === Number(b.dataset.moBdg));
        this.openMonthlyModal(item, canEdit);
      });
    });
    body.querySelectorAll('[data-sub-bdg]').forEach((b) => {
      b.addEventListener('click', async () => {
        if (!confirm('Ajukan Budget Line ini ke Approval Workflow?')) return;
        try {
          await API.post(`/api/budget/lines/${b.dataset.subBdg}/submit`, {});
          API.toast('Budget diajukan untuk persetujuan.');
          App.refreshApprovalBadge();
          this.load(canEdit);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });
  },

  renderSummaryTab(body, data) {
    body.innerHTML = `
      <div class="card" style="margin-bottom:16px">
        <div class="card-header"><h3 class="card-title">Serapan Budget per Department</h3></div>
        <div class="table-wrap"><table>
          <thead><tr><th>Department</th><th class="num">Lines</th><th class="num">OPEX</th><th class="num">CAPEX</th><th class="num">Total Budget</th><th class="num">Committed</th><th class="num">Actual</th><th class="num">Available</th><th class="num">% Serapan</th></tr></thead>
          <tbody>
            ${(data.by_department || []).map((d) => `
              <tr>
                <td><strong>${API.esc(d.dept_name)}</strong></td>
                <td class="num">${d.lines}</td>
                <td class="num">${API.fmtRp(d.opex)}</td>
                <td class="num">${API.fmtRp(d.capex)}</td>
                <td class="num"><strong>${API.fmtRp(d.annual_budget)}</strong></td>
                <td class="num">${API.fmtRp(d.committed_amount)}</td>
                <td class="num">${API.fmtRp(d.actual_amount)}</td>
                <td class="num">${API.fmtRp(d.available_amount)}</td>
                <td class="num"><span class="badge ${d.utilization_pct > 100 ? 'badge-red' : 'badge-green'}">${d.utilization_pct}%</span></td>
              </tr>
            `).join('')}
          </tbody>
        </table></div>
      </div>
      <div class="card">
        <div class="card-header"><h3 class="card-title">Serapan Budget per Region</h3></div>
        <div class="table-wrap"><table>
          <thead><tr><th>Region</th><th class="num">Lines</th><th class="num">Total Budget</th><th class="num">Committed</th><th class="num">Actual</th><th class="num">Available</th><th class="num">% Serapan</th></tr></thead>
          <tbody>
            ${(data.by_region || []).map((r) => `
              <tr>
                <td><strong>${API.esc(r.region)}</strong></td>
                <td class="num">${r.lines}</td>
                <td class="num"><strong>${API.fmtRp(r.annual_budget)}</strong></td>
                <td class="num">${API.fmtRp(r.committed_amount)}</td>
                <td class="num">${API.fmtRp(r.actual_amount)}</td>
                <td class="num">${API.fmtRp(r.available_amount)}</td>
                <td class="num"><span class="badge ${r.utilization_pct > 100 ? 'badge-red' : 'badge-green'}">${r.utilization_pct}%</span></td>
              </tr>
            `).join('')}
          </tbody>
        </table></div>
      </div>
    `;
  },

  renderMonthlyTab(body, data, canEdit) {
    const items = data.items || [];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <h3 class="card-title">Distribusi Rencana Budget Bulanan M01–M12 (dalam Juta Rp)</h3>
          <span class="muted" style="font-size:12px">Klik tombol M01–12 pada baris untuk mengubah rencana per bulan.</span>
        </div>
        <div class="table-wrap"><table>
          <thead>
            <tr>
              <th>Kode / Uraian</th>
              ${months.map((m) => `<th class="num">${m}</th>`).join('')}
              <th class="num">Total</th>
              ${canEdit ? '<th></th>' : ''}
            </tr>
          </thead>
          <tbody>
            ${items.map((r) => {
              const map = {};
              (r.monthly || []).forEach((m) => { map[m.month_no] = m.plan_amount; });
              return `
                <tr>
                  <td><div class="mono" style="font-size:11px">${API.esc(r.code)}</div><div style="font-size:12px">${API.esc(r.title)}</div></td>
                  ${Array.from({ length: 12 }, (_, i) => `<td class="num mono" style="font-size:11px">${((map[i + 1] || 0) / 1e6).toFixed(1)}</td>`).join('')}
                  <td class="num mono"><strong>${(r.annual_budget / 1e6).toFixed(1)}</strong></td>
                  ${canEdit ? `<td><button class="btn btn-secondary btn-sm" data-mo-bdg="${r.id}">Edit</button></td>` : ''}
                </tr>
              `;
            }).join('')}
          </tbody>
        </table></div>
      </div>
    `;
    body.querySelectorAll('[data-mo-bdg]').forEach((b) => {
      b.addEventListener('click', () => {
        const item = items.find((x) => x.id === Number(b.dataset.moBdg));
        this.openMonthlyModal(item, canEdit);
      });
    });
  },

  openLineModal(item, canEdit) {
    const isEdit = !!item;
    const cats = (this.lastData && this.lastData.categories) || ['Survei & Pemetaan', 'Hardware GIS/GPS/Drone', 'Lisensi FMIS/Software', 'Operasional Mandah', 'Monitoring TMA Gambut', 'Lain-lain Operasional'];
    const ouOpts = this.orgUnits.map((u) => `<option value="${u.id}" ${item && item.org_unit_id === u.id ? 'selected' : ''}>${API.esc(u.code)} — ${API.esc(u.name)}</option>`).join('');
    const locOpts = '<option value="">— HQ / Umum —</option>' + this.locations.map((l) => `<option value="${l.id}" ${item && item.location_id === l.id ? 'selected' : ''}>${API.esc(l.code)} — ${API.esc(l.district || l.region)}</option>`).join('');

    App.openModal(isEdit ? `Edit Budget ${item.code}` : 'Tambah Budget Line Baru', `
      <form id="bdg-form" class="form-grid">
        <label><span>Kode Budget</span><input name="code" value="${API.esc(item?.code || '')}" ${isEdit ? 'readonly' : 'required'} placeholder="BDG-2026-OP-011"></label>
        <label><span>Tipe Budget</span>
          <select name="budget_type">
            <option value="OPEX" ${item?.budget_type === 'OPEX' ? 'selected' : ''}>OPEX (Operasional)</option>
            <option value="CAPEX" ${item?.budget_type === 'CAPEX' ? 'selected' : ''}>CAPEX (Investasi / Aset)</option>
          </select>
        </label>
        <label class="full"><span>Uraian / Nama Budget Line</span><input name="title" value="${API.esc(item?.title || '')}" required></label>
        <label><span>Unit Organisasi</span><select name="org_unit_id">${ouOpts}</select></label>
        <label><span>Lokasi</span><select name="location_id">${locOpts}</select></label>
        <label><span>Kategori</span>
          <select name="category">
            ${cats.map((c) => `<option value="${API.esc(c)}" ${item?.category === c ? 'selected' : ''}>${API.esc(c)}</option>`).join('')}
          </select>
        </label>
        <label><span>Kode COA / Cost Center</span><input name="coa_code" value="${API.esc(item?.coa_code || '')}" placeholder="5101-SURV"></label>
        <label class="full"><span>Total Pagu Tahunan (Rp)</span><input name="annual_budget" type="number" min="0" step="100000" value="${item?.annual_budget ?? 0}" required></label>
        <label class="full"><span>Keterangan</span><textarea name="description" rows="2">${API.esc(item?.description || '')}</textarea></label>
      </form>
    `, `
      ${isEdit && item.status === 'DRAFT' ? '<button class="btn btn-danger" id="btn-bdg-del" style="margin-right:auto">Hapus</button>' : ''}
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-bdg-save">Simpan</button>
    `);

    const delBtn = document.getElementById('btn-bdg-del');
    if (delBtn) {
      delBtn.addEventListener('click', async () => {
        if (!confirm(`Hapus budget ${item.code}?`)) return;
        try {
          await API.del(`/api/budget/lines/${item.id}`);
          App.closeModal();
          API.toast('Budget dihapus.');
          this.load(canEdit);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    }

    document.getElementById('btn-bdg-save').addEventListener('click', async () => {
      const f = document.getElementById('bdg-form');
      const payload = {
        code: f.code.value, fiscal_year: this.fiscalYear,
        budget_type: f.budget_type.value, org_unit_id: Number(f.org_unit_id.value),
        location_id: f.location_id.value ? Number(f.location_id.value) : null,
        coa_code: f.coa_code.value, category: f.category.value,
        title: f.title.value, annual_budget: Number(f.annual_budget.value || 0),
        description: f.description.value
      };
      try {
        if (isEdit) await API.put(`/api/budget/lines/${item.id}`, payload);
        else await API.post('/api/budget/lines', payload);
        App.closeModal();
        API.toast('Budget line disimpan.');
        this.load(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openMonthlyModal(item, canEdit) {
    const map = {};
    (item.monthly || []).forEach((m) => { map[m.month_no] = m; });
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
    App.openModal(`Rencana Bulanan M01–M12: ${item.code}`, `
      <div class="muted" style="font-size:12px;margin-bottom:10px">${API.esc(item.title)} — Total tahunan otomatis mengikuti jumlah rencana M01–M12.</div>
      <form id="bdg-mo-form" class="form-grid">
        ${months.map((lbl, idx) => {
          const mno = idx + 1;
          const m = map[mno] || { plan_amount: 0, actual_direct: 0 };
          return `<label><span>M${String(mno).padStart(2, '0')} (${lbl}) — Plan Rp</span><input name="m_${mno}" type="number" min="0" step="100000" value="${m.plan_amount}"></label>`;
        }).join('')}
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-bdg-mo-save">Simpan Bulanan</button>
    `, true);

    document.getElementById('btn-bdg-mo-save').addEventListener('click', async () => {
      const f = document.getElementById('bdg-mo-form');
      const arr = [];
      for (let m = 1; m <= 12; m++) {
        arr.push({ month_no: m, plan_amount: Number(f[`m_${m}`].value || 0) });
      }
      try {
        await API.post(`/api/budget/lines/${item.id}/monthly`, { months: arr });
        App.closeModal();
        API.toast('Rencana bulanan disimpan.');
        this.load(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openImportModal(canEdit) {
    let lastPayload = null;
    App.openModal('Import Budget Capex/Opex (CSV / XLSX)', `
      <div class="form-stack">
        <div class="muted" style="font-size:12px">
          Unggah file <strong>.csv</strong> atau <strong>.xlsx</strong>. Kolom wajib: <code>code</code>, <code>budget_type</code> (OPEX/CAPEX), <code>org_unit_code</code>, <code>title</code>, <code>annual_budget</code> (atau <code>m01</code>..<code>m12</code>).
        </div>
        <input type="file" id="bdg-imp-file" accept=".csv,.xlsx">
        <div id="bdg-imp-preview"></div>
      </div>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Tutup</button>
      <button class="btn btn-primary hidden" id="btn-bdg-imp-commit">Konfirmasi &amp; Import</button>
    `, true);

    document.getElementById('bdg-imp-file').addEventListener('change', async (e) => {
      const file = e.target.files[0];
      if (!file) return;
      const area = document.getElementById('bdg-imp-preview');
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
        const prev = await API.post('/api/budget/import/preview', lastPayload);
        area.innerHTML = `
          <div class="btn-group" style="margin:10px 0">
            <span class="badge badge-blue">Total: ${prev.total_rows}</span>
            <span class="badge badge-green">Valid: ${prev.valid_count}</span>
            <span class="badge ${prev.error_count ? 'badge-red' : 'badge-gray'}">Error: ${prev.error_count}</span>
          </div>
          <div class="table-wrap" style="max-height:260px;overflow:auto"><table>
            <thead><tr><th>Baris</th><th>Kode</th><th>Tipe</th><th>Unit</th><th>Uraian</th><th class="num">Budget</th><th>Aksi</th><th>Catatan</th></tr></thead>
            <tbody>${prev.preview.map((r) => `
              <tr>
                <td>${r.row}</td><td class="mono">${API.esc(r.code)}</td><td>${API.esc(r.budget_type)}</td>
                <td class="mono">${API.esc(r.org_unit_code)}</td><td>${API.esc(r.title)}</td>
                <td class="num">${API.fmtRp(r.annual_budget)}</td>
                <td><span class="badge ${r.action === 'ERROR' ? 'badge-red' : (r.action === 'CREATE' ? 'badge-green' : 'badge-blue')}">${r.action}</span></td>
                <td class="muted" style="font-size:11px">${API.esc((r.errors || []).join('; '))}</td>
              </tr>`).join('')}
            </tbody>
          </table></div>
        `;
        document.getElementById('btn-bdg-imp-commit').classList.toggle('hidden', prev.valid_count === 0);
      } catch (err) {
        area.innerHTML = `<div class="form-error">${API.esc(err.message)}</div>`;
      }
    });

    document.getElementById('btn-bdg-imp-commit').addEventListener('click', async () => {
      if (!lastPayload) return;
      try {
        const res = await API.post('/api/budget/import/commit', lastPayload);
        App.closeModal();
        API.toast(`Import budget selesai: ${res.created} baru, ${res.updated} update, ${res.skipped} dilewati.`);
        this.load(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  }
};
