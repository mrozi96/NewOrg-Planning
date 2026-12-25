/* M2: Struktur Organisasi, Posisi & OChart Interaktif */
window.OrgView = {
  tab: 'ochart',
  zoom: 1,
  collapsed: new Set(),
  collapsedInitialized: false,
  searchQuery: '',
  posFilter: '',
  unitFilter: '',
  orgUnits: [],
  positions: [],
  locations: [],
  gradeBands: [],

  async render(container) {
    const [ouRes, posRes, locRes, gbRes] = await Promise.all([
      API.get('/api/org-units'),
      API.get('/api/positions'),
      API.get('/api/locations'),
      API.get('/api/grade-bands')
    ]);
    this.orgUnits = ouRes.items || [];
    this.positions = posRes.items || [];
    this.locations = locRes.items || [];
    this.gradeBands = gbRes.items || [];

    if (!this.collapsedInitialized) {
      this.positions
        .filter((p) => p.position_level === 'SUB_DEPT_HEAD' || p.position_level === 'SECTION_HEAD')
        .forEach((p) => this.collapsed.add(p.id));
      this.collapsedInitialized = true;
    }

    const canEdit = App.can('manage_org');
    container.innerHTML = `
      <div class="tabs">
        <button class="tab-btn ${this.tab === 'ochart' ? 'active' : ''}" data-tab="ochart">OChart Interaktif</button>
        <button class="tab-btn ${this.tab === 'positions' ? 'active' : ''}" data-tab="positions">Daftar Posisi (${this.positions.length})</button>
        <button class="tab-btn ${this.tab === 'units' ? 'active' : ''}" data-tab="units">Unit Organisasi (${this.orgUnits.length})</button>
      </div>
      <div id="org-tab-body"></div>
    `;
    container.querySelectorAll('.tab-btn').forEach((btn) => {
      btn.addEventListener('click', () => { this.tab = btn.dataset.tab; this.render(container); });
    });

    const body = document.getElementById('org-tab-body');
    if (this.tab === 'ochart') await this.renderOChart(body, container, canEdit);
    else if (this.tab === 'positions') this.renderPositions(body, container, canEdit);
    else this.renderUnits(body, container, canEdit);
  },

  async renderOChart(body, rootContainer, canEdit) {
    const res = await API.get('/api/positions/tree');
    const roots = res.roots || [];

    body.innerHTML = `
      <div class="ochart-toolbar">
        <div class="btn-group">
          <input id="oc-search" type="search" placeholder="Cari posisi / nama / unit..." value="${API.esc(this.searchQuery)}" style="min-width:240px">
          <button class="btn btn-secondary btn-sm" id="oc-expand-all">Expand Semua</button>
          <button class="btn btn-secondary btn-sm" id="oc-collapse-region">Ringkas Region</button>
          <button class="btn btn-secondary btn-sm" id="oc-collapse-l2">Ringkas Dept</button>
        </div>
        <div class="btn-group">
          <button class="btn btn-secondary btn-sm" id="oc-zoom-out">&minus;</button>
          <span class="mono" id="oc-zoom-lbl">${Math.round(this.zoom * 100)}%</span>
          <button class="btn btn-secondary btn-sm" id="oc-zoom-in">+</button>
          <button class="btn btn-secondary btn-sm" id="oc-zoom-reset">Reset</button>
          ${canEdit ? `<button class="btn btn-primary btn-sm" id="oc-add-pos">+ Posisi</button>` : ''}
        </div>
      </div>
      <div class="ochart-viewport">
        <div id="oc-canvas" class="ochart-canvas" style="transform:scale(${this.zoom})">
          <ul class="tree">${roots.map((r) => this.renderNode(r)).join('')}</ul>
        </div>
      </div>
      <div class="muted" style="font-size:12px;margin-top:8px">Klik kartu posisi untuk membuka detail pemegang, bawahan langsung, dan ringkasan manning subtree.</div>
    `;

    const bindCanvas = () => {
      body.querySelectorAll('.oc-node').forEach((el) => {
        el.addEventListener('click', (e) => {
          if (e.target.classList.contains('oc-toggle')) return;
          this.openPositionDrawer(Number(el.dataset.id), rootContainer, canEdit);
        });
      });
      body.querySelectorAll('.oc-toggle').forEach((btn) => {
        btn.addEventListener('click', (e) => {
          e.stopPropagation();
          const id = Number(btn.dataset.id);
          if (this.collapsed.has(id)) this.collapsed.delete(id);
          else this.collapsed.add(id);
          this.renderOChart(body, rootContainer, canEdit);
        });
      });
    };
    bindCanvas();

    document.getElementById('oc-search').addEventListener('input', (e) => {
      this.searchQuery = e.target.value;
      document.getElementById('oc-canvas').innerHTML = `<ul class="tree">${roots.map((r) => this.renderNode(r)).join('')}</ul>`;
      bindCanvas();
    });
    document.getElementById('oc-expand-all').addEventListener('click', () => {
      this.collapsed.clear();
      this.renderOChart(body, rootContainer, canEdit);
    });
    document.getElementById('oc-collapse-region').addEventListener('click', () => {
      this.collapsed.clear();
      this.positions
        .filter((p) => p.position_level === 'SUB_DEPT_HEAD' || p.position_level === 'SECTION_HEAD')
        .forEach((p) => this.collapsed.add(p.id));
      this.renderOChart(body, rootContainer, canEdit);
    });
    document.getElementById('oc-collapse-l2').addEventListener('click', () => {
      this.collapsed.clear();
      this.positions.filter((p) => p.position_level === 'DEPT_HEAD').forEach((p) => this.collapsed.add(p.id));
      this.renderOChart(body, rootContainer, canEdit);
    });
    const setZoom = (z) => {
      this.zoom = Math.max(0.45, Math.min(1.5, Number(z.toFixed(2))));
      document.getElementById('oc-canvas').style.transform = `scale(${this.zoom})`;
      document.getElementById('oc-zoom-lbl').textContent = `${Math.round(this.zoom * 100)}%`;
    };
    document.getElementById('oc-zoom-in').addEventListener('click', () => setZoom(this.zoom + 0.1));
    document.getElementById('oc-zoom-out').addEventListener('click', () => setZoom(this.zoom - 0.1));
    document.getElementById('oc-zoom-reset').addEventListener('click', () => setZoom(1));
    const addBtn = document.getElementById('oc-add-pos');
    if (addBtn) addBtn.addEventListener('click', () => this.openPositionModal(null, rootContainer));
  },

  renderNode(node) {
    const q = this.searchQuery.trim().toLowerCase();
    const match = q && (
      String(node.title).toLowerCase().includes(q) ||
      String(node.code).toLowerCase().includes(q) ||
      String(node.org_unit_name || '').toLowerCase().includes(q) ||
      String(node.incumbents || '').toLowerCase().includes(q)
    );
    const hasChildren = node.children && node.children.length > 0;
    const isCollapsed = this.collapsed.has(node.id);
    const std = Number(node.standard_hc || 0);
    const act = Number(node.actual_hc || 0);
    const hcBadge = act < std ? 'badge-amber' : (act > std ? 'badge-blue' : 'badge-green');
    return `
      <li>
        <div class="oc-node lvl-${API.esc(node.position_level)} ${match ? 'highlight' : ''}" data-id="${node.id}">
          <div class="oc-lvl">${API.esc(node.position_level.replace(/_/g, ' '))} · G${node.grade_min}-${node.grade_max}</div>
          <div class="oc-title">${API.esc(node.title)}</div>
          <div class="oc-unit">${API.esc(node.org_unit_short || node.org_unit_name)}${node.is_hq ? ' · HQ' : (node.district ? ' · ' + API.esc(node.district) : '')}</div>
          <div class="oc-foot">
            <span class="muted" style="max-width:118px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${API.esc(node.incumbents || 'Vacant')}</span>
            <span class="badge ${hcBadge}">${act}/${std}</span>
          </div>
          ${hasChildren ? `<button class="oc-toggle" data-id="${node.id}" title="${isCollapsed ? 'Expand' : 'Collapse'}">${isCollapsed ? '+' : '−'}</button>` : ''}
        </div>
        ${hasChildren && !isCollapsed ? `<ul>${node.children.map((c) => this.renderNode(c)).join('')}</ul>` : ''}
      </li>
    `;
  },

  async openPositionDrawer(id, rootContainer, canEdit) {
    const res = await API.get(`/api/positions/${id}`);
    const p = res.position;
    const stats = res.subtree_stats || {};
    const holders = (res.holders || []).map((h) => `
      <div style="background:var(--surface-alt);border:1px solid var(--border);border-radius:8px;padding:10px;margin-bottom:8px">
        <div style="display:flex;justify-content:space-between;align-items:center">
          <strong>${API.esc(h.full_name)}</strong>
          <span class="badge badge-green">G${API.esc(h.grade || '-')}</span>
        </div>
        <div class="muted" style="font-size:12px">${API.esc(h.emp_no)} · ${API.esc(h.employment_status)} · ${API.esc(h.assignment_type)}</div>
        <div class="muted" style="font-size:12px">${API.esc(h.education || '-')} ${API.esc(h.major || '')} · Join: ${API.esc(h.join_date || '-')}</div>
      </div>
    `).join('') || '<div class="muted">Saat ini posisi kosong (Vacant).</div>';

    const reports = (res.direct_reports || []).map((r) => `
      <div style="display:flex;justify-content:space-between;padding:6px 0;border-bottom:1px solid var(--border);font-size:12px">
        <span><strong>${API.esc(r.title)}</strong> <span class="muted">(${API.esc(r.org_unit_name)})</span></span>
        <span class="badge ${r.actual_hc < r.standard_hc ? 'badge-amber' : 'badge-green'}">${r.actual_hc}/${r.standard_hc}</span>
      </div>
    `).join('') || '<div class="muted" style="font-size:12px">Tidak ada bawahan langsung.</div>';

    App.openDrawer(p.title, `
      <div style="margin-bottom:12px">
        <span class="badge badge-blue">${API.esc(p.position_level)}</span>
        <span class="badge badge-gray">${API.esc(p.code)}</span>
        ${p.is_critical ? '<span class="badge badge-red">Critical</span>' : ''}
      </div>
      <dl class="kv">
        <dt>Unit</dt><dd>${API.esc(p.org_unit_name)}</dd>
        <dt>Grade Range</dt><dd>Grade ${p.grade_min} – ${p.grade_max}</dd>
        <dt>Melapor Ke</dt><dd>${API.esc(p.reports_to_title || 'Top / Root')}</dd>
        <dt>Lokasi</dt><dd>${API.esc([p.region, p.mitra, p.company, p.district].filter(Boolean).join(' / ') || '-')}</dd>
        <dt>Standard HC</dt><dd>${p.standard_hc}</dd>
        <dt>Subtree Total</dt><dd>${stats.total_positions || 1} posisi · ${stats.total_actual_hc || 0}/${stats.total_standard_hc || 0} HC</dd>
      </dl>
      ${canEdit ? `<div class="btn-group" style="margin-bottom:16px">
        <button class="btn btn-primary btn-sm" id="dr-edit-pos">Edit Posisi</button>
        <button class="btn btn-danger btn-sm" id="dr-del-pos">Nonaktifkan</button>
      </div>` : ''}
      <h4 style="margin:14px 0 8px">Pemegang Posisi Saat Ini (${(res.holders || []).length})</h4>
      ${holders}
      <h4 style="margin:16px 0 8px">Bawahan Langsung (${(res.direct_reports || []).length})</h4>
      ${reports}
    `);

    const editBtn = document.getElementById('dr-edit-pos');
    if (editBtn) editBtn.addEventListener('click', () => { App.closeDrawer(); this.openPositionModal(p, rootContainer); });
    const delBtn = document.getElementById('dr-del-pos');
    if (delBtn) delBtn.addEventListener('click', async () => {
      if (!confirm(`Nonaktifkan posisi ${p.code}?`)) return;
      try {
        await API.del(`/api/positions/${p.id}`);
        App.closeDrawer();
        API.toast('Posisi dinonaktifkan.');
        this.render(rootContainer);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  renderPositions(body, rootContainer, canEdit) {
    const q = (this.posFilter || '').trim().toLowerCase();
    const filtered = q
      ? this.positions.filter((p) =>
          [p.code, p.title, p.org_unit_name, p.position_level, p.region, p.district, p.reports_to_title]
            .some((v) => (v || '').toLowerCase().includes(q))
        )
      : this.positions;
    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Daftar Posisi (${filtered.length} / ${this.positions.length})</h3>
          </div>
          <div class="btn-group">
            <input id="pos-search" type="search" value="${API.esc(this.posFilter)}" placeholder="Cari posisi / region / distrik..." style="min-width:220px">
            ${canEdit ? '<button class="btn btn-primary btn-sm" id="btn-add-pos">+ Tambah Posisi</button>' : ''}
          </div>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Kode</th><th>Judul Posisi</th><th>Unit</th><th>Level</th><th>Grade</th><th>Atasan</th><th>Lokasi</th><th class="num">HC</th>${canEdit ? '<th></th>' : ''}</tr></thead>
          <tbody>${filtered.map((p) => `
            <tr>
              <td class="mono">${API.esc(p.code)}</td>
              <td><strong>${API.esc(p.title)}</strong></td>
              <td>${API.esc(p.org_unit_short || p.org_unit_name)}</td>
              <td><span class="badge badge-blue">${API.esc(p.position_level)}</span></td>
              <td class="mono">G${p.grade_min}-${p.grade_max}</td>
              <td class="muted">${API.esc(p.reports_to_title || '—')}</td>
              <td class="muted">${API.esc(p.district || p.region || '—')}</td>
              <td class="num"><span class="badge ${p.actual_hc < p.standard_hc ? 'badge-amber' : 'badge-green'}">${p.actual_hc}/${p.standard_hc}</span></td>
              ${canEdit ? `<td><button class="btn btn-secondary btn-sm" data-edit-pos="${p.id}">Edit</button></td>` : ''}
            </tr>`).join('')}
          </tbody>
        </table></div>
      </div>
    `;
    const ps = document.getElementById('pos-search');
    if (ps) {
      ps.addEventListener('input', (e) => {
        this.posFilter = e.target.value;
        this.renderPositions(body, rootContainer, canEdit);
        const next = document.getElementById('pos-search');
        if (next) { next.focus(); next.setSelectionRange(next.value.length, next.value.length); }
      });
    }
    const addBtn = document.getElementById('btn-add-pos');
    if (addBtn) addBtn.addEventListener('click', () => this.openPositionModal(null, rootContainer));
    body.querySelectorAll('[data-edit-pos]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const p = this.positions.find((x) => x.id === Number(btn.dataset.editPos));
        this.openPositionModal(p, rootContainer);
      });
    });
  },

  renderUnits(body, rootContainer, canEdit) {
    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <h3 class="card-title">Unit Organisasi (Division → 5 Department → Sub Dept → Section)</h3>
          ${canEdit ? '<button class="btn btn-primary btn-sm" id="btn-add-ou">+ Tambah Unit</button>' : ''}
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Kode</th><th>Nama Unit</th><th>Tipe</th><th>Induk</th><th>Lokasi</th><th class="num">Posisi</th>${canEdit ? '<th></th>' : ''}</tr></thead>
          <tbody>${this.orgUnits.map((u) => `
            <tr>
              <td class="mono">${API.esc(u.code)}</td>
              <td><strong>${API.esc(u.name)}</strong></td>
              <td><span class="badge ${u.unit_type === 'DEPARTMENT' ? 'badge-green' : 'badge-gray'}">${API.esc(u.unit_type)}</span></td>
              <td class="muted">${API.esc(u.parent_name || '—')}</td>
              <td class="muted">${API.esc(u.district || u.region || '—')}</td>
              <td class="num">${u.position_count || 0}</td>
              ${canEdit ? `<td><button class="btn btn-secondary btn-sm" data-edit-ou="${u.id}">Edit</button></td>` : ''}
            </tr>`).join('')}
          </tbody>
        </table></div>
      </div>
    `;
    const addBtn = document.getElementById('btn-add-ou');
    if (addBtn) addBtn.addEventListener('click', () => this.openUnitModal(null, rootContainer));
    body.querySelectorAll('[data-edit-ou]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const u = this.orgUnits.find((x) => x.id === Number(btn.dataset.editOu));
        this.openUnitModal(u, rootContainer);
      });
    });
  },

  openPositionModal(p, rootContainer) {
    const isEdit = !!p;
    const levels = ['DIVISION_HEAD', 'DEPT_HEAD', 'SUB_DEPT_HEAD', 'SECTION_HEAD', 'SPECIALIST', 'OFFICER'];
    const ouOpts = this.orgUnits.map((u) => `<option value="${u.id}" ${p && p.org_unit_id === u.id ? 'selected' : ''}>${API.esc(u.name)} (${u.unit_type})</option>`).join('');
    const supOpts = '<option value="">— Root / Tanpa Atasan —</option>' + this.positions
      .filter((x) => !p || x.id !== p.id)
      .map((x) => `<option value="${x.id}" ${p && p.reports_to_position_id === x.id ? 'selected' : ''}>${API.esc(x.title)} (${x.code})</option>`).join('');
    const locOpts = '<option value="">— Pilih Lokasi —</option>' + this.locations.map((l) =>
      `<option value="${l.id}" ${p && p.location_id === l.id ? 'selected' : ''}>${API.esc(l.code)} — ${API.esc(l.district)}</option>`).join('');

    App.openModal(isEdit ? `Edit Posisi ${p.code}` : 'Tambah Posisi Baru', `
      <form id="pos-form" class="form-grid">
        <label><span>Kode Posisi</span><input name="code" value="${API.esc(p?.code || '')}" required placeholder="POS-OP-NEW"></label>
        <label><span>Level Jabatan</span>
          <select name="position_level" id="pos-lvl-sel">${levels.map((l) => `<option value="${l}" ${p?.position_level === l ? 'selected' : ''}>${l}</option>`).join('')}</select>
        </label>
        <label class="full"><span>Judul Posisi</span><input name="title" value="${API.esc(p?.title || '')}" required></label>
        <label class="full"><span>Unit Organisasi</span><select name="org_unit_id" required>${ouOpts}</select></label>
        <label><span>Grade Min (1–20)</span><input name="grade_min" type="number" min="1" max="20" value="${p?.grade_min ?? 1}"></label>
        <label><span>Grade Max (1–20)</span><input name="grade_max" type="number" min="1" max="20" value="${p?.grade_max ?? 7}"></label>
        <label class="full"><span>Melapor Ke (Atasan)</span><select name="reports_to_position_id">${supOpts}</select></label>
        <label class="full"><span>Lokasi</span><select name="location_id">${locOpts}</select></label>
        ${!isEdit ? `<label><span>Standard HC Awal (2026)</span><input name="standard_hc" type="number" min="0" value="1"></label>` : ''}
        <label style="flex-direction:row;align-items:center;gap:8px"><input name="is_critical" type="checkbox" ${p?.is_critical ? 'checked' : ''}> Posisi Kritikal</label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-pos-save">Simpan</button>
    `);

    const lvlSel = document.getElementById('pos-lvl-sel');
    lvlSel.addEventListener('change', () => {
      const band = this.gradeBands.find((b) => b.position_level === lvlSel.value);
      if (band) {
        const f = document.getElementById('pos-form');
        f.grade_min.value = band.grade_min;
        f.grade_max.value = band.grade_max;
      }
    });

    document.getElementById('btn-pos-save').addEventListener('click', async () => {
      const f = document.getElementById('pos-form');
      const payload = {
        code: f.code.value,
        title: f.title.value,
        org_unit_id: Number(f.org_unit_id.value),
        position_level: f.position_level.value,
        grade_min: Number(f.grade_min.value),
        grade_max: Number(f.grade_max.value),
        reports_to_position_id: f.reports_to_position_id.value || null,
        location_id: f.location_id.value || null,
        is_critical: f.is_critical.checked
      };
      if (!isEdit && f.standard_hc) payload.standard_hc = Number(f.standard_hc.value || 1);
      try {
        if (isEdit) await API.put(`/api/positions/${p.id}`, payload);
        else await API.post('/api/positions', payload);
        App.closeModal();
        API.toast('Posisi berhasil disimpan.');
        this.render(rootContainer);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openUnitModal(u, rootContainer) {
    const isEdit = !!u;
    const types = ['DIVISION', 'DEPARTMENT', 'SUB_DEPARTMENT', 'SECTION'];
    const parentOpts = '<option value="">— Tanpa Induk —</option>' + this.orgUnits
      .filter((x) => !u || x.id !== u.id)
      .map((x) => `<option value="${x.id}" ${u && u.parent_id === x.id ? 'selected' : ''}>${API.esc(x.name)} (${x.unit_type})</option>`).join('');
    const locOpts = '<option value="">— Pilih Lokasi —</option>' + this.locations.map((l) =>
      `<option value="${l.id}" ${u && u.location_id === l.id ? 'selected' : ''}>${API.esc(l.code)} — ${API.esc(l.district)}</option>`).join('');

    App.openModal(isEdit ? `Edit Unit ${u.code}` : 'Tambah Unit Organisasi', `
      <form id="ou-form" class="form-grid">
        <label><span>Kode Unit</span><input name="code" value="${API.esc(u?.code || '')}" required></label>
        <label><span>Tipe Unit</span><select name="unit_type">${types.map((t) => `<option ${u?.unit_type === t ? 'selected' : ''}>${t}</option>`).join('')}</select></label>
        <label class="full"><span>Nama Unit</span><input name="name" value="${API.esc(u?.name || '')}" required></label>
        <label><span>Nama Singkat</span><input name="short_name" value="${API.esc(u?.short_name || '')}"></label>
        <label><span>Urutan</span><input name="sort_order" type="number" value="${u?.sort_order ?? 10}"></label>
        <label class="full"><span>Unit Induk</span><select name="parent_id">${parentOpts}</select></label>
        <label class="full"><span>Lokasi Utama</span><select name="location_id">${locOpts}</select></label>
        <label class="full"><span>Deskripsi</span><textarea name="description">${API.esc(u?.description || '')}</textarea></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-ou-save">Simpan</button>
    `);

    document.getElementById('btn-ou-save').addEventListener('click', async () => {
      const f = document.getElementById('ou-form');
      const payload = {
        code: f.code.value, name: f.name.value, short_name: f.short_name.value,
        unit_type: f.unit_type.value, parent_id: f.parent_id.value || null,
        location_id: f.location_id.value || null, sort_order: Number(f.sort_order.value || 0),
        description: f.description.value
      };
      try {
        if (isEdit) await API.put(`/api/org-units/${u.id}`, payload);
        else await API.post('/api/org-units', payload);
        App.closeModal();
        API.toast('Unit organisasi disimpan.');
        this.render(rootContainer);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  }
};
