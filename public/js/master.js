/* Fase 0: Master Data (Lokasi 4-level, Grade Band 1-20, Matriks Limit Approval) */
window.MasterView = {
  tab: 'locations',

  async render(container) {
    container.innerHTML = `
      <div class="tabs">
        <button class="tab-btn ${this.tab === 'locations' ? 'active' : ''}" data-tab="locations">Lokasi 4-Level</button>
        <button class="tab-btn ${this.tab === 'grades' ? 'active' : ''}" data-tab="grades">Grade Band (1–20)</button>
        <button class="tab-btn ${this.tab === 'approval' ? 'active' : ''}" data-tab="approval">Matriks Limit Approval</button>
        <button class="tab-btn ${this.tab === 'asset_categories' ? 'active' : ''}" data-tab="asset_categories">Kategori Aset</button>
      </div>
      <div id="master-body"></div>
    `;
    container.querySelectorAll('.tab-btn').forEach((btn) => {
      btn.addEventListener('click', () => { this.tab = btn.dataset.tab; this.render(container); });
    });

    const body = document.getElementById('master-body');
    const canEdit = App.can('manage_master');
    if (this.tab === 'locations') await this.renderLocations(body, canEdit);
    else if (this.tab === 'grades') await this.renderGrades(body, canEdit);
    else if (this.tab === 'asset_categories') await this.renderAssetCategories(body, canEdit);
    else await this.renderApproval(body, canEdit);
  },

  locFilter: { region: '', mitra: '', company: '', q: '' },

  async renderLocations(body, canEdit) {
    const res = await API.get('/api/locations');
    const allItems = res.items || [];
    const nonHq = allItems.filter((l) => !l.is_hq);
    const statRegions = new Set(nonHq.map((l) => l.region)).size;
    const statMitras = new Set(nonHq.map((l) => l.mitra)).size;
    const statCompanies = new Set(nonHq.map((l) => l.company).filter((v) => v && v !== '-')).size;
    const statDistricts = new Set(nonHq.map((l) => l.district).filter((v) => v && v !== '-')).size;

    const regions = [...new Set(allItems.map((l) => l.region))];
    const rFiltered = this.locFilter.region ? allItems.filter((l) => l.region === this.locFilter.region) : allItems;
    const mitras = [...new Set(rFiltered.map((l) => l.mitra))];
    if (this.locFilter.mitra && !mitras.includes(this.locFilter.mitra)) this.locFilter.mitra = '';
    const mFiltered = this.locFilter.mitra ? rFiltered.filter((l) => l.mitra === this.locFilter.mitra) : rFiltered;
    const companies = [...new Set(mFiltered.map((l) => l.company).filter((v) => v && v !== '-'))];
    if (this.locFilter.company && !companies.includes(this.locFilter.company)) this.locFilter.company = '';
    const cFiltered = this.locFilter.company ? mFiltered.filter((l) => l.company === this.locFilter.company) : mFiltered;
    const q = (this.locFilter.q || '').trim().toLowerCase();
    const items = q
      ? cFiltered.filter((l) =>
          [l.code, l.region, l.mitra, l.company, l.district].some((v) => (v || '').toLowerCase().includes(q))
        )
      : cFiltered;

    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Master Lokasi IOP (Region → Mitra → Company → District)</h3>
            <div class="muted" style="font-size:12px;margin-top:4px">
              Sinkron dengan IOP: <strong>${statRegions}</strong> Region · <strong>${statMitras}</strong> Mitra · <strong>${statCompanies}</strong> Company · <strong>${statDistricts}</strong> Distrik (+ HQ) · Menampilkan <strong>${items.length}</strong> dari ${allItems.length} baris
            </div>
          </div>
          ${canEdit ? '<button class="btn btn-primary btn-sm" id="btn-loc-add">+ Tambah Lokasi</button>' : ''}
        </div>
        <div class="form-grid" style="margin-bottom:12px;grid-template-columns:repeat(4,minmax(140px,1fr))">
          <label><span>Region</span>
            <select id="loc-f-region">
              <option value="">Semua Region</option>
              ${regions.map((r) => `<option value="${API.esc(r)}" ${this.locFilter.region === r ? 'selected' : ''}>${API.esc(r)}</option>`).join('')}
            </select>
          </label>
          <label><span>Mitra</span>
            <select id="loc-f-mitra">
              <option value="">Semua Mitra</option>
              ${mitras.map((m) => `<option value="${API.esc(m)}" ${this.locFilter.mitra === m ? 'selected' : ''}>${API.esc(m)}</option>`).join('')}
            </select>
          </label>
          <label><span>Company</span>
            <select id="loc-f-company">
              <option value="">Semua Company</option>
              ${companies.map((c) => `<option value="${API.esc(c)}" ${this.locFilter.company === c ? 'selected' : ''}>${API.esc(c)}</option>`).join('')}
            </select>
          </label>
          <label><span>Cari Kode / Company / Distrik</span>
            <input id="loc-f-q" type="search" value="${API.esc(this.locFilter.q)}" placeholder="Ketik kata kunci...">
          </label>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Kode</th><th>Region</th><th>Mitra</th><th>Company</th><th>District</th><th>Tipe</th>${canEdit ? '<th></th>' : ''}</tr></thead>
          <tbody>${items.map((l) => `
            <tr>
              <td class="mono">${API.esc(l.code)}</td>
              <td>${API.esc(l.region)}</td>
              <td>${API.esc(l.mitra)}</td>
              <td>${API.esc(l.company)}</td>
              <td><strong>${API.esc(l.district)}</strong></td>
              <td>${l.is_hq ? '<span class="badge badge-green">HQ</span>' : '<span class="badge badge-gray">Site</span>'}</td>
              ${canEdit ? `<td><button class="btn btn-secondary btn-sm" data-edit-loc="${l.id}">Edit</button></td>` : ''}
            </tr>`).join('')}
          </tbody>
        </table></div>
      </div>
    `;
    document.getElementById('loc-f-region').addEventListener('change', (e) => {
      this.locFilter.region = e.target.value;
      this.locFilter.mitra = '';
      this.locFilter.company = '';
      this.renderLocations(body, canEdit);
    });
    document.getElementById('loc-f-mitra').addEventListener('change', (e) => {
      this.locFilter.mitra = e.target.value;
      this.locFilter.company = '';
      this.renderLocations(body, canEdit);
    });
    document.getElementById('loc-f-company').addEventListener('change', (e) => {
      this.locFilter.company = e.target.value;
      this.renderLocations(body, canEdit);
    });
    const qInput = document.getElementById('loc-f-q');
    qInput.addEventListener('input', (e) => {
      this.locFilter.q = e.target.value;
      this.renderLocations(body, canEdit);
      const next = document.getElementById('loc-f-q');
      if (next) { next.focus(); next.setSelectionRange(next.value.length, next.value.length); }
    });
    const addBtn = document.getElementById('btn-loc-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openLocationModal(null, body, canEdit));
    body.querySelectorAll('[data-edit-loc]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const l = allItems.find((x) => x.id === Number(btn.dataset.editLoc));
        this.openLocationModal(l, body, canEdit);
      });
    });
  },

  openLocationModal(l, body, canEdit) {
    const isEdit = !!l;
    App.openModal(isEdit ? `Edit Lokasi ${l.code}` : 'Tambah Lokasi', `
      <form id="loc-form" class="form-grid">
        <label><span>Kode</span><input name="code" value="${API.esc(l?.code || '')}" required placeholder="PLG-SIMPANG_TIGA"></label>
        <label><span>Region</span><input name="region" value="${API.esc(l?.region || '')}" required placeholder="Palembang"></label>
        <label><span>Mitra</span><input name="mitra" value="${API.esc(l?.mitra || '')}" required placeholder="Rimba"></label>
        <label><span>Company</span><input name="company" value="${API.esc(l?.company || '')}" required placeholder="PT. Bumi Mekar Hijau"></label>
        <label class="full"><span>District</span><input name="district" value="${API.esc(l?.district || '')}" required placeholder="D.SIMPANG_TIGA"></label>
        <label style="flex-direction:row;align-items:center;gap:8px"><input name="is_hq" type="checkbox" ${l?.is_hq ? 'checked' : ''}> Lokasi HQ</label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-loc-save">Simpan</button>
    `);
    document.getElementById('btn-loc-save').addEventListener('click', async () => {
      const f = document.getElementById('loc-form');
      const payload = {
        code: f.code.value, region: f.region.value, mitra: f.mitra.value,
        company: f.company.value, district: f.district.value, is_hq: f.is_hq.checked
      };
      try {
        if (isEdit) await API.put(`/api/locations/${l.id}`, payload);
        else await API.post('/api/locations', payload);
        App.closeModal();
        API.toast('Lokasi disimpan.');
        this.renderLocations(body, canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  async renderGrades(body, canEdit) {
    const res = await API.get('/api/grade-bands');
    const items = res.items || [];
    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <h3 class="card-title">Master Grade Band (1–20) per Level Posisi</h3>
          <span class="muted" style="font-size:12px">Digunakan sebagai default saat membuat posisi baru.</span>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Level Posisi</th><th>Label</th><th>Grade Min</th><th>Grade Max</th><th>Catatan</th>${canEdit ? '<th></th>' : ''}</tr></thead>
          <tbody>${items.map((g) => `
            <tr>
              <td class="mono"><span class="badge badge-blue">${API.esc(g.position_level)}</span></td>
              <td><strong>${API.esc(g.label)}</strong></td>
              <td>${canEdit ? `<input type="number" min="1" max="20" value="${g.grade_min}" data-gb-min="${g.id}" style="width:70px">` : g.grade_min}</td>
              <td>${canEdit ? `<input type="number" min="1" max="20" value="${g.grade_max}" data-gb-max="${g.id}" style="width:70px">` : g.grade_max}</td>
              <td class="muted">${API.esc(g.notes || '')}</td>
              ${canEdit ? `<td><button class="btn btn-primary btn-sm" data-save-gb="${g.id}">Simpan</button></td>` : ''}
            </tr>`).join('')}
          </tbody>
        </table></div>
      </div>
    `;
    body.querySelectorAll('[data-save-gb]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        const id = Number(btn.dataset.saveGb);
        const gmin = Number(body.querySelector(`[data-gb-min="${id}"]`).value);
        const gmax = Number(body.querySelector(`[data-gb-max="${id}"]`).value);
        try {
          await API.put(`/api/grade-bands/${id}`, { grade_min: gmin, grade_max: gmax });
          API.toast('Grade band diperbarui.');
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });
  },

  async renderApproval(body, canEdit) {
    const res = await API.get('/api/approval-limits');
    const items = res.items || [];
    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Master Matriks Limit Approval</h3>
            <div class="muted" style="font-size:12px">Dapat diubah kapan saja; otomatis menjadi acuan Workflow Engine di Fase 2+.</div>
          </div>
          ${canEdit ? '<button class="btn btn-primary btn-sm" id="btn-ap-add">+ Tambah Aturan</button>' : ''}
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Jenis Dokumen</th><th class="num">Tier</th><th class="num">Nilai Min</th><th class="num">Nilai Max</th><th>Approver Level</th><th>Role Pendukung</th><th class="num">SLA (Jam)</th><th>Justifikasi?</th>${canEdit ? '<th></th>' : ''}</tr></thead>
          <tbody>${items.map((a) => `
            <tr>
              <td><strong>${API.esc(a.doc_label)}</strong><div class="mono muted" style="font-size:11px">${API.esc(a.doc_type)}</div></td>
              <td class="num">${a.tier_order}</td>
              <td class="num mono">${API.fmtRp(a.min_amount)}</td>
              <td class="num mono">${API.fmtRp(a.max_amount)}</td>
              <td><span class="badge badge-green">${API.esc(a.required_level)}</span></td>
              <td class="muted">${API.esc(a.secondary_role || '—')}</td>
              <td class="num">${a.sla_hours}j</td>
              <td>${a.requires_special_justification ? '<span class="badge badge-amber">Wajib</span>' : '—'}</td>
              ${canEdit ? `<td class="btn-group"><button class="btn btn-secondary btn-sm" data-edit-ap="${a.id}">Edit</button><button class="btn btn-danger btn-sm" data-del-ap="${a.id}">Hapus</button></td>` : ''}
            </tr>`).join('')}
          </tbody>
        </table></div>
      </div>
    `;
    const addBtn = document.getElementById('btn-ap-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openApprovalModal(null, body, canEdit));
    body.querySelectorAll('[data-edit-ap]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const a = items.find((x) => x.id === Number(btn.dataset.editAp));
        this.openApprovalModal(a, body, canEdit);
      });
    });
    body.querySelectorAll('[data-del-ap]').forEach((btn) => {
      btn.addEventListener('click', async () => {
        if (!confirm('Hapus aturan limit approval ini?')) return;
        try {
          await API.del(`/api/approval-limits/${btn.dataset.delAp}`);
          API.toast('Aturan dihapus.');
          this.renderApproval(body, canEdit);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });
  },

  openApprovalModal(a, body, canEdit) {
    const isEdit = !!a;
    const levels = ['SECTION_HEAD', 'SUB_DEPT_HEAD', 'DEPT_HEAD', 'DIVISION_HEAD'];
    App.openModal(isEdit ? `Edit Limit Approval (${a.doc_type})` : 'Tambah Aturan Limit Approval', `
      <form id="ap-form" class="form-grid">
        <label><span>Doc Type</span><input name="doc_type" value="${API.esc(a?.doc_type || 'PR_BUDGETED')}" required></label>
        <label><span>Label Dokumen</span><input name="doc_label" value="${API.esc(a?.doc_label || '')}" required placeholder="PR Sesuai Budget"></label>
        <label><span>Tier Order</span><input name="tier_order" type="number" min="1" value="${a?.tier_order ?? 1}"></label>
        <label><span>Approver Level</span><select name="required_level">${levels.map((l) => `<option ${a?.required_level === l ? 'selected' : ''}>${l}</option>`).join('')}</select></label>
        <label><span>Nilai Minimum (Rp)</span><input name="min_amount" type="number" min="0" value="${a?.min_amount ?? 0}"></label>
        <label><span>Nilai Maksimum (Rp, kosong = ∞)</span><input name="max_amount" type="number" min="0" value="${a?.max_amount ?? ''}"></label>
        <label><span>Role Pendukung (opsional)</span><input name="secondary_role" value="${API.esc(a?.secondary_role || '')}" placeholder="finance / procurement / hr_admin"></label>
        <label><span>SLA (Jam)</span><input name="sla_hours" type="number" min="1" value="${a?.sla_hours ?? 48}"></label>
        <label class="full" style="flex-direction:row;align-items:center;gap:8px"><input name="requires_special_justification" type="checkbox" ${a?.requires_special_justification ? 'checked' : ''}> Wajib justifikasi khusus</label>
        <label class="full"><span>Catatan</span><textarea name="notes">${API.esc(a?.notes || '')}</textarea></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-ap-save">Simpan</button>
    `);
    document.getElementById('btn-ap-save').addEventListener('click', async () => {
      const f = document.getElementById('ap-form');
      const payload = {
        doc_type: f.doc_type.value, doc_label: f.doc_label.value,
        tier_order: Number(f.tier_order.value || 1), required_level: f.required_level.value,
        min_amount: Number(f.min_amount.value || 0),
        max_amount: f.max_amount.value === '' ? null : Number(f.max_amount.value),
        secondary_role: f.secondary_role.value, sla_hours: Number(f.sla_hours.value || 48),
        requires_special_justification: f.requires_special_justification.checked,
        notes: f.notes.value
      };
      try {
        if (isEdit) await API.put(`/api/approval-limits/${a.id}`, payload);
        else await API.post('/api/approval-limits', payload);
        App.closeModal();
        API.toast('Matriks limit approval disimpan.');
        this.renderApproval(body, canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  async renderAssetCategories(body, canEdit) {
    const res = await API.get('/api/asset-categories?include_inactive=1');
    const items = res.items || [];
    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Master Kategori Aset Planning (Dinamis)</h3>
            <div class="muted" style="font-size:12px">Kelola kategori aset, prefix kode otomatis, umur ekonomis default, dan interval kalibrasi berkala.</div>
          </div>
          ${canEdit ? '<button class="btn btn-primary btn-sm" id="btn-ac-add">+ Tambah Kategori</button>' : ''}
        </div>
        <div class="table-wrap"><table>
          <thead>
            <tr>
              <th>Kode</th><th>Nama Kategori</th><th>Prefix</th><th class="num">Umur (Thn)</th>
              <th>Wajib Kalibrasi</th><th class="num">Interval (Bln)</th><th class="num">Jml Aset</th><th>Status</th>${canEdit ? '<th></th>' : ''}
            </tr>
          </thead>
          <tbody>
            ${items.map((c) => `
              <tr>
                <td class="mono"><strong>${API.esc(c.code)}</strong></td>
                <td><strong>${API.esc(c.name)}</strong><div class="muted" style="font-size:11px">${API.esc(c.notes || '')}</div></td>
                <td class="mono">${API.esc(c.code_prefix)}</td>
                <td class="num">${c.default_useful_life_yr}</td>
                <td>${c.requires_calibration ? '<span class="badge badge-amber">Ya</span>' : '<span class="badge badge-gray">Tidak</span>'}</td>
                <td class="num">${c.requires_calibration ? c.default_calibration_months : '—'}</td>
                <td class="num">${c.asset_count || 0}</td>
                <td><span class="badge ${c.is_active ? 'badge-green' : 'badge-gray'}">${c.is_active ? 'AKTIF' : 'NONAKTIF'}</span></td>
                ${canEdit ? `<td><button class="btn btn-secondary btn-sm" data-edit-ac="${c.id}">Edit</button></td>` : ''}
              </tr>
            `).join('')}
          </tbody>
        </table></div>
      </div>
    `;
    const addBtn = document.getElementById('btn-ac-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openAssetCategoryModal(null, body, canEdit));
    body.querySelectorAll('[data-edit-ac]').forEach((b) => {
      b.addEventListener('click', () => {
        const c = items.find((x) => x.id === Number(b.dataset.editAc));
        this.openAssetCategoryModal(c, body, canEdit);
      });
    });
  },

  openAssetCategoryModal(c, body, canEdit) {
    const isEdit = !!c;
    App.openModal(isEdit ? `Edit Kategori ${c.code}` : 'Tambah Kategori Aset Baru', `
      <form id="ac-form" class="form-grid">
        <label><span>Kode Kategori (unik)</span><input name="code" value="${API.esc(c?.code || '')}" required placeholder="RADAR_SOIL"></label>
        <label><span>Prefix Kode Aset (3 huruf)</span><input name="code_prefix" value="${API.esc(c?.code_prefix || '')}" required placeholder="RDR"></label>
        <label class="full"><span>Nama Kategori Aset</span><input name="name" value="${API.esc(c?.name || '')}" required placeholder="Ground Penetrating Radar / Alat Tanah"></label>
        <label><span>Umur Ekonomis Default (Thn)</span><input name="default_useful_life_yr" type="number" min="1" value="${c?.default_useful_life_yr ?? 5}"></label>
        <label><span>Urutan Tampil</span><input name="sort_order" type="number" value="${c?.sort_order ?? 50}"></label>
        <label><span><input type="checkbox" name="requires_calibration" ${c?.requires_calibration ? 'checked' : ''} style="width:auto"> Wajib Kalibrasi Berkala</span>
          <input name="default_calibration_months" type="number" min="1" value="${c?.default_calibration_months ?? 12}" placeholder="Interval bulan">
        </label>
        ${isEdit ? `<label><span>Status</span><select name="is_active"><option value="1" ${c.is_active ? 'selected' : ''}>AKTIF</option><option value="0" ${!c.is_active ? 'selected' : ''}>NONAKTIF</option></select></label>` : '<div></div>'}
        <label class="full"><span>Catatan</span><textarea name="notes" rows="2">${API.esc(c?.notes || '')}</textarea></label>
      </form>
    `, `
      ${isEdit && (c.asset_count || 0) === 0 ? '<button class="btn btn-danger" id="btn-ac-del" style="margin-right:auto">Hapus</button>' : ''}
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-ac-save">Simpan Kategori</button>
    `);

    const delBtn = document.getElementById('btn-ac-del');
    if (delBtn) {
      delBtn.addEventListener('click', async () => {
        if (!confirm(`Hapus kategori ${c.code}?`)) return;
        try {
          await API.del(`/api/asset-categories/${c.id}`);
          App.closeModal();
          API.toast('Kategori aset dihapus.');
          this.renderAssetCategories(body, canEdit);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    }

    document.getElementById('btn-ac-save').addEventListener('click', async () => {
      const f = document.getElementById('ac-form');
      const payload = {
        code: f.code.value,
        name: f.name.value,
        code_prefix: f.code_prefix.value,
        default_useful_life_yr: Number(f.default_useful_life_yr.value || 5),
        requires_calibration: f.requires_calibration.checked,
        default_calibration_months: Number(f.default_calibration_months.value || 12),
        sort_order: Number(f.sort_order.value || 50),
        notes: f.notes.value
      };
      if (isEdit && f.is_active) payload.is_active = f.is_active.value === '1';
      try {
        if (isEdit) await API.put(`/api/asset-categories/${c.id}`, payload);
        else await API.post('/api/asset-categories', payload);
        App.closeModal();
        API.toast('Kategori aset disimpan.');
        this.renderAssetCategories(body, canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  }
};
