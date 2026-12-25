/* M5: KPI Management, Cascading, Periodic Tracking, Scorecard & Excel/CSV Import */
window.KpiView = {
  tab: 'cascade',
  periodFilter: 'YTD',
  rootPositionId: '',
  filterState: { region: '', mitra: '', company: '', district: '' },
  searchQuery: '',
  collapsed: new Set(),
  positions: [],
  allTargets: [],

  ragBadge(rag, pct) {
    const label = pct !== null && pct !== undefined ? `${Number(pct).toFixed(1)}%` : (rag === 'NO_DATA' ? 'Belum ada data' : (rag || '-'));
    const cls = {
      GREEN: 'badge-green',
      YELLOW: 'badge-amber',
      RED: 'badge-red',
      NO_DATA: 'badge-gray'
    }[rag] || 'badge-gray';
    return `<span class="badge ${cls}">${API.esc(label)}</span>`;
  },

  statusBadge(st) {
    const cls = {
      APPROVED: 'badge-green',
      IN_REVIEW: 'badge-blue',
      SUBMITTED: 'badge-blue',
      REVISION: 'badge-amber',
      REJECTED: 'badge-red',
      DRAFT: 'badge-gray'
    }[st] || 'badge-gray';
    return `<span class="badge ${cls}">${API.esc(st || 'DRAFT')}</span>`;
  },

  periodOptionsHtml(selected) {
    const opts = [
      ['YTD', 'YTD (Kumulatif)'],
      ['M01', 'M01 — Januari'], ['M02', 'M02 — Februari'], ['M03', 'M03 — Maret'],
      ['M04', 'M04 — April'], ['M05', 'M05 — Mei'], ['M06', 'M06 — Juni'],
      ['M07', 'M07 — Juli'], ['M08', 'M08 — Agustus'], ['M09', 'M09 — September'],
      ['M10', 'M10 — Oktober'], ['M11', 'M11 — November'], ['M12', 'M12 — Desember'],
      ['Q1', 'Q1 (Jan–Mar)'], ['Q2', 'Q2 (Apr–Jun)'], ['Q3', 'Q3 (Jul–Sep)'], ['Q4', 'Q4 (Okt–Des)'],
      ['S1', 'Semester 1'], ['S2', 'Semester 2'], ['FY', 'Full Year (FY)']
    ];
    return opts.map(([v, l]) => `<option value="${v}" ${v === selected ? 'selected' : ''}>${l}</option>`).join('');
  },

  async render(container) {
    const [posRes, tgtRes] = await Promise.all([
      API.get('/api/positions'),
      API.get('/api/kpi/targets?fiscal_year=2026&period_filter=' + encodeURIComponent(this.periodFilter))
    ]);
    this.positions = posRes.items || [];
    this.allTargets = tgtRes.items || [];

    if (!this.rootPositionId && this.positions.length) {
      const root = this.positions.find((p) => !p.reports_to_position_id) || this.positions[0];
      this.rootPositionId = String(root.id);
    }

    container.innerHTML = `
      <div class="tabs">
        <button class="tab-btn ${this.tab === 'cascade' ? 'active' : ''}" data-tab="cascade">Cascading Tree</button>
        <button class="tab-btn ${this.tab === 'targets' ? 'active' : ''}" data-tab="targets">Target KPI (${this.allTargets.length})</button>
        <button class="tab-btn ${this.tab === 'tracking' ? 'active' : ''}" data-tab="tracking">Tracking Realisasi</button>
        <button class="tab-btn ${this.tab === 'scorecard' ? 'active' : ''}" data-tab="scorecard">Scorecard &amp; Laporan</button>
      </div>
      <div id="kpi-body"></div>
    `;

    container.querySelectorAll('.tab-btn').forEach((btn) => {
      btn.addEventListener('click', () => { this.tab = btn.dataset.tab; this.render(container); });
    });

    const body = document.getElementById('kpi-body');
    if (this.tab === 'cascade') await this.renderCascade(body, container);
    else if (this.tab === 'targets') await this.renderTargets(body, container);
    else if (this.tab === 'tracking') await this.renderTracking(body, container);
    else await this.renderScorecard(body, container);
  },

  // --- TAB 1: CASCADING TREE ---
  async renderCascade(body, rootContainer) {
    const res = await API.get('/api/kpi/cascade' + API.qs({
      root_position_id: this.rootPositionId,
      fiscal_year: 2026,
      period_filter: this.periodFilter
    }));
    const topPositions = this.positions.filter((p) => ['DIVISION_HEAD', 'DEPT_HEAD', 'SUB_DEPT_HEAD'].includes(p.position_level));
    const rootOpts = (topPositions.length ? topPositions : this.positions).map((p) =>
      `<option value="${p.id}" ${String(p.id) === String(this.rootPositionId) ? 'selected' : ''}>${API.esc(p.title)} (${API.esc(p.position_level)})</option>`
    ).join('');

    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div class="btn-group">
            <label style="flex-direction:row;align-items:center;gap:8px">
              <span>Mulai dari:</span>
              <select id="kpi-root-sel" style="min-width:250px">${rootOpts}</select>
            </label>
            <label style="flex-direction:row;align-items:center;gap:8px">
              <span>Periode:</span>
              <select id="kpi-per-sel">${this.periodOptionsHtml(this.periodFilter)}</select>
            </label>
          </div>
          <div class="btn-group">
            <button class="btn btn-secondary btn-sm" id="kpi-exp-all">Expand Semua</button>
            <button class="btn btn-secondary btn-sm" id="kpi-col-dept">Ringkas Dept</button>
            ${App.can('manage_kpi') ? '<button class="btn btn-primary btn-sm" id="kpi-add-btn">+ Target KPI</button>' : ''}
          </div>
        </div>
        <div class="muted" style="font-size:12px;margin-bottom:12px">
          Skor dibatasi max <strong>120%</strong> · Hijau <strong>&ge; 99.9%</strong> · Kuning <strong>80–99.8%</strong> · Merah <strong>&lt; 80%</strong>.
        </div>
        <div class="cascade-wrap">
          ${res.root ? this.renderCascadeNode(res.root, 0) : '<div class="muted">Belum ada KPI pada struktur ini.</div>'}
        </div>
      </div>
    `;

    document.getElementById('kpi-root-sel').addEventListener('change', (e) => {
      this.rootPositionId = e.target.value;
      this.collapsed.clear();
      this.renderCascade(body, rootContainer);
    });
    document.getElementById('kpi-per-sel').addEventListener('change', (e) => {
      this.periodFilter = e.target.value;
      this.renderCascade(body, rootContainer);
    });
    document.getElementById('kpi-exp-all').addEventListener('click', () => {
      this.collapsed.clear();
      this.renderCascade(body, rootContainer);
    });
    document.getElementById('kpi-col-dept').addEventListener('click', () => {
      this.collapsed.clear();
      this.positions.filter((p) => p.position_level === 'DEPT_HEAD').forEach((p) => this.collapsed.add(p.id));
      this.renderCascade(body, rootContainer);
    });
    const addBtn = document.getElementById('kpi-add-btn');
    if (addBtn) addBtn.addEventListener('click', () => this.openTargetModal(null, rootContainer));

    body.querySelectorAll('[data-toggle-kpi]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const id = Number(btn.dataset.toggleKpi);
        if (this.collapsed.has(id)) this.collapsed.delete(id);
        else this.collapsed.add(id);
        this.renderCascade(body, rootContainer);
      });
    });
    body.querySelectorAll('[data-input-act]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const k = this.allTargets.find((x) => x.id === Number(btn.dataset.inputAct));
        if (k) this.openActualModal(k, rootContainer);
      });
    });
  },

  renderCascadeNode(node, depth) {
    const hasChildren = node.children && node.children.length > 0;
    const isCollapsed = this.collapsed.has(node.id);
    const kpis = node.kpis || [];
    const scoreBadge = this.ragBadge(node.rag_status, node.total_score);

    return `
      <div class="cascade-node depth-${Math.min(depth, 4)}">
        <div class="cascade-card">
          <div class="cascade-head">
            <div style="display:flex;align-items:center;gap:8px;flex-wrap:wrap">
              ${hasChildren ? `<button class="btn-icon" style="padding:0 5px;font-size:13px" data-toggle-kpi="${node.id}">${isCollapsed ? '▸' : '▾'}</button>` : '<span style="width:18px;display:inline-block"></span>'}
              <span class="badge badge-blue">${API.esc(node.position_level.replace(/_/g, ' '))}</span>
              <strong>${API.esc(node.title)}</strong>
              <span class="muted" style="font-size:12px">(${API.esc(node.org_unit_short || node.org_unit_name)}${node.incumbents ? ' · ' + API.esc(node.incumbents) : ''})</span>
            </div>
            <div class="btn-group">
              <span class="muted" style="font-size:11px">Bobot: <strong>${node.total_weight}%</strong></span>
              <span>Skor: ${scoreBadge}</span>
            </div>
          </div>
          ${kpis.length ? `
            <div class="kpi-tree-list">
              ${kpis.map((k) => {
                const ev = k.eval || {};
                return `
                  <div class="kpi-tree-row">
                    <div>
                      <span class="mono" style="font-weight:700">${API.esc(k.code)}</span>
                      <strong>${API.esc(k.name)}</strong>
                      ${k.parent_kpi_code ? `<span class="acc-link" style="font-size:11px">↳ ${API.esc(k.parent_kpi_code)}</span>` : ''}
                      <span class="muted" style="font-size:11px">· ${k.weight_pct}% · ${k.frequency} · ${k.polarity === 'LOWER_BETTER' ? '↓ Lower Better' : '↑ Higher Better'}</span>
                    </div>
                    <div class="btn-group">
                      <span class="mono" style="font-size:12px">${ev.actual_value !== null && ev.actual_value !== undefined ? ev.actual_value : '—'} / ${ev.target_value} ${API.esc(k.unit)}</span>
                      ${this.ragBadge(ev.rag_status, ev.achievement_pct)}
                      ${App.can('input_kpi_actual') ? `<button class="btn btn-secondary btn-sm" data-input-act="${k.id}">Input</button>` : ''}
                    </div>
                  </div>
                `;
              }).join('')}
            </div>
          ` : '<div class="cascade-purpose muted">Belum ada KPI terdaftar di posisi ini.</div>'}
        </div>
        ${hasChildren && !isCollapsed ? `<div class="cascade-children">${node.children.map((c) => this.renderCascadeNode(c, depth + 1)).join('')}</div>` : ''}
      </div>
    `;
  },

  // --- TAB 2: TARGET KPI SETUP ---
  async renderTargets(body, rootContainer) {
    const canManage = App.can('manage_kpi');
    body.innerHTML = `
      <div class="filter-bar">
        <div id="kpi-tgt-loc" style="display:flex;flex-wrap:wrap;gap:10px;flex:3"></div>
        <label style="flex:1 1 200px"><span>Cari Kode / Nama / Posisi</span><input id="kpi-tgt-q" type="search" value="${API.esc(this.searchQuery)}" placeholder="Ketik kata kunci..."></label>
      </div>
      <div class="card">
        <div class="card-header">
          <h3 class="card-title">Daftar Target KPI Tahunan (FY 2026)</h3>
          <div class="btn-group">
            <a class="btn btn-secondary btn-sm" href="/api/kpi/template-targets.csv" target="_blank">Template CSV</a>
            ${canManage ? `
              <button class="btn btn-secondary btn-sm" id="btn-kpi-imp-t">Import Excel/CSV</button>
              <button class="btn btn-primary btn-sm" id="btn-kpi-add-t">+ Tambah Target KPI</button>
            ` : ''}
          </div>
        </div>
        <div id="kpi-tgt-table" class="table-wrap"><div class="muted">Memuat target KPI...</div></div>
      </div>
    `;

    await App.renderLocationFilter(document.getElementById('kpi-tgt-loc'), this.filterState, () => this.loadTargetsTable(rootContainer, canManage));
    document.getElementById('kpi-tgt-q').addEventListener('input', (e) => {
      this.searchQuery = e.target.value;
      clearTimeout(this._deb);
      this._deb = setTimeout(() => this.loadTargetsTable(rootContainer, canManage), 250);
    });
    const addBtn = document.getElementById('btn-kpi-add-t');
    if (addBtn) addBtn.addEventListener('click', () => this.openTargetModal(null, rootContainer));
    const impBtn = document.getElementById('btn-kpi-imp-t');
    if (impBtn) impBtn.addEventListener('click', () => this.openImportModal('targets', rootContainer));

    await this.loadTargetsTable(rootContainer, canManage);
  },

  async loadTargetsTable(rootContainer, canManage) {
    const res = await API.get('/api/kpi/targets' + API.qs({
      ...this.filterState, q: this.searchQuery, fiscal_year: 2026, period_filter: this.periodFilter
    }));
    const items = res.items || [];
    const wrap = document.getElementById('kpi-tgt-table');
    wrap.innerHTML = `<table>
      <thead>
        <tr>
          <th>Kode</th><th>Nama KPI &amp; Induk</th><th>Posisi / Dept</th><th>Frekuensi</th><th>Polaritas</th>
          <th class="num">Bobot</th><th class="num">Target</th><th>Status</th>${canManage ? '<th>Aksi</th>' : ''}
        </tr>
      </thead>
      <tbody>
        ${items.map((k) => `
          <tr>
            <td class="mono"><strong>${API.esc(k.code)}</strong></td>
            <td>
              <strong>${API.esc(k.name)}</strong>
              <div class="muted" style="font-size:11px">
                ${API.esc(k.perspective)} ${k.parent_kpi_code ? `· <span class="acc-link">↳ ${API.esc(k.parent_kpi_code)}</span>` : ''}
              </div>
            </td>
            <td>
              ${API.esc(k.position_title)}
              <div class="muted" style="font-size:11px">${API.esc(k.dept_name)}${k.district ? ' · ' + API.esc(k.district) : ''}</div>
            </td>
            <td><span class="badge badge-gray">${API.esc(k.frequency)}</span> <span class="muted" style="font-size:11px">${API.esc(k.aggregation)}</span></td>
            <td style="font-size:12px">${k.polarity === 'LOWER_BETTER' ? '↓ Lower' : '↑ Higher'}</td>
            <td class="num"><strong>${k.weight_pct}%</strong></td>
            <td class="num mono">${k.target_annual} ${API.esc(k.unit)}</td>
            <td>${this.statusBadge(k.status)}</td>
            ${canManage ? `<td class="btn-group">
              <button class="btn btn-secondary btn-sm" data-edit-kpi="${k.id}">Edit</button>
              ${['DRAFT', 'REVISION', 'REJECTED'].includes(k.status) ? `<button class="btn btn-primary btn-sm" data-sub-kpi="${k.id}">Submit</button>` : ''}
              <button class="btn btn-danger btn-sm" data-del-kpi="${k.id}">&times;</button>
            </td>` : ''}
          </tr>
        `).join('') || '<tr><td colspan="9" class="muted">Tidak ada target KPI pada filter ini.</td></tr>'}
      </tbody>
    </table>`;

    if (canManage) {
      wrap.querySelectorAll('[data-edit-kpi]').forEach((btn) => {
        btn.addEventListener('click', () => {
          const k = items.find((x) => x.id === Number(btn.dataset.editKpi));
          this.openTargetModal(k, rootContainer);
        });
      });
      wrap.querySelectorAll('[data-sub-kpi]').forEach((btn) => {
        btn.addEventListener('click', async () => {
          const comment = prompt('Catatan pengajuan target KPI (opsional):', 'Mohon persetujuan Target KPI FY 2026.');
          if (comment === null) return;
          try {
            await API.post(`/api/kpi/targets/${btn.dataset.subKpi}/submit`, { comment });
            API.toast('Target KPI diajukan ke Approval Workflow.');
            App.refreshApprovalBadge();
            this.loadTargetsTable(rootContainer, canManage);
          } catch (err) { API.toast(err.message, 'error'); }
        });
      });
      wrap.querySelectorAll('[data-del-kpi]').forEach((btn) => {
        btn.addEventListener('click', async () => {
          if (!confirm('Hapus Target KPI ini beserta data realisasinya?')) return;
          try {
            await API.del(`/api/kpi/targets/${btn.dataset.delKpi}`);
            API.toast('Target KPI dihapus.');
            this.loadTargetsTable(rootContainer, canManage);
          } catch (err) { API.toast(err.message, 'error'); }
        });
      });
    }
  },

  // --- TAB 3: TRACKING REALISASI PERIODIK ---
  async renderTracking(body, rootContainer) {
    const canInput = App.can('input_kpi_actual');
    body.innerHTML = `
      <div class="filter-bar">
        <label style="flex:0 0 190px"><span>Periode Monitor</span><select id="kpi-trk-per">${this.periodOptionsHtml(this.periodFilter)}</select></label>
        <div id="kpi-trk-loc" style="display:flex;flex-wrap:wrap;gap:10px;flex:3"></div>
      </div>
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Tracking Realisasi KPI (${API.esc(this.periodFilter)})</h3>
            <div class="muted" style="font-size:12px">Cap max 120% · Hijau &ge; 99.9% · Kuning 80–99.8% · Merah &lt; 80%.</div>
          </div>
          <div class="btn-group">
            <a class="btn btn-secondary btn-sm" href="/api/kpi/template-actuals.csv" target="_blank">Template Realisasi CSV</a>
            ${canInput ? '<button class="btn btn-primary btn-sm" id="btn-kpi-imp-a">Import Realisasi Excel/CSV</button>' : ''}
          </div>
        </div>
        <div id="kpi-trk-table" class="table-wrap"><div class="muted">Memuat realisasi...</div></div>
      </div>
    `;

    document.getElementById('kpi-trk-per').addEventListener('change', (e) => {
      this.periodFilter = e.target.value;
      this.loadTrackingTable(rootContainer, canInput);
    });
    await App.renderLocationFilter(document.getElementById('kpi-trk-loc'), this.filterState, () => this.loadTrackingTable(rootContainer, canInput));
    const impBtn = document.getElementById('btn-kpi-imp-a');
    if (impBtn) impBtn.addEventListener('click', () => this.openImportModal('actuals', rootContainer));

    await this.loadTrackingTable(rootContainer, canInput);
  },

  async loadTrackingTable(rootContainer, canInput) {
    const res = await API.get('/api/kpi/targets' + API.qs({
      ...this.filterState, fiscal_year: 2026, period_filter: this.periodFilter
    }));
    const items = res.items || [];
    const wrap = document.getElementById('kpi-trk-table');
    wrap.innerHTML = `<table>
      <thead>
        <tr>
          <th>Kode</th><th>KPI &amp; Posisi</th><th>Freq</th>
          <th class="num">Target</th><th class="num">Aktual</th><th class="num">Skor %</th>
          <th class="num">Bobot</th><th class="num">W.Score</th><th>Status Realisasi</th>${canInput ? '<th>Aksi</th>' : ''}
        </tr>
      </thead>
      <tbody>
        ${items.map((k) => {
          const ev = k.eval || {};
          const canSubAct = canInput && ev.latest_actual_id && ['DRAFT', 'REVISION', 'REJECTED'].includes(ev.latest_actual_status);
          return `
            <tr>
              <td class="mono"><strong>${API.esc(k.code)}</strong></td>
              <td>
                <strong>${API.esc(k.name)}</strong>
                <div class="muted" style="font-size:11px">${API.esc(k.position_title)} · ${API.esc(k.dept_name)}</div>
              </td>
              <td><span class="badge badge-gray">${API.esc(k.frequency)}</span></td>
              <td class="num mono">${ev.target_value} ${API.esc(k.unit)}</td>
              <td class="num mono"><strong>${ev.actual_value !== null && ev.actual_value !== undefined ? ev.actual_value : '—'}</strong></td>
              <td class="num">${this.ragBadge(ev.rag_status, ev.achievement_pct)}</td>
              <td class="num">${k.weight_pct}%</td>
              <td class="num mono">${ev.weighted_score !== null && ev.weighted_score !== undefined ? ev.weighted_score : '—'}</td>
              <td>${ev.latest_actual_status ? this.statusBadge(ev.latest_actual_status) : '<span class="muted">—</span>'}</td>
              ${canInput ? `<td class="btn-group">
                <button class="btn btn-secondary btn-sm" data-in-act="${k.id}">Input</button>
                ${canSubAct ? `<button class="btn btn-primary btn-sm" data-sub-act="${ev.latest_actual_id}">Submit</button>` : ''}
              </td>` : ''}
            </tr>
          `;
        }).join('') || '<tr><td colspan="10" class="muted">Tidak ada KPI pada filter ini.</td></tr>'}
      </tbody>
    </table>`;

    if (canInput) {
      wrap.querySelectorAll('[data-in-act]').forEach((btn) => {
        btn.addEventListener('click', () => {
          const k = items.find((x) => x.id === Number(btn.dataset.inAct));
          if (k) this.openActualModal(k, rootContainer);
        });
      });
      wrap.querySelectorAll('[data-sub-act]').forEach((btn) => {
        btn.addEventListener('click', async () => {
          const comment = prompt('Catatan pengajuan realisasi KPI (opsional):', 'Realisasi KPI telah diverifikasi.');
          if (comment === null) return;
          try {
            await API.post(`/api/kpi/actuals/${btn.dataset.subAct}/submit`, { comment });
            API.toast('Realisasi KPI diajukan ke Approval Workflow.');
            App.refreshApprovalBadge();
            this.loadTrackingTable(rootContainer, canInput);
          } catch (err) { API.toast(err.message, 'error'); }
        });
      });
    }
  },

  // --- TAB 4: SCORECARD & LAPORAN ---
  async renderScorecard(body, rootContainer) {
    body.innerHTML = `
      <div class="filter-bar">
        <label style="flex:0 0 190px"><span>Periode</span><select id="kpi-sc-per">${this.periodOptionsHtml(this.periodFilter)}</select></label>
        <div id="kpi-sc-loc" style="display:flex;flex-wrap:wrap;gap:10px;flex:3"></div>
        <button class="btn btn-secondary btn-sm" id="btn-kpi-export">Export CSV</button>
      </div>
      <div id="kpi-sc-body"><div class="card muted">Memuat scorecard...</div></div>
    `;
    document.getElementById('kpi-sc-per').addEventListener('change', (e) => {
      this.periodFilter = e.target.value;
      this.loadScorecardBody();
    });
    await App.renderLocationFilter(document.getElementById('kpi-sc-loc'), this.filterState, () => this.loadScorecardBody());
    document.getElementById('btn-kpi-export').addEventListener('click', () => {
      const qs = API.qs({ ...this.filterState, fiscal_year: 2026, period_filter: this.periodFilter });
      const tok = API.getToken();
      fetch('/api/kpi/export.csv' + qs, { headers: { Authorization: `Bearer ${tok}` } })
        .then((r) => r.blob())
        .then((blob) => {
          const url = URL.createObjectURL(blob);
          const a = document.createElement('a');
          a.href = url;
          a.download = `kpi_scorecard_2026_${this.periodFilter}.csv`;
          a.click();
          URL.revokeObjectURL(url);
        });
    });
    await this.loadScorecardBody();
  },

  async loadScorecardBody() {
    const data = await API.get('/api/kpi/scorecard' + API.qs({
      ...this.filterState, fiscal_year: 2026, period_filter: this.periodFilter
    }));
    const t = data.totals;
    const deptHtml = (data.by_department || []).map((d) => {
      const pct = d.avg_achievement ?? 0;
      const cls = d.rag_status === 'GREEN' ? '' : (d.rag_status === 'YELLOW' ? 'warn' : 'danger');
      return `
        <div class="bar-row">
          <div class="bar-meta">
            <strong>${API.esc(d.dept_full_name)}</strong>
            <span>${d.kpi_count} KPI · <span class="badge badge-green">H:${d.green}</span> <span class="badge badge-amber">K:${d.yellow}</span> <span class="badge badge-red">M:${d.red}</span> · <strong>${d.avg_achievement !== null ? d.avg_achievement + '%' : '—'}</strong></span>
          </div>
          <div class="bar-track"><div class="bar-fill ${cls}" style="width:${Math.min(100, pct)}%"></div></div>
        </div>
      `;
    }).join('') || '<div class="muted">Belum ada data departemen.</div>';

    const posRows = (data.by_position || []).map((p) => `
      <tr>
        <td><strong>${API.esc(p.position_title)}</strong><div class="muted" style="font-size:11px">${API.esc(p.dept_name)}${p.incumbents ? ' · ' + API.esc(p.incumbents) : ''}</div></td>
        <td><span class="badge badge-blue">${API.esc(p.position_level)}</span></td>
        <td class="num">${p.kpi_count}</td>
        <td class="num">${p.total_weight}%</td>
        <td class="num">${this.ragBadge(p.rag_status, p.weighted_score)}</td>
      </tr>
    `).join('');

    document.getElementById('kpi-sc-body').innerHTML = `
      <div class="grid grid-5" style="margin-bottom:16px">
        <div class="kpi-card"><div class="kpi-label">Total KPI</div><div class="kpi-value">${t.kpi_count}</div><div class="kpi-sub">${t.approved_targets} target approved</div></div>
        <div class="kpi-card primary"><div class="kpi-label">Rata-rata Capaian</div><div class="kpi-value">${t.avg_achievement}%</div><div class="kpi-sub">${t.reported_count} KPI terisi (${API.esc(data.period_filter)})</div></div>
        <div class="kpi-card primary"><div class="kpi-label">Hijau (&ge; 99.9%)</div><div class="kpi-value">${t.green}</div></div>
        <div class="kpi-card warn"><div class="kpi-label">Kuning (80–99.8%)</div><div class="kpi-value">${t.yellow}</div></div>
        <div class="kpi-card danger"><div class="kpi-label">Merah (&lt; 80%)</div><div class="kpi-value">${t.red}</div><div class="kpi-sub">${t.no_data} belum ada data</div></div>
      </div>

      <div class="grid grid-2">
        <div class="card">
          <div class="card-header"><h3 class="card-title">Capaian KPI per Department</h3></div>
          ${deptHtml}
        </div>
        <div class="card">
          <div class="card-header"><h3 class="card-title">Scorecard per Posisi (Weighted Score)</h3></div>
          <div class="table-wrap"><table>
            <thead><tr><th>Posisi</th><th>Level</th><th class="num">KPI</th><th class="num">Bobot</th><th class="num">Skor</th></tr></thead>
            <tbody>${posRows || '<tr><td colspan="5" class="muted">Belum ada data.</td></tr>'}</tbody>
          </table></div>
        </div>
      </div>
    `;
  },

  // --- MODALS ---
  openTargetModal(k, rootContainer) {
    const isEdit = !!k;
    const posOpts = this.positions.map((p) =>
      `<option value="${p.id}" ${k && k.position_id === p.id ? 'selected' : ''}>${API.esc(p.title)} (${API.esc(p.code)})</option>`
    ).join('');
    const parentOpts = '<option value="">— Root KPI (Tanpa Induk) —</option>' + this.allTargets
      .filter((x) => !k || x.id !== k.id)
      .map((x) => `<option value="${x.id}" ${k && k.parent_kpi_id === x.id ? 'selected' : ''}>${API.esc(x.code)} — ${API.esc(x.name)}</option>`)
      .join('');
    const perspectives = ['PLANNING_OPS', 'FMIS_GIS', 'WOOD_SUPPLY', 'FOREST_RESOURCES', 'PEAT_COMPLIANCE', 'FINANCIAL', 'STAKEHOLDER', 'INTERNAL_PROCESS', 'LEARNING_GROWTH'];

    App.openModal(isEdit ? `Edit Target KPI ${k.code}` : 'Tambah Target KPI Baru', `
      <form id="kpi-form" class="form-grid">
        <label><span>Kode KPI</span><input name="code" value="${API.esc(k?.code || '')}" required placeholder="KPI-OP-03"></label>
        <label><span>Kategori / Perspektif</span><select name="perspective">${perspectives.map((p) => `<option ${k?.perspective === p ? 'selected' : ''}>${p}</option>`).join('')}</select></label>
        <label class="full"><span>Nama KPI</span><input name="name" value="${API.esc(k?.name || '')}" required></label>
        <label class="full"><span>Posisi Pemilik KPI</span><select name="position_id" required>${posOpts}</select></label>
        <label class="full"><span>Cascading dari KPI Induk (opsional)</span><select name="parent_kpi_id">${parentOpts}</select></label>
        <label><span>Target Tahunan</span><input name="target_annual" type="number" step="any" value="${k?.target_annual ?? 95}" required></label>
        <label><span>Satuan (Unit)</span><input name="unit" value="${API.esc(k?.unit || '%')}" placeholder="%, Ha, Hari, Dok"></label>
        <label><span>Bobot (%)</span><input name="weight_pct" type="number" step="any" min="0" max="100" value="${k?.weight_pct ?? 20}" required></label>
        <label><span>Polaritas</span>
          <select name="polarity">
            <option value="HIGHER_BETTER" ${k?.polarity !== 'LOWER_BETTER' ? 'selected' : ''}>Higher is Better (↑)</option>
            <option value="LOWER_BETTER" ${k?.polarity === 'LOWER_BETTER' ? 'selected' : ''}>Lower is Better (↓)</option>
          </select>
        </label>
        <label><span>Frekuensi Monitoring</span>
          <select name="frequency">
            ${['MONTHLY', 'QUARTERLY', 'SEMESTER', 'ANNUAL'].map((f) => `<option ${k?.frequency === f ? 'selected' : ''}>${f}</option>`).join('')}
          </select>
        </label>
        <label><span>Agregasi YTD</span>
          <select name="aggregation">
            ${['AVG', 'SUM', 'LAST'].map((a) => `<option ${k?.aggregation === a ? 'selected' : ''}>${a}</option>`).join('')}
          </select>
        </label>
        <label><span>Cap Maksimal (%)</span><input name="score_cap" type="number" step="any" value="${k?.score_cap ?? 120}"></label>
        <label><span>Threshold Hijau / Kuning (%)</span>
          <div style="display:flex;gap:6px">
            <input name="threshold_green" type="number" step="any" value="${k?.threshold_green ?? 99.9}" title="Hijau">
            <input name="threshold_yellow" type="number" step="any" value="${k?.threshold_yellow ?? 80}" title="Kuning">
          </div>
        </label>
        <label class="full"><span>Deskripsi (opsional)</span><textarea name="description">${API.esc(k?.description || '')}</textarea></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-kpi-save">Simpan KPI</button>
    `);

    document.getElementById('btn-kpi-save').addEventListener('click', async () => {
      const f = document.getElementById('kpi-form');
      const payload = {
        fiscal_year: 2026,
        code: f.code.value, name: f.name.value, perspective: f.perspective.value,
        position_id: Number(f.position_id.value),
        parent_kpi_id: f.parent_kpi_id.value || null,
        target_annual: Number(f.target_annual.value),
        unit: f.unit.value, weight_pct: Number(f.weight_pct.value),
        polarity: f.polarity.value, frequency: f.frequency.value, aggregation: f.aggregation.value,
        score_cap: Number(f.score_cap.value || 120),
        threshold_green: Number(f.threshold_green.value || 99.9),
        threshold_yellow: Number(f.threshold_yellow.value || 80),
        description: f.description.value
      };
      try {
        if (isEdit) await API.put(`/api/kpi/targets/${k.id}`, payload);
        else await API.post('/api/kpi/targets', payload);
        App.closeModal();
        API.toast('Target KPI berhasil disimpan.');
        this.render(rootContainer);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openActualModal(k, rootContainer) {
    const periodKeys = {
      MONTHLY: ['M01', 'M02', 'M03', 'M04', 'M05', 'M06', 'M07', 'M08', 'M09', 'M10', 'M11', 'M12'],
      QUARTERLY: ['Q1', 'Q2', 'Q3', 'Q4'],
      SEMESTER: ['S1', 'S2'],
      ANNUAL: ['FY']
    }[k.frequency] || ['M01'];
    const defaultPer = periodKeys.includes(this.periodFilter) ? this.periodFilter : periodKeys[0];
    const existingMap = {};
    (k.actuals || []).forEach((a) => { existingMap[a.period_key] = a; });

    App.openModal(`Input Realisasi — ${k.code}`, `
      <div style="margin-bottom:12px">
        <strong>${API.esc(k.name)}</strong>
        <div class="muted" style="font-size:12px">${API.esc(k.position_title)} · ${k.polarity === 'LOWER_BETTER' ? 'Lower is Better' : 'Higher is Better'} · Bobot ${k.weight_pct}% · Cap ${k.score_cap}%</div>
      </div>
      <form id="kpi-act-form" class="form-grid">
        <label><span>Periode</span>
          <select name="period_key" id="act-per-sel">
            ${periodKeys.map((pk) => `<option value="${pk}" ${pk === defaultPer ? 'selected' : ''}>${pk}${existingMap[pk] ? ` (Terisi: ${existingMap[pk].actual_value})` : ''}</option>`).join('')}
          </select>
        </label>
        <label><span>Target Periode (${API.esc(k.unit)})</span><input name="target_value" id="act-tgt-in" type="number" step="any" value="${existingMap[defaultPer]?.target_value ?? k.target_annual}"></label>
        <label><span>Nilai Aktual (${API.esc(k.unit)})</span><input name="actual_value" id="act-val-in" type="number" step="any" value="${existingMap[defaultPer]?.actual_value ?? ''}" required></label>
        <label><span>Link Bukti (opsional)</span><input name="evidence_url" id="act-ev-in" value="${API.esc(existingMap[defaultPer]?.evidence_url || '')}" placeholder="https://..."></label>
        <label class="full"><span>Catatan / Penjelasan Deviasi</span><textarea name="notes" id="act-note-in">${API.esc(existingMap[defaultPer]?.notes || '')}</textarea></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-act-save">Simpan Realisasi</button>
    `);

    document.getElementById('act-per-sel').addEventListener('change', (e) => {
      const ex = existingMap[e.target.value];
      document.getElementById('act-tgt-in').value = ex ? ex.target_value : k.target_annual;
      document.getElementById('act-val-in').value = ex && ex.actual_value !== null ? ex.actual_value : '';
      document.getElementById('act-ev-in').value = ex ? (ex.evidence_url || '') : '';
      document.getElementById('act-note-in').value = ex ? (ex.notes || '') : '';
    });

    document.getElementById('btn-act-save').addEventListener('click', async () => {
      const f = document.getElementById('kpi-act-form');
      if (f.actual_value.value === '') return API.toast('Nilai aktual wajib diisi.', 'error');
      try {
        await API.post('/api/kpi/actuals', {
          kpi_target_id: k.id,
          fiscal_year: 2026,
          period_key: f.period_key.value,
          target_value: Number(f.target_value.value),
          actual_value: Number(f.actual_value.value),
          evidence_url: f.evidence_url.value,
          notes: f.notes.value
        });
        App.closeModal();
        API.toast('Realisasi KPI tersimpan.');
        this.render(rootContainer);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openImportModal(mode, rootContainer) {
    let lastPayload = null;
    const isTargets = mode === 'targets';
    const title = isTargets ? 'Import Target KPI (Excel .xlsx / CSV)' : 'Import Realisasi KPI (Excel .xlsx / CSV)';
    const hint = isTargets
      ? 'Kolom wajib: <code>code</code>, <code>name</code>, <code>position_code</code>, <code>weight_pct</code>, <code>target_annual</code>. Opsional: <code>parent_kpi_code</code>, <code>perspective</code>, <code>unit</code>, <code>polarity</code>, <code>frequency</code>, <code>aggregation</code>.'
      : 'Kolom wajib: <code>kpi_code</code>, <code>period_key</code> (M01..M12/Q1..Q4/S1..S2/FY), <code>actual_value</code>. Opsional: <code>target_value</code>, <code>notes</code>, <code>evidence_url</code>.';

    App.openModal(title, `
      <div class="form-stack">
        <div class="muted" style="font-size:12px">${hint}</div>
        <input type="file" id="kpi-imp-file" accept=".csv,.xlsx">
        <div id="kpi-imp-preview"></div>
      </div>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Tutup</button>
      <button class="btn btn-primary hidden" id="btn-kpi-imp-commit">Konfirmasi &amp; Import</button>
    `, true);

    document.getElementById('kpi-imp-file').addEventListener('change', async (e) => {
      const file = e.target.files[0];
      if (!file) return;
      const area = document.getElementById('kpi-imp-preview');
      area.innerHTML = '<div class="muted">Memvalidasi file...</div>';
      try {
        const b64 = await new Promise((resolve, reject) => {
          const reader = new FileReader();
          reader.onload = () => {
            const r = String(reader.result || '');
            resolve(r.includes(',') ? r.split(',')[1] : r);
          };
          reader.onerror = reject;
          reader.readAsDataURL(file);
        });
        lastPayload = { filename: file.name, file_base64: b64, fiscal_year: 2026 };
        const prev = await API.post(`/api/kpi/import/${mode}/preview`, lastPayload);
        const rowsHtml = isTargets
          ? prev.preview.map((r) => `
              <tr>
                <td>${r.row}</td><td class="mono">${API.esc(r.code)}</td><td>${API.esc(r.name)}</td>
                <td class="mono">${API.esc(r.position_code)}</td><td class="num">${r.weight_pct}%</td><td class="num">${r.target_annual}</td>
                <td><span class="badge ${r.action === 'ERROR' ? 'badge-red' : 'badge-green'}">${r.action}</span></td>
                <td class="muted" style="font-size:11px">${API.esc((r.errors || []).join('; '))}</td>
              </tr>`).join('')
          : prev.preview.map((r) => `
              <tr>
                <td>${r.row}</td><td class="mono">${API.esc(r.kpi_code)}</td><td class="mono">${API.esc(r.period_key)}</td>
                <td class="num">${r.target_value ?? '-'}</td><td class="num">${r.actual_value ?? '-'}</td>
                <td class="num">${r.achievement_pct !== null && r.achievement_pct !== undefined ? this.ragBadge(r.rag_status, r.achievement_pct) : '-'}</td>
                <td><span class="badge ${r.action === 'ERROR' ? 'badge-red' : 'badge-green'}">${r.action}</span></td>
                <td class="muted" style="font-size:11px">${API.esc((r.errors || []).join('; '))}</td>
              </tr>`).join('');

        area.innerHTML = `
          <div class="btn-group" style="margin:8px 0">
            <span class="badge badge-blue">Total: ${prev.total_rows}</span>
            <span class="badge badge-green">Valid: ${prev.valid_count}</span>
            <span class="badge ${prev.error_count ? 'badge-red' : 'badge-gray'}">Error: ${prev.error_count}</span>
          </div>
          <div class="table-wrap" style="max-height:280px;overflow:auto"><table>
            <thead><tr>${isTargets
              ? '<th>Baris</th><th>Kode</th><th>Nama</th><th>Posisi</th><th class="num">Bobot</th><th class="num">Target</th><th>Aksi</th><th>Catatan</th>'
              : '<th>Baris</th><th>KPI</th><th>Periode</th><th class="num">Target</th><th class="num">Aktual</th><th class="num">Skor</th><th>Aksi</th><th>Catatan</th>'}</tr></thead>
            <tbody>${rowsHtml}</tbody>
          </table></div>
        `;
        document.getElementById('btn-kpi-imp-commit').classList.toggle('hidden', prev.valid_count === 0);
      } catch (err) {
        area.innerHTML = `<div class="form-error">${API.esc(err.message)}</div>`;
      }
    });

    document.getElementById('btn-kpi-imp-commit').addEventListener('click', async () => {
      if (!lastPayload) return;
      try {
        const res = await API.post(`/api/kpi/import/${mode}/commit`, lastPayload);
        App.closeModal();
        API.toast(isTargets
          ? `Import Target selesai: ${res.created} baru, ${res.updated} update, ${res.skipped} dilewati.`
          : `Import Realisasi selesai: ${res.saved} tersimpan, ${res.skipped} dilewati.`);
        this.render(rootContainer);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  }
};
