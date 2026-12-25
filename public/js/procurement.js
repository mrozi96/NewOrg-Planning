/* M7: Purchase Request, Pengajuan Khusus (Non-Budget / Over-Budget) & Purchase Order */
window.ProcurementView = {
  fiscalYear: 2026,
  tab: 'prs',
  filter: { region: '', mitra: '', company: '', district: '' },
  prTypeFilter: '',
  statusFilter: '',
  query: '',
  orgUnits: [],
  locations: [],
  budgetLines: [],

  async render(container) {
    const [ouRes, locRes, bdgRes] = await Promise.all([
      API.get('/api/org-units'),
      API.get('/api/locations'),
      API.get('/api/budget/lines?fiscal_year=' + this.fiscalYear)
    ]);
    this.orgUnits = ouRes.items || [];
    this.locations = locRes.items || [];
    this.budgetLines = bdgRes.items || [];

    container.innerHTML = `
      <div class="tabs">
        <button class="tab-btn ${this.tab === 'prs' ? 'active' : ''}" data-ptab="prs">Purchase Request &amp; Pengajuan Khusus</button>
        <button class="tab-btn ${this.tab === 'pos' ? 'active' : ''}" data-ptab="pos">Purchase Order &amp; Realisasi (GR)</button>
      </div>
      <div id="proc-content"></div>
    `;
    container.querySelectorAll('[data-ptab]').forEach((b) => {
      b.addEventListener('click', () => {
        this.tab = b.dataset.ptab;
        this.render(container);
      });
    });

    const content = document.getElementById('proc-content');
    if (this.tab === 'pos') return this.renderPos(content);
    return this.renderPrs(content);
  },

  async renderPrs(container) {
    const canCreate = App.can('create_pr');
    const canPo = App.can('manage_po');

    container.innerHTML = `
      <div class="filter-bar">
        <div id="pr-loc-filter" style="display:flex;flex-wrap:wrap;gap:10px;flex:3"></div>
        <label style="flex:0 1 150px"><span>Jalur Pengajuan</span>
          <select id="pr-type">
            <option value="">Semua</option>
            <option value="PR_BUDGETED" ${this.prTypeFilter === 'PR_BUDGETED' ? 'selected' : ''}>PR Budgeted</option>
            <option value="PR_SPECIAL" ${this.prTypeFilter === 'PR_SPECIAL' ? 'selected' : ''}>Pengajuan Khusus</option>
          </select>
        </label>
        <label style="flex:0 1 140px"><span>Status</span>
          <select id="pr-status">
            <option value="">Semua</option>
            ${['DRAFT', 'IN_REVIEW', 'REVISION', 'APPROVED', 'PO_CREATED', 'CLOSED', 'REJECTED'].map((s) => `<option value="${s}" ${this.statusFilter === s ? 'selected' : ''}>${s}</option>`).join('')}
          </select>
        </label>
        <label style="flex:1 1 160px"><span>Cari No PR / Judul</span><input id="pr-q" type="search" value="${API.esc(this.query)}" placeholder="PR-2026..."></label>
      </div>
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Daftar Purchase Request &amp; Pengajuan Khusus</h3>
            <div class="muted" style="font-size:12px">PR yang melebihi sisa budget atau tanpa budget otomatis dialihkan ke jalur <strong>Pengajuan Khusus (PR_SPECIAL)</strong> dengan justifikasi wajib.</div>
          </div>
          ${canCreate ? '<button class="btn btn-primary btn-sm" id="btn-pr-add">+ Buat PR / Pengajuan Khusus</button>' : ''}
        </div>
        <div id="pr-table-wrap" class="table-wrap"><div class="muted">Memuat daftar PR...</div></div>
      </div>
    `;

    await App.renderLocationFilter(document.getElementById('pr-loc-filter'), this.filter, () => this.loadPrs(canCreate, canPo));
    document.getElementById('pr-type').addEventListener('change', (e) => { this.prTypeFilter = e.target.value; this.loadPrs(canCreate, canPo); });
    document.getElementById('pr-status').addEventListener('change', (e) => { this.statusFilter = e.target.value; this.loadPrs(canCreate, canPo); });
    document.getElementById('pr-q').addEventListener('input', (e) => {
      this.query = e.target.value;
      clearTimeout(this._deb);
      this._deb = setTimeout(() => this.loadPrs(canCreate, canPo), 250);
    });
    const addBtn = document.getElementById('btn-pr-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openPrModal(null, canCreate, canPo));

    await this.loadPrs(canCreate, canPo);
  },

  async loadPrs(canCreate, canPo) {
    const res = await API.get('/api/procurement/prs' + API.qs({
      ...this.filter, fiscal_year: this.fiscalYear,
      pr_type: this.prTypeFilter, status: this.statusFilter, q: this.query
    }));
    const items = res.items || [];
    const stBadge = (s) => ({
      DRAFT: 'badge-gray', IN_REVIEW: 'badge-amber', REVISION: 'badge-amber',
      APPROVED: 'badge-green', PO_CREATED: 'badge-blue', CLOSED: 'badge-blue', REJECTED: 'badge-red'
    }[s] || 'badge-gray');

    const wrap = document.getElementById('pr-table-wrap');
    if (!wrap) return;
    wrap.innerHTML = `<table>
      <thead>
        <tr>
          <th>No PR / Jalur</th><th>Judul &amp; Unit</th><th>Budget Line</th>
          <th class="num">Total Nominal</th><th>Status / PO</th><th>Aksi</th>
        </tr>
      </thead>
      <tbody>
        ${items.map((p) => `
          <tr>
            <td>
              <div class="mono"><strong>${API.esc(p.pr_no)}</strong></div>
              <span class="badge ${p.pr_type === 'PR_SPECIAL' ? 'badge-red' : 'badge-green'}">${p.pr_type === 'PR_SPECIAL' ? 'Pengajuan Khusus' : 'PR Budgeted'}</span>
            </td>
            <td>
              <strong>${API.esc(p.title)}</strong>
              <div class="muted" style="font-size:11px">${API.esc(p.org_unit_short || p.org_unit_name)} · ${API.esc(p.district || p.region || 'HQ')} · ${p.item_count} item</div>
            </td>
            <td style="font-size:12px">
              ${p.budget_code ? `<div class="mono">${API.esc(p.budget_code)}</div><div class="muted">${API.esc(p.budget_title)}</div>` : '<span class="badge badge-amber">Non-Budget</span>'}
              ${p.over_budget_amount > 0 && p.budget_code ? `<div style="color:var(--red);font-size:11px">Over-budget: ${API.fmtRp(p.over_budget_amount)}</div>` : ''}
            </td>
            <td class="num"><strong>${API.fmtRp(p.total_amount)}</strong></td>
            <td>
              <span class="badge ${stBadge(p.status)}">${API.esc(p.status)}</span>
              ${p.po_no ? `<div class="mono muted" style="font-size:11px;margin-top:2px">${API.esc(p.po_no)} (${API.esc(p.po_status)})</div>` : ''}
            </td>
            <td>
              <div class="btn-group">
                <button class="btn btn-secondary btn-sm" data-view-pr="${p.id}">Detail</button>
                ${canCreate && ['DRAFT', 'REVISION', 'REJECTED'].includes(p.status) ? `<button class="btn btn-primary btn-sm" data-sub-pr="${p.id}">Ajukan</button>` : ''}
                ${canPo && p.status === 'APPROVED' ? `<button class="btn btn-primary btn-sm" data-mk-po="${p.id}">Buat PO</button>` : ''}
              </div>
            </td>
          </tr>
        `).join('') || '<tr><td colspan="6" class="muted">Belum ada PR pada filter ini.</td></tr>'}
      </tbody>
    </table>`;

    wrap.querySelectorAll('[data-view-pr]').forEach((b) => {
      b.addEventListener('click', () => this.openPrDetail(Number(b.dataset.viewPr), canCreate, canPo));
    });
    wrap.querySelectorAll('[data-sub-pr]').forEach((b) => {
      b.addEventListener('click', async () => {
        if (!confirm('Ajukan PR ini ke Approval Workflow sesuai matriks limit?')) return;
        try {
          const r = await API.post(`/api/procurement/prs/${b.dataset.subPr}/submit`, {});
          API.toast(r.auto_escalated ? `Dialihkan ke Pengajuan Khusus & diajukan approval!` : 'PR berhasil diajukan untuk approval.');
          App.refreshApprovalBadge();
          this.loadPrs(canCreate, canPo);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });
    wrap.querySelectorAll('[data-mk-po]').forEach((b) => {
      b.addEventListener('click', () => {
        const pr = items.find((x) => x.id === Number(b.dataset.mkPo));
        this.openCreatePoModal(pr, canCreate, canPo);
      });
    });
  },

  async openPrDetail(id, canCreate, canPo) {
    const res = await API.get(`/api/procurement/prs/${id}`);
    const p = res.item;
    App.openModal(`Detail ${p.pr_no}`, `
      <div class="btn-group" style="margin-bottom:12px">
        <span class="badge ${p.pr_type === 'PR_SPECIAL' ? 'badge-red' : 'badge-green'}">${p.pr_type === 'PR_SPECIAL' ? 'Pengajuan Khusus (PR_SPECIAL)' : 'PR Budgeted'}</span>
        <span class="badge badge-blue">${API.esc(p.status)}</span>
        <span class="muted">Total: <strong>${API.fmtRp(p.total_amount)}</strong></span>
      </div>
      <p><strong>${API.esc(p.title)}</strong></p>
      <p class="muted" style="font-size:13px">${API.esc(p.description || '—')}</p>
      ${p.budget_code ? `<div class="muted" style="font-size:12px;margin:8px 0">Budget Line: <strong class="mono">${API.esc(p.budget_code)}</strong> — ${API.esc(p.budget_title)}${p.budget_usage ? ` (Sisa saat ini: <strong>${API.fmtRp(p.budget_usage.available_amount)}</strong>)` : ''}</div>` : ''}
      ${p.special_justification ? `<div style="background:#fff7ed;border:1px solid #fed7aa;padding:10px;border-radius:8px;margin:10px 0;font-size:13px"><strong>Justifikasi Khusus:</strong><br>${API.esc(p.special_justification)}</div>` : ''}
      <div class="table-wrap" style="margin-top:12px"><table>
        <thead><tr><th>#</th><th>Item Barang / Jasa</th><th>Spesifikasi</th><th class="num">Qty</th><th class="num">Harga Satuan</th><th class="num">Subtotal</th></tr></thead>
        <tbody>
          ${(p.items || []).map((it) => `
            <tr>
              <td>${it.line_no}</td>
              <td><strong>${API.esc(it.item_name)}</strong> ${it.is_capex ? '<span class="badge badge-blue">CAPEX</span>' : ''}</td>
              <td class="muted" style="font-size:12px">${API.esc(it.specification || '—')}</td>
              <td class="num">${it.qty} ${API.esc(it.unit)}</td>
              <td class="num">${API.fmtRp(it.unit_price)}</td>
              <td class="num"><strong>${API.fmtRp(it.subtotal)}</strong></td>
            </tr>
          `).join('')}
        </tbody>
      </table></div>
      ${p.purchase_order ? `<div style="margin-top:12px;font-size:13px">PO Terkait: <strong class="mono">${API.esc(p.purchase_order.po_no)}</strong> · Vendor: ${API.esc(p.purchase_order.vendor_name)} · Status: <span class="badge badge-blue">${API.esc(p.purchase_order.status)}</span></div>` : ''}
    `, `
      ${canCreate && ['DRAFT', 'REVISION', 'REJECTED'].includes(p.status) ? '<button class="btn btn-secondary" id="btn-pr-edit-open">Edit PR</button>' : ''}
      <button class="btn btn-primary" onclick="App.closeModal()">Tutup</button>
    `, true);

    const editBtn = document.getElementById('btn-pr-edit-open');
    if (editBtn) {
      editBtn.addEventListener('click', () => {
        App.closeModal();
        this.openPrModal(p, canCreate, canPo);
      });
    }
  },

  openPrModal(pr, canCreate, canPo) {
    const isEdit = !!pr;
    const ouOpts = this.orgUnits.map((u) => `<option value="${u.id}" ${pr && pr.org_unit_id === u.id ? 'selected' : ''}>${API.esc(u.code)} — ${API.esc(u.name)}</option>`).join('');
    const locOpts = '<option value="">— HQ / Umum —</option>' + this.locations.map((l) => `<option value="${l.id}" ${pr && pr.location_id === l.id ? 'selected' : ''}>${API.esc(l.code)} — ${API.esc(l.district || l.region)}</option>`).join('');
    const bdgOpts = '<option value="">— Non-Budget (Pengajuan Khusus) —</option>' + this.budgetLines.map((b) =>
      `<option value="${b.id}" data-avail="${b.available_amount}" data-status="${b.status}" ${pr && pr.budget_line_id === b.id ? 'selected' : ''}>${API.esc(b.code)} [${b.budget_type}] — ${API.esc(b.title)} (Sisa: ${API.fmtRp(b.available_amount)})</option>`
    ).join('');

    const initItems = (pr && pr.items && pr.items.length) ? pr.items : [{ item_name: '', specification: '', qty: 1, unit: 'Unit', unit_price: 0, is_capex: 0 }];

    App.openModal(isEdit ? `Edit ${pr.pr_no}` : 'Buat Purchase Request / Pengajuan Khusus', `
      <form id="pr-form" class="form-grid">
        <label class="full"><span>Judul Pengadaan</span><input name="title" value="${API.esc(pr?.title || '')}" required placeholder="Contoh: Pengadaan GPS Handheld & Alat Survei"></label>
        <label><span>Unit Organisasi</span><select name="org_unit_id">${ouOpts}</select></label>
        <label><span>Lokasi</span><select name="location_id">${locOpts}</select></label>
        <label class="full"><span>Budget Line (kosongkan bila Non-Budget)</span><select name="budget_line_id" id="pr-bdg-sel">${bdgOpts}</select></label>
        <label><span>Tanggal Dibutuhkan</span><input name="needed_date" type="date" value="${API.esc(pr?.needed_date || '')}"></label>
        <label><span>Estimasi Total</span><input id="pr-total-disp" readonly value="Rp 0" style="font-weight:700"></label>
        <div class="full" id="pr-budget-alert" style="display:none;background:#fef2f2;border:1px solid #fecaca;color:#991b1b;padding:8px 12px;border-radius:8px;font-size:12px"></div>
        <label class="full"><span>Keterangan / Latar Belakang</span><textarea name="description" rows="2">${API.esc(pr?.description || '')}</textarea></label>
        <label class="full" id="pr-just-wrap"><span>Justifikasi Khusus (Wajib bila Non-Budget / Over-Budget)</span><textarea name="special_justification" rows="2" placeholder="Jelaskan urgensi & dampak operasional...">${API.esc(pr?.special_justification || '')}</textarea></label>
      </form>
      <div style="margin-top:14px">
        <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:6px">
          <strong style="font-size:13px">Daftar Item Barang / Jasa</strong>
          <button type="button" class="btn btn-secondary btn-sm" id="btn-pr-add-item">+ Tambah Baris</button>
        </div>
        <div id="pr-items-list" class="form-stack"></div>
      </div>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-pr-save">Simpan Draft PR</button>
    `, true);

    const itemsWrap = document.getElementById('pr-items-list');
    const recalc = () => {
      let total = 0;
      itemsWrap.querySelectorAll('.pr-item-row').forEach((row) => {
        const q = Number(row.querySelector('[name=qty]').value || 0);
        const p = Number(row.querySelector('[name=unit_price]').value || 0);
        total += q * p;
      });
      document.getElementById('pr-total-disp').value = API.fmtRp(total);
      const sel = document.getElementById('pr-bdg-sel');
      const opt = sel.options[sel.selectedIndex];
      const alertEl = document.getElementById('pr-budget-alert');
      if (!sel.value) {
        alertEl.style.display = 'block';
        alertEl.textContent = 'Mode Non-Budget: PR ini akan masuk jalur Pengajuan Khusus (PR_SPECIAL) dan wajib mengisi Justifikasi Khusus.';
      } else {
        const avail = Number(opt.dataset.avail || 0);
        const st = opt.dataset.status;
        if (st !== 'APPROVED') {
          alertEl.style.display = 'block';
          alertEl.textContent = `Perhatian: Budget Line berstatus ${st} (belum APPROVED). PR akan otomatis masuk jalur Pengajuan Khusus (PR_SPECIAL).`;
        } else if (total > avail) {
          alertEl.style.display = 'block';
          alertEl.textContent = `Over-Budget! Total PR (${API.fmtRp(total)}) melebihi sisa budget (${API.fmtRp(avail)}). PR akan otomatis dialihkan ke Pengajuan Khusus (PR_SPECIAL) — wajib isi Justifikasi Khusus.`;
        } else {
          alertEl.style.display = 'none';
        }
      }
    };

    const addRow = (it = {}) => {
      const div = document.createElement('div');
      div.className = 'pr-item-row';
      div.style.cssText = 'display:grid;grid-template-columns:2fr 1.5fr 70px 75px 130px 60px auto;gap:6px;align-items:center';
      div.innerHTML = `
        <input name="item_name" placeholder="Nama barang/jasa" value="${API.esc(it.item_name || '')}" required>
        <input name="specification" placeholder="Spesifikasi" value="${API.esc(it.specification || '')}">
        <input name="qty" type="number" step="0.1" min="0.1" value="${it.qty ?? 1}">
        <input name="unit" placeholder="Unit" value="${API.esc(it.unit || 'Unit')}">
        <input name="unit_price" type="number" min="0" step="10000" value="${it.unit_price ?? 0}" placeholder="Harga">
        <label style="font-size:11px;display:flex;align-items:center;gap:3px"><input type="checkbox" name="is_capex" ${it.is_capex ? 'checked' : ''} style="width:auto">Capex</label>
        <button type="button" class="btn btn-danger btn-sm" title="Hapus">&times;</button>
      `;
      div.querySelector('button').addEventListener('click', () => { div.remove(); recalc(); });
      div.querySelectorAll('input').forEach((inp) => inp.addEventListener('input', recalc));
      itemsWrap.appendChild(div);
      recalc();
    };

    initItems.forEach(addRow);
    document.getElementById('btn-pr-add-item').addEventListener('click', () => addRow({ qty: 1, unit: 'Unit', unit_price: 0 }));
    document.getElementById('pr-bdg-sel').addEventListener('change', recalc);

    document.getElementById('btn-pr-save').addEventListener('click', async () => {
      const f = document.getElementById('pr-form');
      const items = [];
      itemsWrap.querySelectorAll('.pr-item-row').forEach((row) => {
        const name = row.querySelector('[name=item_name]').value.trim();
        if (!name) return;
        items.push({
          item_name: name,
          specification: row.querySelector('[name=specification]').value,
          qty: Number(row.querySelector('[name=qty]').value || 1),
          unit: row.querySelector('[name=unit]').value || 'Unit',
          unit_price: Number(row.querySelector('[name=unit_price]').value || 0),
          is_capex: row.querySelector('[name=is_capex]').checked
        });
      });
      const payload = {
        fiscal_year: this.fiscalYear,
        title: f.title.value,
        org_unit_id: Number(f.org_unit_id.value),
        location_id: f.location_id.value ? Number(f.location_id.value) : null,
        budget_line_id: f.budget_line_id.value ? Number(f.budget_line_id.value) : null,
        needed_date: f.needed_date.value,
        description: f.description.value,
        special_justification: f.special_justification.value,
        items
      };
      try {
        const res = isEdit ? await API.put(`/api/procurement/prs/${pr.id}`, payload) : await API.post('/api/procurement/prs', payload);
        App.closeModal();
        if (res.auto_escalated) API.toast(res.escalation_reason || 'PR dialihkan ke Pengajuan Khusus.', 'info');
        else API.toast('Purchase Request berhasil disimpan.');
        this.loadPrs(canCreate, canPo);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openCreatePoModal(pr, canCreate, canPo) {
    App.openModal(`Terbitkan PO dari ${pr.pr_no}`, `
      <div class="muted" style="font-size:12px;margin-bottom:10px">${API.esc(pr.title)} — Nilai PR: <strong>${API.fmtRp(pr.total_amount)}</strong></div>
      <form id="po-form" class="form-grid">
        <label class="full"><span>Nama Vendor / Supplier</span><input name="vendor_name" required placeholder="PT. ..."></label>
        <label><span>Kontak Vendor</span><input name="vendor_contact" placeholder="email / telepon"></label>
        <label><span>Nilai PO Final (Rp)</span><input name="po_amount" type="number" min="1" value="${pr.total_amount}" required></label>
        <label><span>Tanggal PO</span><input name="po_date" type="date" value="${new Date().toISOString().slice(0, 10)}"></label>
        <label><span>Estimasi Pengiriman</span><input name="expected_delivery_date" type="date"></label>
        <label class="full"><span>Catatan PO</span><input name="gr_notes"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-po-save">Terbitkan PO</button>
    `);

    document.getElementById('btn-po-save').addEventListener('click', async () => {
      const f = document.getElementById('po-form');
      try {
        await API.post(`/api/procurement/prs/${pr.id}/create-po`, {
          vendor_name: f.vendor_name.value,
          vendor_contact: f.vendor_contact.value,
          po_amount: Number(f.po_amount.value || pr.total_amount),
          po_date: f.po_date.value,
          expected_delivery_date: f.expected_delivery_date.value,
          gr_notes: f.gr_notes.value
        });
        App.closeModal();
        API.toast('Purchase Order berhasil diterbitkan.');
        this.loadPrs(canCreate, canPo);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  // --- TAB 2: PURCHASE ORDERS & GOODS RECEIPT ---
  async renderPos(container) {
    const canPo = App.can('manage_po');
    const res = await API.get('/api/procurement/pos');
    const items = res.items || [];
    const stBadge = (s) => ({
      ISSUED: 'badge-amber', PARTIAL_RECEIVED: 'badge-blue',
      RECEIVED: 'badge-green', CLOSED: 'badge-green', CANCELLED: 'badge-red'
    }[s] || 'badge-gray');

    container.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Daftar Purchase Order &amp; Penerimaan Barang/Jasa (GR)</h3>
            <div class="muted" style="font-size:12px">Saat status PO menjadi <strong>RECEIVED / CLOSED</strong>, nilai realisasi otomatis berpindah dari Committed ke Actual di Budget Line.</div>
          </div>
        </div>
        <div class="table-wrap"><table>
          <thead>
            <tr>
              <th>No PO / Tgl</th><th>PR &amp; Uraian</th><th>Vendor</th><th>Budget Line</th>
              <th class="num">Nilai PO</th><th class="num">Realisasi (GR)</th><th>Status</th>${canPo ? '<th>Aksi</th>' : ''}
            </tr>
          </thead>
          <tbody>
            ${items.map((po) => `
              <tr>
                <td><div class="mono"><strong>${API.esc(po.po_no)}</strong></div><div class="muted" style="font-size:11px">${API.esc(po.po_date)}</div></td>
                <td><div class="mono" style="font-size:11px">${API.esc(po.pr_no)}</div><strong>${API.esc(po.pr_title)}</strong></td>
                <td>${API.esc(po.vendor_name)}<div class="muted" style="font-size:11px">${API.esc(po.vendor_contact || '')}</div></td>
                <td class="mono" style="font-size:11px">${API.esc(po.budget_code || 'Non-Budget')}</td>
                <td class="num"><strong>${API.fmtRp(po.po_amount)}</strong></td>
                <td class="num">${API.fmtRp(po.received_amount)}</td>
                <td><span class="badge ${stBadge(po.status)}">${API.esc(po.status)}</span></td>
                ${canPo ? `<td><button class="btn btn-secondary btn-sm" data-upd-po="${po.id}">Update GR</button></td>` : ''}
              </tr>
            `).join('') || '<tr><td colspan="8" class="muted">Belum ada Purchase Order.</td></tr>'}
          </tbody>
        </table></div>
      </div>
    `;

    container.querySelectorAll('[data-upd-po]').forEach((b) => {
      b.addEventListener('click', () => {
        const po = items.find((x) => x.id === Number(b.dataset.updPo));
        this.openPoStatusModal(po, container);
      });
    });
  },

  openPoStatusModal(po, container) {
    App.openModal(`Update Penerimaan / Status ${po.po_no}`, `
      <form id="po-st-form" class="form-grid">
        <label><span>Status PO</span>
          <select name="status">
            ${['ISSUED', 'PARTIAL_RECEIVED', 'RECEIVED', 'CLOSED', 'CANCELLED'].map((s) => `<option value="${s}" ${po.status === s ? 'selected' : ''}>${s}</option>`).join('')}
          </select>
        </label>
        <label><span>Tanggal Diterima (GR)</span><input name="received_date" type="date" value="${API.esc(po.received_date || new Date().toISOString().slice(0, 10))}"></label>
        <label class="full"><span>Nominal Realisasi / Diterima (Rp)</span><input name="received_amount" type="number" min="0" value="${po.received_amount || po.po_amount}"></label>
        <label class="full"><span>Catatan Penerimaan (GR Notes)</span><textarea name="gr_notes" rows="2">${API.esc(po.gr_notes || '')}</textarea></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-po-st-save">Simpan Status</button>
    `);

    document.getElementById('btn-po-st-save').addEventListener('click', async () => {
      const f = document.getElementById('po-st-form');
      try {
        await API.post(`/api/procurement/pos/${po.id}/status`, {
          status: f.status.value,
          received_date: f.received_date.value,
          received_amount: Number(f.received_amount.value || 0),
          gr_notes: f.gr_notes.value
        });
        App.closeModal();
        API.toast('Status PO & realisasi budget diperbarui.');
        this.renderPos(container);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  }
};
