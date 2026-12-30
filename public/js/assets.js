/* M8: Monitoring Aset Planning (Dynamic Categories, Register, Calibration/Maintenance, Transfer Workflow, PO Capex Integration & Import) */
window.AssetsView = {
  tab: 'register',
  filter: { region: '', mitra: '', company: '', district: '' },
  catFilter: '',
  condFilter: '',
  calibFilter: '',
  query: '',
  categories: [],
  orgUnits: [],
  locations: [],
  employees: [],

  async render(container) {
    const [catRes, ouRes, locRes, empRes] = await Promise.all([
      API.get('/api/asset-categories'),
      API.get('/api/org-units'),
      API.get('/api/locations'),
      API.get('/api/employees')
    ]);
    this.categories = catRes.items || [];
    this.orgUnits = ouRes.items || [];
    this.locations = locRes.items || [];
    this.employees = empRes.items || [];

    container.innerHTML = `
      <div class="tabs">
        <button class="tab-btn ${this.tab === 'register' ? 'active' : ''}" data-atab="register">Register Aset</button>
        <button class="tab-btn ${this.tab === 'calib' ? 'active' : ''}" data-atab="calib">Kalibrasi &amp; Maintenance</button>
        <button class="tab-btn ${this.tab === 'transfers' ? 'active' : ''}" data-atab="transfers">Mutasi &amp; Penghapusan</button>
        <button class="tab-btn ${this.tab === 'pos' ? 'active' : ''}" data-atab="pos">PO Capex Siap Daftar</button>
      </div>
      <div id="ast-content"></div>
    `;
    container.querySelectorAll('[data-atab]').forEach((b) => {
      b.addEventListener('click', () => {
        this.tab = b.dataset.atab;
        this.render(container);
      });
    });

    const content = document.getElementById('ast-content');
    if (this.tab === 'calib') return this.renderCalibTab(content);
    if (this.tab === 'transfers') return this.renderTransfersTab(content);
    if (this.tab === 'pos') return this.renderPendingPosTab(content);
    return this.renderRegisterTab(content);
  },

  async renderRegisterTab(container) {
    const canEdit = App.can('manage_asset');
    container.innerHTML = `
      <div class="filter-bar">
        <div id="ast-loc-filter" style="display:flex;flex-wrap:wrap;gap:10px;flex:3"></div>
        <label style="flex:0 1 160px"><span>Kategori (Master)</span>
          <select id="ast-cat">
            <option value="">Semua Kategori</option>
            ${this.categories.map((c) => `<option value="${c.id}" ${String(this.catFilter) === String(c.id) ? 'selected' : ''}>${API.esc(c.name)}</option>`).join('')}
          </select>
        </label>
        <label style="flex:0 1 135px"><span>Kalibrasi</span>
          <select id="ast-calib">
            <option value="">Semua</option>
            <option value="OVERDUE" ${this.calibFilter === 'OVERDUE' ? 'selected' : ''}>Overdue</option>
            <option value="DUE_SOON" ${this.calibFilter === 'DUE_SOON' ? 'selected' : ''}>Jatuh Tempo &le;30h</option>
            <option value="OK" ${this.calibFilter === 'OK' ? 'selected' : ''}>Valid (OK)</option>
          </select>
        </label>
        <label style="flex:1 1 160px"><span>Cari Kode / Nama / SN</span><input id="ast-q" type="search" value="${API.esc(this.query)}" placeholder="AST- / SN..."></label>
      </div>
      <div id="ast-kpi-cards"></div>
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Register Aset Planning Division</h3>
            <div class="muted" style="font-size:12px">Kategori aset dikelola dinamis di <a href="#master" onclick="MasterView.tab='asset_categories'">Master Data &rarr; Kategori Aset</a>.</div>
          </div>
          <div class="btn-group">
            <a class="btn btn-secondary btn-sm" href="/api/assets/template.csv" target="_blank">Template CSV</a>
            <a class="btn btn-secondary btn-sm" id="ast-export-link" href="/api/assets/export.csv" target="_blank">Export CSV</a>
            ${canEdit ? `
              <button class="btn btn-secondary btn-sm" id="btn-ast-imp">Import Excel/CSV</button>
              <button class="btn btn-primary btn-sm" id="btn-ast-add">+ Daftarkan Aset</button>
            ` : ''}
          </div>
        </div>
        <div id="ast-table-wrap" class="table-wrap"><div class="muted">Memuat daftar aset...</div></div>
      </div>
    `;

    await App.renderLocationFilter(document.getElementById('ast-loc-filter'), this.filter, () => this.loadRegister(canEdit));
    document.getElementById('ast-cat').addEventListener('change', (e) => { this.catFilter = e.target.value; this.loadRegister(canEdit); });
    document.getElementById('ast-calib').addEventListener('change', (e) => { this.calibFilter = e.target.value; this.loadRegister(canEdit); });
    document.getElementById('ast-q').addEventListener('input', (e) => {
      this.query = e.target.value;
      clearTimeout(this._deb);
      this._deb = setTimeout(() => this.loadRegister(canEdit), 250);
    });
    const addBtn = document.getElementById('btn-ast-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openAssetModal(null, canEdit));
    const impBtn = document.getElementById('btn-ast-imp');
    if (impBtn) impBtn.addEventListener('click', () => this.openImportModal(canEdit));

    await this.loadRegister(canEdit);
  },

  async loadRegister(canEdit) {
    const qs = API.qs({
      ...this.filter, category_id: this.catFilter, condition: this.condFilter,
      calib_alert: this.calibFilter, q: this.query
    });
    const expLink = document.getElementById('ast-export-link');
    if (expLink) expLink.href = '/api/assets/export.csv' + qs;

    const data = await API.get('/api/assets' + qs);
    const t = data.totals;
    const items = data.items || [];

    document.getElementById('ast-kpi-cards').innerHTML = `
      <div class="grid grid-4" style="margin-bottom:16px">
        <div class="kpi-card primary">
          <div class="kpi-label">Total Aset Planning</div>
          <div class="kpi-value">${t.total_count}</div>
          <div class="kpi-sub">${t.active_count} aktif · ${t.maintenance_count} servis</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Nilai Perolehan</div>
          <div class="kpi-value" style="font-size:20px">${API.fmtRp(t.total_cost)}</div>
          <div class="kpi-sub">Nilai buku: ${API.fmtRp(t.total_book_value)}</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Kondisi Baik / Rusak</div>
          <div class="kpi-value">${t.good_count} / ${t.damaged_count}</div>
          <div class="kpi-sub">${t.disposed_count} dihapuskan</div>
        </div>
        <div class="kpi-card ${t.calib_overdue > 0 ? 'warn' : ''}">
          <div class="kpi-label">Alert Kalibrasi</div>
          <div class="kpi-value" style="color:${t.calib_overdue > 0 ? 'var(--red)' : 'inherit'}">${t.calib_overdue}</div>
          <div class="kpi-sub">Overdue · ${t.calib_due_soon} jatuh tempo &le;30h</div>
        </div>
      </div>
    `;

    const condBadge = (c) => ({ GOOD: 'badge-green', MINOR_DAMAGE: 'badge-amber', MAJOR_DAMAGE: 'badge-red', LOST: 'badge-red', DISPOSED: 'badge-gray' }[c] || 'badge-gray');
    const calBadge = (al, d) => {
      if (al === 'OVERDUE') return `<span class="badge badge-red">OVERDUE (${API.esc(d)})</span>`;
      if (al === 'DUE_SOON') return `<span class="badge badge-amber">DUE (${API.esc(d)})</span>`;
      if (al === 'OK') return `<span class="badge badge-green">${API.esc(d)}</span>`;
      if (al === 'UNSCHEDULED') return '<span class="badge badge-amber">Belum Dijadwalkan</span>';
      return '<span class="muted">—</span>';
    };

    const wrap = document.getElementById('ast-table-wrap');
    wrap.innerHTML = `<table>
      <thead>
        <tr>
          <th>Kode / Kategori</th><th>Nama Aset &amp; SN</th><th>Lokasi &amp; PIC</th>
          <th class="num">Perolehan / Buku</th><th>Kondisi / Status</th><th>Kalibrasi Berikut</th><th>Aksi</th>
        </tr>
      </thead>
      <tbody>
        ${items.map((a) => `
          <tr>
            <td>
              <div class="mono"><strong>${API.esc(a.asset_code)}</strong></div>
              <span class="badge badge-blue">${API.esc(a.category_name)}</span>
            </td>
            <td>
              <strong>${API.esc(a.name)}</strong>
              <div class="muted" style="font-size:11px">${API.esc(a.brand_model || '—')}${a.serial_no ? ' · SN: ' + API.esc(a.serial_no) : ''}${a.po_no ? ' · ' + API.esc(a.po_no) : ''}</div>
            </td>
            <td>
              <div>${API.esc(a.district || a.region || 'HQ')}</div>
              <div class="muted" style="font-size:11px">PIC: ${API.esc(a.pic_name || '—')}</div>
            </td>
            <td class="num">
              <div><strong>${API.fmtRp(a.acquisition_cost)}</strong></div>
              <div class="muted" style="font-size:11px">Buku: ${API.fmtRp(a.book_value)}</div>
            </td>
            <td>
              <span class="badge ${condBadge(a.condition)}">${API.esc(a.condition)}</span>
              <div class="muted" style="font-size:11px;margin-top:2px">${API.esc(a.status)}</div>
            </td>
            <td>${calBadge(a.calibration_alert, a.next_calibration_date)}</td>
            <td>
              <div class="btn-group">
                <button class="btn btn-secondary btn-sm" data-det-ast="${a.id}">Detail</button>
                ${canEdit ? `
                  <button class="btn btn-secondary btn-sm" data-log-ast="${a.id}">Log</button>
                  <button class="btn btn-secondary btn-sm" data-trf-ast="${a.id}">Mutasi</button>
                ` : ''}
              </div>
            </td>
          </tr>
        `).join('') || '<tr><td colspan="7" class="muted">Tidak ada aset pada filter ini.</td></tr>'}
      </tbody>
    </table>`;

    wrap.querySelectorAll('[data-det-ast]').forEach((b) => {
      b.addEventListener('click', () => this.openAssetDetail(Number(b.dataset.detAst), canEdit));
    });
    wrap.querySelectorAll('[data-log-ast]').forEach((b) => {
      b.addEventListener('click', () => {
        const a = items.find((x) => x.id === Number(b.dataset.logAst));
        this.openLogModal(a, () => this.loadRegister(canEdit));
      });
    });
    wrap.querySelectorAll('[data-trf-ast]').forEach((b) => {
      b.addEventListener('click', () => {
        const a = items.find((x) => x.id === Number(b.dataset.trfAst));
        this.openTransferModal(a, () => this.loadRegister(canEdit));
      });
    });
  },

  async openAssetDetail(id, canEdit) {
    const res = await API.get(`/api/assets/${id}`);
    const a = res.item;
    App.openModal(`Detail Aset ${a.asset_code}`, `
      <div class="btn-group" style="margin-bottom:10px">
        <span class="badge badge-blue">${API.esc(a.category_name)}</span>
        <span class="badge badge-green">${API.esc(a.condition)}</span>
        <span class="badge badge-gray">${API.esc(a.status)}</span>
      </div>
      <div class="grid grid-2" style="gap:10px;font-size:13px;margin-bottom:12px">
        <div><strong>Nama:</strong> ${API.esc(a.name)}<br><strong>Merek/Model:</strong> ${API.esc(a.brand_model || '—')}<br><strong>Serial No:</strong> <span class="mono">${API.esc(a.serial_no || '—')}</span></div>
        <div><strong>Lokasi:</strong> ${API.esc(a.district || a.region || 'HQ')}<br><strong>PIC:</strong> ${API.esc(a.pic_name || '—')}<br><strong>Perolehan:</strong> ${API.fmtRp(a.acquisition_cost)} (Buku: ${API.fmtRp(a.book_value)})</div>
      </div>
      <h4 style="margin:12px 0 6px;font-size:13px">Riwayat Kalibrasi, Maintenance &amp; Mutasi</h4>
      <div class="table-wrap"><table>
        <thead><tr><th>Tgl</th><th>Tipe</th><th>Vendor / PIC</th><th class="num">Biaya</th><th>Kalibrasi Berikut</th><th>Catatan</th></tr></thead>
        <tbody>
          ${(a.logs || []).map((l) => `
            <tr>
              <td class="mono">${API.esc(l.log_date)}</td>
              <td><span class="badge badge-blue">${API.esc(l.log_type)}</span></td>
              <td>${API.esc(l.vendor_or_pic || '—')}</td>
              <td class="num">${l.cost ? API.fmtRp(l.cost) : '—'}</td>
              <td class="mono">${API.esc(l.next_calibration_date || '—')}</td>
              <td class="muted" style="font-size:12px">${API.esc(l.notes || '—')}</td>
            </tr>
          `).join('') || '<tr><td colspan="6" class="muted">Belum ada catatan riwayat.</td></tr>'}
        </tbody>
      </table></div>
    `, `
      ${canEdit ? '<button class="btn btn-secondary" id="btn-ast-edit-open">Edit Aset</button>' : ''}
      <button class="btn btn-primary" onclick="App.closeModal()">Tutup</button>
    `, true);

    const editBtn = document.getElementById('btn-ast-edit-open');
    if (editBtn) {
      editBtn.addEventListener('click', () => {
        App.closeModal();
        this.openAssetModal(a, canEdit);
      });
    }
  },

  openAssetModal(a, canEdit, prefillPo = null) {
    const isEdit = !!a;
    const catOpts = this.categories.map((c) => `<option value="${c.id}" ${a && a.category_id === c.id ? 'selected' : ''}>${API.esc(c.name)} (${API.esc(c.code)})</option>`).join('');
    const ouOpts = '<option value="">— Pilih Unit —</option>' + this.orgUnits.map((u) => `<option value="${u.id}" ${(a?.org_unit_id || prefillPo?.org_unit_id) === u.id ? 'selected' : ''}>${API.esc(u.code)} — ${API.esc(u.name)}</option>`).join('');
    const locOpts = '<option value="">— HQ / Umum —</option>' + this.locations.map((l) => `<option value="${l.id}" ${(a?.location_id || prefillPo?.location_id) === l.id ? 'selected' : ''}>${API.esc(l.code)} — ${API.esc(l.district || l.region)}</option>`).join('');
    const empOpts = '<option value="">— Belum ada PIC —</option>' + this.employees.map((e) => `<option value="${e.id}" ${a && a.pic_employee_id === e.id ? 'selected' : ''}>${API.esc(e.emp_no)} — ${API.esc(e.full_name)}</option>`).join('');

    App.openModal(isEdit ? `Edit Aset ${a.asset_code}` : (prefillPo ? `Daftarkan Aset dari ${prefillPo.po_no}` : 'Daftarkan Aset Planning Baru'), `
      <form id="ast-form" class="form-grid">
        <label><span>Kode Aset (kosong = auto)</span><input name="asset_code" value="${API.esc(a?.asset_code || '')}" ${isEdit ? 'readonly' : ''} placeholder="Auto dari prefix kategori"></label>
        <label><span>Kategori Aset (Master)</span><select name="category_id" required>${catOpts}</select></label>
        <label class="full"><span>Nama Aset</span><input name="name" value="${API.esc(a?.name || prefillPo?.pr_title || '')}" required></label>
        <label><span>Merek / Model</span><input name="brand_model" value="${API.esc(a?.brand_model || '')}"></label>
        <label><span>Serial Number</span><input name="serial_no" value="${API.esc(a?.serial_no || '')}"></label>
        <label><span>Tanggal Perolehan</span><input name="acquisition_date" type="date" value="${API.esc(a?.acquisition_date || prefillPo?.received_date || new Date().toISOString().slice(0, 10))}"></label>
        <label><span>Nilai Perolehan (Rp)</span><input name="acquisition_cost" type="number" min="0" value="${a?.acquisition_cost ?? prefillPo?.received_amount ?? 0}"></label>
        <label><span>Umur Ekonomis (Tahun)</span><input name="useful_life_yr" type="number" min="1" value="${a?.useful_life_yr ?? 5}"></label>
        <label><span>Unit Organisasi</span><select name="org_unit_id">${ouOpts}</select></label>
        <label><span>Lokasi Penempatan</span><select name="location_id">${locOpts}</select></label>
        <label><span>PIC / Pemegang Aset</span><select name="pic_employee_id">${empOpts}</select></label>
        <label><span>Kondisi</span>
          <select name="condition">
            ${['GOOD', 'MINOR_DAMAGE', 'MAJOR_DAMAGE', 'LOST', 'DISPOSED'].map((c) => `<option value="${c}" ${(a?.condition || 'GOOD') === c ? 'selected' : ''}>${c}</option>`).join('')}
          </select>
        </label>
        <label><span>Status</span>
          <select name="status">
            ${['ACTIVE', 'IN_MAINTENANCE', 'IDLE', 'IN_TRANSFER', 'DISPOSED'].map((s) => `<option value="${s}" ${(a?.status || 'ACTIVE') === s ? 'selected' : ''}>${s}</option>`).join('')}
          </select>
        </label>
        <label><span>Kalibrasi Terakhir</span><input name="last_calibration_date" type="date" value="${API.esc(a?.last_calibration_date || '')}"></label>
        <label><span>Kalibrasi Berikutnya</span><input name="next_calibration_date" type="date" value="${API.esc(a?.next_calibration_date || '')}"></label>
        <label class="full"><span>Catatan</span><input name="notes" value="${API.esc(a?.notes || (prefillPo ? 'Sumber PO ' + prefillPo.po_no + ' (' + prefillPo.vendor_name + ')' : ''))}"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-ast-save">Simpan Aset</button>
    `, true);

    document.getElementById('btn-ast-save').addEventListener('click', async () => {
      const f = document.getElementById('ast-form');
      const payload = {
        asset_code: f.asset_code.value,
        category_id: Number(f.category_id.value),
        name: f.name.value,
        brand_model: f.brand_model.value,
        serial_no: f.serial_no.value,
        acquisition_date: f.acquisition_date.value,
        acquisition_cost: Number(f.acquisition_cost.value || 0),
        useful_life_yr: Number(f.useful_life_yr.value || 5),
        org_unit_id: f.org_unit_id.value ? Number(f.org_unit_id.value) : null,
        location_id: f.location_id.value ? Number(f.location_id.value) : null,
        pic_employee_id: f.pic_employee_id.value ? Number(f.pic_employee_id.value) : null,
        po_id: a?.po_id || prefillPo?.po_id || null,
        condition: f.condition.value,
        status: f.status.value,
        last_calibration_date: f.last_calibration_date.value,
        next_calibration_date: f.next_calibration_date.value,
        notes: f.notes.value
      };
      try {
        if (isEdit) await API.put(`/api/assets/${a.id}`, payload);
        else await API.post('/api/assets', payload);
        App.closeModal();
        API.toast('Data aset berhasil disimpan.');
        if (this.tab === 'pos') this.renderPendingPosTab(document.getElementById('ast-content'));
        else this.loadRegister(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openLogModal(a, onDone) {
    App.openModal(`Catat Kalibrasi / Maintenance — ${a.asset_code}`, `
      <form id="ast-log-form" class="form-grid">
        <label><span>Jenis Aktivitas</span>
          <select name="log_type">
            <option value="CALIBRATION">CALIBRATION (Kalibrasi Berkala)</option>
            <option value="MAINTENANCE">MAINTENANCE (Servis / Perbaikan)</option>
            <option value="AUDIT">AUDIT (Stock Opname / Cek Kondisi)</option>
            <option value="NOTE">NOTE (Catatan Umum)</option>
          </select>
        </label>
        <label><span>Tanggal</span><input name="log_date" type="date" value="${new Date().toISOString().slice(0, 10)}" required></label>
        <label><span>Vendor / Teknisi / Auditor</span><input name="vendor_or_pic" placeholder="PT. ... / Nama teknisi"></label>
        <label><span>Biaya (Rp)</span><input name="cost" type="number" min="0" value="0"></label>
        <label><span>Kondisi Setelah Aktivitas</span>
          <select name="condition_after">
            <option value="">— Tidak berubah —</option>
            ${['GOOD', 'MINOR_DAMAGE', 'MAJOR_DAMAGE'].map((c) => `<option value="${c}">${c}</option>`).join('')}
          </select>
        </label>
        <label><span>Jadwal Kalibrasi Berikut (kosong = auto)</span><input name="next_calibration_date" type="date"></label>
        <label class="full"><span>Catatan Hasil / Sertifikat</span><textarea name="notes" rows="2"></textarea></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-ast-log-save">Simpan Catatan</button>
    `);

    document.getElementById('btn-ast-log-save').addEventListener('click', async () => {
      const f = document.getElementById('ast-log-form');
      try {
        await API.post(`/api/assets/${a.id}/logs`, {
          log_type: f.log_type.value,
          log_date: f.log_date.value,
          vendor_or_pic: f.vendor_or_pic.value,
          cost: Number(f.cost.value || 0),
          condition_after: f.condition_after.value || null,
          next_calibration_date: f.next_calibration_date.value || null,
          notes: f.notes.value
        });
        App.closeModal();
        API.toast('Catatan kalibrasi/maintenance disimpan.');
        if (onDone) onDone();
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openTransferModal(a, onDone) {
    const locOpts = this.locations.map((l) => `<option value="${l.id}" ${a.location_id === l.id ? 'selected' : ''}>${API.esc(l.code)} — ${API.esc(l.district || l.region)}</option>`).join('');
    const empOpts = '<option value="">— Tanpa PIC —</option>' + this.employees.map((e) => `<option value="${e.id}" ${a.pic_employee_id === e.id ? 'selected' : ''}>${API.esc(e.emp_no)} — ${API.esc(e.full_name)}</option>`).join('');

    App.openModal(`Pengajuan Mutasi / Penghapusan — ${a.asset_code}`, `
      <div class="muted" style="font-size:12px;margin-bottom:10px">${API.esc(a.name)} · Lokasi saat ini: <strong>${API.esc(a.district || a.region || 'HQ')}</strong> · PIC: <strong>${API.esc(a.pic_name || '—')}</strong></div>
      <form id="ast-trf-form" class="form-grid">
        <label class="full"><span>Jenis Pengajuan</span>
          <select name="transfer_type">
            <option value="TRANSFER">TRANSFER (Mutasi Lokasi / Ganti PIC)</option>
            <option value="DISPOSAL">DISPOSAL (Penghapusan Aset Rusak Berat / Usang)</option>
            <option value="WRITE_OFF">WRITE_OFF (Hilang / Force Majeure)</option>
          </select>
        </label>
        <label><span>Lokasi Tujuan (untuk TRANSFER)</span><select name="to_location_id">${locOpts}</select></label>
        <label><span>PIC Baru (untuk TRANSFER)</span><select name="to_pic_id">${empOpts}</select></label>
        <label class="full"><span>Alasan / Berita Acara</span><textarea name="reason" rows="3" required placeholder="Jelaskan alasan mutasi atau penghapusan aset..."></textarea></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-ast-trf-save">Buat &amp; Ajukan Approval</button>
    `);

    document.getElementById('btn-ast-trf-save').addEventListener('click', async () => {
      const f = document.getElementById('ast-trf-form');
      if (!f.reason.value.trim()) return API.toast('Alasan wajib diisi.', 'error');
      try {
        const cr = await API.post('/api/assets/transfers', {
          asset_id: a.id,
          transfer_type: f.transfer_type.value,
          to_location_id: Number(f.to_location_id.value),
          to_pic_id: f.to_pic_id.value ? Number(f.to_pic_id.value) : null,
          reason: f.reason.value
        });
        await API.post(`/api/assets/transfers/${cr.item.id}/submit`, { comment: f.reason.value });
        App.closeModal();
        API.toast('Pengajuan mutasi aset diajukan ke Approval Workflow (ASSET_TRANSFER).');
        App.refreshApprovalBadge();
        if (onDone) onDone();
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  // --- TAB 2: KALIBRASI & MAINTENANCE ---
  async renderCalibTab(container) {
    const canEdit = App.can('manage_asset');
    const data = await API.get('/api/assets');
    const items = (data.items || []).filter((a) => a.requires_calibration || a.status === 'IN_MAINTENANCE' || a.condition !== 'GOOD');

    container.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Jadwal Kalibrasi &amp; Maintenance Perangkat Planning</h3>
            <div class="muted" style="font-size:12px">Menampilkan perangkat wajib kalibrasi (GPS, Drone, Sensor TMA, Alat Survei) serta aset dalam perbaikan/kerusakan.</div>
          </div>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Kode</th><th>Aset &amp; Kategori</th><th>Lokasi / PIC</th><th>Kondisi / Status</th><th>Kalibrasi Terakhir</th><th>Kalibrasi Berikut</th><th>Alert</th>${canEdit ? '<th></th>' : ''}</tr></thead>
          <tbody>
            ${items.map((a) => `
              <tr>
                <td class="mono">${API.esc(a.asset_code)}</td>
                <td><strong>${API.esc(a.name)}</strong><div class="muted" style="font-size:11px">${API.esc(a.category_name)}</div></td>
                <td>${API.esc(a.district || a.region || 'HQ')}<div class="muted" style="font-size:11px">${API.esc(a.pic_name || '—')}</div></td>
                <td><span class="badge ${a.condition === 'GOOD' ? 'badge-green' : 'badge-amber'}">${API.esc(a.condition)}</span> <span class="muted" style="font-size:11px">${API.esc(a.status)}</span></td>
                <td class="mono">${API.esc(a.last_calibration_date || '—')}</td>
                <td class="mono"><strong>${API.esc(a.next_calibration_date || '—')}</strong></td>
                <td><span class="badge ${a.calibration_alert === 'OVERDUE' ? 'badge-red' : (a.calibration_alert === 'DUE_SOON' ? 'badge-amber' : 'badge-green')}">${API.esc(a.calibration_alert)}</span></td>
                ${canEdit ? `<td><button class="btn btn-primary btn-sm" data-cal-log="${a.id}">Catat Kalibrasi</button></td>` : ''}
              </tr>
            `).join('') || '<tr><td colspan="8" class="muted">Semua aset dalam kondisi baik &amp; tidak ada jadwal kalibrasi.</td></tr>'}
          </tbody>
        </table></div>
      </div>
    `;
    container.querySelectorAll('[data-cal-log]').forEach((b) => {
      b.addEventListener('click', () => {
        const a = items.find((x) => x.id === Number(b.dataset.calLog));
        this.openLogModal(a, () => this.renderCalibTab(container));
      });
    });
  },

  // --- TAB 3: MUTASI & PENGHAPUSAN ---
  async renderTransfersTab(container) {
    const res = await API.get('/api/assets/transfers');
    const items = res.items || [];
    const stBadge = (s) => ({ DRAFT: 'badge-gray', IN_REVIEW: 'badge-amber', APPROVED: 'badge-green', REJECTED: 'badge-red' }[s] || 'badge-gray');

    container.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Riwayat Mutasi &amp; Penghapusan Aset (ASSET_TRANSFER)</h3>
            <div class="muted" style="font-size:12px">Saat disetujui Dept Head &amp; Finance, lokasi/PIC/status aset otomatis diperbarui.</div>
          </div>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>No Mutasi</th><th>Aset</th><th>Jenis</th><th>Dari &rarr; Tujuan</th><th>Alasan</th><th>Status</th></tr></thead>
          <tbody>
            ${items.map((t) => `
              <tr>
                <td class="mono"><strong>${API.esc(t.transfer_no)}</strong></td>
                <td><div class="mono" style="font-size:11px">${API.esc(t.asset_code)}</div><strong>${API.esc(t.asset_name)}</strong></td>
                <td><span class="badge ${t.transfer_type === 'TRANSFER' ? 'badge-blue' : 'badge-red'}">${API.esc(t.transfer_type)}</span></td>
                <td style="font-size:12px">
                  ${API.esc(t.from_district || t.from_region || 'HQ')} (${API.esc(t.from_pic_name || '-')})
                  ${t.transfer_type === 'TRANSFER' ? `<br>&rarr; <strong>${API.esc(t.to_district || t.to_region || 'HQ')}</strong> (${API.esc(t.to_pic_name || '-')})` : '<br>&rarr; <em>Dihapuskan</em>'}
                </td>
                <td class="muted" style="font-size:12px">${API.esc(t.reason)}</td>
                <td><span class="badge ${stBadge(t.status)}">${API.esc(t.status)}</span></td>
              </tr>
            `).join('') || '<tr><td colspan="6" class="muted">Belum ada pengajuan mutasi/penghapusan aset.</td></tr>'}
          </tbody>
        </table></div>
      </div>
    `;
  },

  // --- TAB 4: PO CAPEX SIAP DAFTAR ---
  async renderPendingPosTab(container) {
    const canEdit = App.can('manage_asset');
    const res = await API.get('/api/assets/pending-pos');
    const items = res.items || [];

    container.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Integrasi PO Capex (M7) &rarr; Register Aset (M8)</h3>
            <div class="muted" style="font-size:12px">Daftar PO Capex berstatus RECEIVED / CLOSED yang siap didaftarkan ke Register Aset dengan 1 klik.</div>
          </div>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>No PO / PR</th><th>Uraian &amp; Vendor</th><th>Lokasi</th><th class="num">Nilai Diterima</th><th>Aset Terdaftar</th>${canEdit ? '<th></th>' : ''}</tr></thead>
          <tbody>
            ${items.map((p) => `
              <tr>
                <td><div class="mono"><strong>${API.esc(p.po_no)}</strong></div><div class="muted mono" style="font-size:11px">${API.esc(p.pr_no)}</div></td>
                <td><strong>${API.esc(p.pr_title)}</strong><div class="muted" style="font-size:11px">${API.esc(p.vendor_name)} · Diterima ${API.esc(p.received_date || '-')}</div></td>
                <td>${API.esc(p.district || p.region || 'HQ')}</td>
                <td class="num"><strong>${API.fmtRp(p.received_amount || p.po_amount)}</strong></td>
                <td><span class="badge ${p.registered_count > 0 ? 'badge-green' : 'badge-amber'}">${p.registered_count} unit terdaftar</span></td>
                ${canEdit ? `<td><button class="btn btn-primary btn-sm" data-reg-po="${p.po_id}">+ Daftarkan Aset</button></td>` : ''}
              </tr>
            `).join('') || '<tr><td colspan="6" class="muted">Belum ada PO Capex yang diterima.</td></tr>'}
          </tbody>
        </table></div>
      </div>
    `;
    container.querySelectorAll('[data-reg-po]').forEach((b) => {
      b.addEventListener('click', () => {
        const po = items.find((x) => x.po_id === Number(b.dataset.regPo));
        this.openAssetModal(null, canEdit, po);
      });
    });
  },

  openImportModal(canEdit) {
    let lastPayload = null;
    App.openModal('Import Daftar Aset Existing (CSV / XLSX)', `
      <div class="form-stack">
        <div class="muted" style="font-size:12px">
          Kolom wajib: <code>name</code>, <code>category_code</code> (harus sesuai kode di Master Kategori Aset).
          Opsional: <code>asset_code</code> (kosong = auto-generate), <code>brand_model</code>, <code>serial_no</code>, <code>acquisition_date</code>, <code>acquisition_cost</code>, <code>org_unit_code</code>, <code>location_code</code>, <code>pic_emp_no</code>, <code>condition</code>, <code>status</code>, <code>last_calibration_date</code>, <code>next_calibration_date</code>.
        </div>
        <input type="file" id="ast-imp-file" accept=".csv,.xlsx">
        <div id="ast-imp-preview"></div>
      </div>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Tutup</button>
      <button class="btn btn-primary hidden" id="btn-ast-imp-commit">Konfirmasi &amp; Import</button>
    `, true);

    document.getElementById('ast-imp-file').addEventListener('change', async (e) => {
      const file = e.target.files[0];
      if (!file) return;
      const area = document.getElementById('ast-imp-preview');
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
        const prev = await API.post('/api/assets/import/preview', lastPayload);
        area.innerHTML = `
          <div class="btn-group" style="margin:10px 0">
            <span class="badge badge-blue">Total: ${prev.total_rows}</span>
            <span class="badge badge-green">Valid: ${prev.valid_count}</span>
            <span class="badge ${prev.error_count ? 'badge-red' : 'badge-gray'}">Error: ${prev.error_count}</span>
          </div>
          <div class="table-wrap" style="max-height:260px;overflow:auto"><table>
            <thead><tr><th>Baris</th><th>Kode</th><th>Nama Aset</th><th>Kategori</th><th>Lokasi</th><th class="num">Nilai</th><th>Aksi</th><th>Catatan</th></tr></thead>
            <tbody>${prev.preview.map((r) => `
              <tr>
                <td>${r.row}</td><td class="mono">${API.esc(r.asset_code || 'AUTO')}</td><td>${API.esc(r.name)}</td>
                <td class="mono">${API.esc(r.category_code)}</td><td class="mono">${API.esc(r.location_code || '-')}</td>
                <td class="num">${API.fmtRp(r.acquisition_cost)}</td>
                <td><span class="badge ${r.action === 'ERROR' ? 'badge-red' : (r.action === 'CREATE' ? 'badge-green' : 'badge-blue')}">${r.action}</span></td>
                <td class="muted" style="font-size:11px">${API.esc((r.errors || []).join('; '))}</td>
              </tr>`).join('')}
            </tbody>
          </table></div>
        `;
        document.getElementById('btn-ast-imp-commit').classList.toggle('hidden', prev.valid_count === 0);
      } catch (err) {
        area.innerHTML = `<div class="form-error">${API.esc(err.message)}</div>`;
      }
    });

    document.getElementById('btn-ast-imp-commit').addEventListener('click', async () => {
      if (!lastPayload) return;
      try {
        const res = await API.post('/api/assets/import/commit', lastPayload);
        App.closeModal();
        API.toast(`Import aset selesai: ${res.created} baru, ${res.updated} update, ${res.skipped} dilewati.`);
        this.loadRegister(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  }
};
