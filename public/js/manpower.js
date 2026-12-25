/* M3: Standard Manning vs Aktual & Direktori Karyawan (+ Import CSV/XLSX) */
window.ManpowerView = {
  filterState: { region: '', mitra: '', company: '', district: '' },
  empFilter: { region: '', mitra: '', company: '', district: '' },
  empQuery: '',
  positions: [],
  locations: [],

  manningTab: 'gap',

  async renderManning(container) {
    container.innerHTML = `
      <div class="tabs">
        <button class="tab-btn ${this.manningTab === 'gap' ? 'active' : ''}" data-mtab="gap">Gap Manning</button>
        <button class="tab-btn ${this.manningTab === 'drivers' ? 'active' : ''}" data-mtab="drivers">Driver Beban Kerja</button>
        <button class="tab-btn ${this.manningTab === 'norms' ? 'active' : ''}" data-mtab="norms">Master Norma &amp; WLA</button>
        <button class="tab-btn ${this.manningTab === 'sim' ? 'active' : ''}" data-mtab="sim">Simulasi &amp; Apply</button>
      </div>
      <div id="man-tab-content"></div>
    `;
    container.querySelectorAll('[data-mtab]').forEach((btn) => {
      btn.addEventListener('click', () => {
        this.manningTab = btn.dataset.mtab;
        this.renderManning(container);
      });
    });

    const content = document.getElementById('man-tab-content');
    if (this.manningTab === 'drivers') {
      return window.ManningCalcView.renderDrivers(content);
    }
    if (this.manningTab === 'norms') {
      return window.ManningCalcView.renderNorms(content);
    }
    if (this.manningTab === 'sim') {
      return window.ManningCalcView.renderSimulation(content);
    }

    content.innerHTML = `
      <div id="man-loc-filter" class="filter-bar"></div>
      <div id="man-body"><div class="card muted">Memuat data manning...</div></div>
    `;
    await App.renderLocationFilter(document.getElementById('man-loc-filter'), this.filterState, () => this.loadManning());
    await this.loadManning();
  },

  async loadManning() {
    const data = await API.get('/api/manning/summary' + API.qs({ ...this.filterState, fiscal_year: 2026 }));
    const t = data.totals;
    const canEdit = App.can('manage_manpower');

    const rowsHtml = (data.rows || []).map((r) => {
      const stBadge = {
        VACANT: 'badge-amber',
        OVER: 'badge-blue',
        MATCHED: 'badge-green',
        UNPLANNED: 'badge-gray'
      }[r.status] || 'badge-gray';
      return `
        <tr>
          <td class="mono">${API.esc(r.position_code)}</td>
          <td><strong>${API.esc(r.position_title)}</strong> ${r.is_critical ? '<span class="badge badge-red">Critical</span>' : ''}</td>
          <td>${API.esc(r.dept_name)} <div class="muted" style="font-size:11px">${API.esc(r.org_unit_name)}</div></td>
          <td><span class="badge badge-blue">${API.esc(r.position_level)}</span></td>
          <td class="muted">${API.esc(r.district || r.region || '—')}</td>
          <td class="num">
            ${canEdit
              ? `<input type="number" min="0" value="${r.standard_hc}" data-std-pos="${r.position_id}" data-std-loc="${r.location_id || ''}" style="width:64px;text-align:right;padding:4px 6px">`
              : r.standard_hc}
          </td>
          <td class="num"><strong>${r.actual_hc}</strong></td>
          <td class="num">${r.gap > 0 ? `+${r.gap}` : r.gap}</td>
          <td><span class="badge ${stBadge}">${API.esc(r.status)}</span></td>
          <td class="muted" style="font-size:12px;max-width:220px">${API.esc(r.incumbents || '—')}</td>
        </tr>
      `;
    }).join('');

    document.getElementById('man-body').innerHTML = `
      <div class="grid grid-4" style="margin-bottom:16px">
        <div class="kpi-card"><div class="kpi-label">Total Standard HC</div><div class="kpi-value">${t.standard_hc}</div></div>
        <div class="kpi-card primary"><div class="kpi-label">Total Aktual HC</div><div class="kpi-value">${t.actual_hc}</div><div class="kpi-sub">Fill Rate ${t.fill_rate_pct}%</div></div>
        <div class="kpi-card warn"><div class="kpi-label">Vacant</div><div class="kpi-value">${t.vacant_hc}</div><div class="kpi-sub">${t.critical_vacant} posisi kritikal</div></div>
        <div class="kpi-card"><div class="kpi-label">Over Formasi</div><div class="kpi-value">${t.over_hc}</div></div>
      </div>

      <div class="card">
        <div class="card-header">
          <h3 class="card-title">Matriks Standard Manning vs Aktual (FY 2026)</h3>
          <span class="muted" style="font-size:12px">${canEdit ? 'Ubah angka Std HC lalu keluar dari kolom untuk menyimpan.' : 'Mode baca saja.'}</span>
        </div>
        <div class="table-wrap"><table>
          <thead>
            <tr>
              <th>Kode</th><th>Posisi</th><th>Department / Unit</th><th>Level</th><th>Lokasi</th>
              <th class="num">Std HC</th><th class="num">Akt HC</th><th class="num">Gap</th><th>Status</th><th>Pemegang</th>
            </tr>
          </thead>
          <tbody>${rowsHtml || '<tr><td colspan="10" class="muted">Tidak ada data.</td></tr>'}</tbody>
        </table></div>
      </div>
    `;

    if (canEdit) {
      document.querySelectorAll('[data-std-pos]').forEach((inp) => {
        inp.addEventListener('change', async () => {
          try {
            await API.post('/api/manning/standards', {
              position_id: Number(inp.dataset.stdPos),
              location_id: inp.dataset.stdLoc ? Number(inp.dataset.stdLoc) : null,
              fiscal_year: 2026,
              standard_hc: Number(inp.value || 0)
            });
            API.toast('Standard manning diperbarui.');
            this.loadManning();
          } catch (err) { API.toast(err.message, 'error'); }
        });
      });
    }
  },

  async renderEmployees(container) {
    const [posRes, locRes] = await Promise.all([API.get('/api/positions'), API.get('/api/locations')]);
    this.positions = posRes.items || [];
    this.locations = locRes.items || [];
    const canEdit = App.can('manage_manpower');

    container.innerHTML = `
      <div class="filter-bar">
        <div id="emp-loc-filter" style="display:flex;flex-wrap:wrap;gap:10px;flex:3"></div>
        <label style="flex:1 1 200px"><span>Cari NIP / Nama / Posisi</span><input id="emp-q" type="search" value="${API.esc(this.empQuery)}" placeholder="Ketik kata kunci..."></label>
      </div>
      <div class="card">
        <div class="card-header">
          <div class="btn-group">
            <h3 class="card-title">Direktori Karyawan Planning</h3>
            <span id="emp-privacy-badge" class="badge badge-gray"></span>
          </div>
          <div class="btn-group">
            <a class="btn btn-secondary btn-sm" href="/api/employees/template.csv" target="_blank">Template CSV</a>
            ${canEdit ? `
              <button class="btn btn-secondary btn-sm" id="btn-emp-import">Import Excel/CSV</button>
              <button class="btn btn-primary btn-sm" id="btn-emp-add">+ Karyawan</button>
            ` : ''}
          </div>
        </div>
        <div id="emp-table-wrap" class="table-wrap"><div class="muted">Memuat karyawan...</div></div>
      </div>
    `;

    await App.renderLocationFilter(document.getElementById('emp-loc-filter'), this.empFilter, () => this.loadEmployees(canEdit));
    document.getElementById('emp-q').addEventListener('input', (e) => {
      this.empQuery = e.target.value;
      clearTimeout(this._deb);
      this._deb = setTimeout(() => this.loadEmployees(canEdit), 250);
    });
    const addBtn = document.getElementById('btn-emp-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openEmployeeModal(null, canEdit));
    const impBtn = document.getElementById('btn-emp-import');
    if (impBtn) impBtn.addEventListener('click', () => this.openImportModal(canEdit));

    await this.loadEmployees(canEdit);
  },

  async loadEmployees(canEdit) {
    const res = await API.get('/api/employees' + API.qs({ ...this.empFilter, q: this.empQuery }));
    const items = res.items || [];
    const badge = document.getElementById('emp-privacy-badge');
    if (badge) {
      badge.textContent = res.sensitive_allowed ? 'Akses HR Penuh' : 'Data Sensitif Disembunyikan';
      badge.className = `badge ${res.sensitive_allowed ? 'badge-green' : 'badge-amber'}`;
    }

    const wrap = document.getElementById('emp-table-wrap');
    wrap.innerHTML = `<table>
      <thead>
        <tr>
          <th>NIP</th><th>Nama Lengkap</th><th>Grade</th><th>Posisi &amp; Unit</th><th>Lokasi</th>
          <th>Status</th><th>Pendidikan</th><th>NIK / Salary</th>${canEdit ? '<th></th>' : ''}
        </tr>
      </thead>
      <tbody>
        ${items.map((e) => `
          <tr>
            <td class="mono">${API.esc(e.emp_no)}</td>
            <td>
              <strong>${API.esc(e.full_name)}</strong>
              <div class="muted" style="font-size:11px">${API.esc(e.email || '')} ${e.phone ? '· ' + API.esc(e.phone) : ''}</div>
            </td>
            <td class="mono"><span class="badge badge-blue">G${API.esc(e.grade ?? '-')}</span></td>
            <td>
              ${API.esc(e.position_title || '—')}
              <div class="muted" style="font-size:11px">${API.esc(e.org_unit_short || e.org_unit_name || '')}</div>
            </td>
            <td class="muted">${API.esc(e.district || e.region || '—')}</td>
            <td><span class="badge ${e.employment_status === 'PERMANENT' ? 'badge-green' : 'badge-amber'}">${API.esc(e.employment_status)}</span></td>
            <td class="muted" style="font-size:12px">${API.esc(e.education || '-')} ${API.esc(e.major || '')}</td>
            <td class="mono muted" style="font-size:11px">${API.esc(e.nik || '-')} / ${API.esc(e.salary_band || '-')}</td>
            ${canEdit ? `<td><button class="btn btn-secondary btn-sm" data-edit-emp="${e.id}">Edit</button></td>` : ''}
          </tr>
        `).join('') || '<tr><td colspan="9" class="muted">Tidak ada karyawan pada filter ini.</td></tr>'}
      </tbody>
    </table>`;

    wrap.querySelectorAll('[data-edit-emp]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const e = items.find((x) => x.id === Number(btn.dataset.editEmp));
        this.openEmployeeModal(e, canEdit);
      });
    });
  },

  openEmployeeModal(e, canEdit) {
    const isEdit = !!e;
    const posOpts = '<option value="">— Belum ditempatkan —</option>' + this.positions.map((p) =>
      `<option value="${p.id}" ${e && e.position_id === p.id ? 'selected' : ''}>${API.esc(p.title)} (${p.code})</option>`).join('');
    const locOpts = '<option value="">— Pilih Lokasi —</option>' + this.locations.map((l) =>
      `<option value="${l.id}" ${e && e.base_location_id === l.id ? 'selected' : ''}>${API.esc(l.code)} — ${API.esc(l.district)}</option>`).join('');
    const statuses = ['PERMANENT', 'CONTRACT', 'PROBATION', 'INTERN'];

    App.openModal(isEdit ? `Edit Karyawan ${e.emp_no}` : 'Tambah Karyawan Baru', `
      <form id="emp-form" class="form-grid">
        <label><span>NIP / Employee No</span><input name="emp_no" value="${API.esc(e?.emp_no || '')}" required placeholder="PLN-0022"></label>
        <label><span>Grade (1–20)</span><input name="grade" type="number" min="1" max="20" value="${API.esc(e?.grade ?? '')}"></label>
        <label class="full"><span>Nama Lengkap</span><input name="full_name" value="${API.esc(e?.full_name || '')}" required></label>
        <label class="full"><span>Penempatan Posisi (Primary)</span><select name="position_id">${posOpts}</select></label>
        <label class="full"><span>Lokasi Basis</span><select name="base_location_id">${locOpts}</select></label>
        <label><span>Status Karyawan</span><select name="employment_status">${statuses.map((s) => `<option ${e?.employment_status === s ? 'selected' : ''}>${s}</option>`).join('')}</select></label>
        <label><span>Tanggal Bergabung</span><input name="join_date" type="date" value="${API.esc(e?.join_date || '')}"></label>
        <label><span>Email</span><input name="email" type="email" value="${API.esc(e?.email || '')}"></label>
        <label><span>No. Telepon</span><input name="phone" value="${API.esc(e?.phone || '')}"></label>
        <label><span>Pendidikan</span><input name="education" value="${API.esc(e?.education || '')}" placeholder="S1 / S2"></label>
        <label><span>Jurusan</span><input name="major" value="${API.esc(e?.major || '')}" placeholder="Kehutanan"></label>
        <label><span>NIK (Sensitif HR)</span><input name="nik" value="${API.esc(e?.nik && e.nik !== '••••••' ? e.nik : '')}"></label>
        <label><span>Salary Band (Sensitif HR)</span><input name="salary_band" value="${API.esc(e?.salary_band && e.salary_band !== '••••••' ? e.salary_band : '')}"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-emp-save">Simpan</button>
    `);

    document.getElementById('btn-emp-save').addEventListener('click', async () => {
      const f = document.getElementById('emp-form');
      const payload = {
        emp_no: f.emp_no.value, full_name: f.full_name.value, grade: f.grade.value,
        position_id: f.position_id.value, base_location_id: f.base_location_id.value,
        employment_status: f.employment_status.value, join_date: f.join_date.value,
        email: f.email.value, phone: f.phone.value, education: f.education.value,
        major: f.major.value, nik: f.nik.value, salary_band: f.salary_band.value
      };
      try {
        if (isEdit) await API.put(`/api/employees/${e.id}`, payload);
        else await API.post('/api/employees', payload);
        App.closeModal();
        API.toast('Data karyawan disimpan.');
        this.loadEmployees(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openImportModal(canEdit) {
    let lastPayload = null;
    App.openModal('Import Karyawan (CSV / XLSX)', `
      <div class="form-stack">
        <div class="muted" style="font-size:12px">
          Unggah file <strong>.csv</strong> atau <strong>.xlsx</strong> (sheet pertama). Kolom wajib: <code>emp_no</code>, <code>full_name</code>.
          Opsional: <code>grade</code>, <code>position_code</code>, <code>location_code</code>, <code>employment_status</code>, <code>email</code>, <code>phone</code>, <code>education</code>, <code>major</code>, <code>join_date</code>.
        </div>
        <input type="file" id="imp-file" accept=".csv,.xlsx">
        <div id="imp-preview-area"></div>
      </div>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Tutup</button>
      <button class="btn btn-primary hidden" id="btn-imp-commit">Konfirmasi &amp; Import</button>
    `, true);

    document.getElementById('imp-file').addEventListener('change', async (e) => {
      const file = e.target.files[0];
      if (!file) return;
      const area = document.getElementById('imp-preview-area');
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
        lastPayload = { filename: file.name, file_base64: b64 };
        const prev = await API.post('/api/employees/import/preview', lastPayload);
        area.innerHTML = `
          <div class="btn-group" style="margin:10px 0">
            <span class="badge badge-blue">Total: ${prev.total_rows}</span>
            <span class="badge badge-green">Valid: ${prev.valid_count}</span>
            <span class="badge ${prev.error_count ? 'badge-red' : 'badge-gray'}">Error: ${prev.error_count}</span>
          </div>
          <div class="table-wrap" style="max-height:280px;overflow:auto"><table>
            <thead><tr><th>Baris</th><th>NIP</th><th>Nama</th><th>Grade</th><th>Posisi</th><th>Lokasi</th><th>Aksi</th><th>Catatan</th></tr></thead>
            <tbody>${prev.preview.map((r) => `
              <tr>
                <td>${r.row}</td>
                <td class="mono">${API.esc(r.emp_no)}</td>
                <td>${API.esc(r.full_name)}</td>
                <td>${API.esc(r.grade ?? '-')}</td>
                <td class="mono">${API.esc(r.position_code || '-')}</td>
                <td class="mono">${API.esc(r.location_code || '-')}</td>
                <td><span class="badge ${r.action === 'ERROR' ? 'badge-red' : (r.action === 'CREATE' ? 'badge-green' : 'badge-blue')}">${r.action}</span></td>
                <td class="muted" style="font-size:11px">${API.esc((r.errors || []).join('; '))}</td>
              </tr>`).join('')}
            </tbody>
          </table></div>
        `;
        document.getElementById('btn-imp-commit').classList.toggle('hidden', prev.valid_count === 0);
      } catch (err) {
        area.innerHTML = `<div class="form-error">${API.esc(err.message)}</div>`;
      }
    });

    document.getElementById('btn-imp-commit').addEventListener('click', async () => {
      if (!lastPayload) return;
      try {
        const res = await API.post('/api/employees/import/commit', lastPayload);
        App.closeModal();
        API.toast(`Import selesai: ${res.created} baru, ${res.updated} update, ${res.skipped} dilewati.`);
        this.loadEmployees(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  }
};
