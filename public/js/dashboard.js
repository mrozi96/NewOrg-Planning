/* Dashboard Overview View */
window.DashboardView = {
  filterState: { region: '', mitra: '', company: '', district: '' },

  async render(container) {
    container.innerHTML = `
      <div id="dash-loc-filter" class="filter-bar"></div>
      <div id="dash-body"><div class="card muted">Memuat ringkasan...</div></div>
    `;
    await App.renderLocationFilter(document.getElementById('dash-loc-filter'), this.filterState, () => this.loadBody());
    await this.loadBody();
  },

  async loadBody() {
    const data = await API.get('/api/dashboard' + API.qs({ ...this.filterState, fiscal_year: 2026 }));
    const t = data.manning.totals;
    const fillClass = t.fill_rate_pct >= 90 ? '' : (t.fill_rate_pct >= 70 ? 'warn' : 'danger');
    const orgCounts = data.org_counts || {};
    const depts = data.manning.by_department || [];

    const deptBars = depts.map((d) => {
      const cls = d.fill_rate_pct >= 90 ? '' : (d.fill_rate_pct >= 70 ? 'warn' : 'danger');
      return `
        <div class="bar-row">
          <div class="bar-meta">
            <strong>${API.esc(d.dept_full_name)}</strong>
            <span>${d.actual_hc} / ${d.standard_hc} HC (${d.fill_rate_pct}%) ${d.vacant_hc > 0 ? `<span class="badge badge-amber">Vacant ${d.vacant_hc}</span>` : `<span class="badge badge-green">Full</span>`}</span>
          </div>
          <div class="bar-track"><div class="bar-fill ${cls}" style="width:${Math.min(100, d.fill_rate_pct)}%"></div></div>
        </div>
      `;
    }).join('') || '<div class="muted">Belum ada data departemen pada filter ini.</div>';

    const levelRows = (data.manning.by_level || []).map((l) => `
      <tr>
        <td><span class="badge badge-blue">${API.esc(l.position_level)}</span></td>
        <td class="num">${l.standard_hc}</td>
        <td class="num">${l.actual_hc}</td>
        <td class="num">${l.gap < 0 ? `<span class="badge badge-amber">${l.gap}</span>` : (l.gap > 0 ? `<span class="badge badge-blue">+${l.gap}</span>` : '0')}</td>
      </tr>
    `).join('');

    const auditHtml = (data.recent_audits || []).length ? `
      <div class="card">
        <div class="card-header"><h3 class="card-title">Aktivitas Terbaru (Audit Log)</h3><a href="#admin" class="btn btn-secondary btn-sm">Lihat Semua</a></div>
        <div class="table-wrap"><table>
          <thead><tr><th>Waktu</th><th>Aktor</th><th>Aksi</th><th>Ringkasan</th></tr></thead>
          <tbody>${data.recent_audits.map((a) => `
            <tr>
              <td class="mono muted">${API.esc(a.created_at)}</td>
              <td>${API.esc(a.actor_username)}</td>
              <td><span class="badge badge-gray">${API.esc(a.action)}</span></td>
              <td>${API.esc(a.summary || a.entity_type)}</td>
            </tr>`).join('')}
          </tbody>
        </table></div>
      </div>` : '';

    document.getElementById('dash-body').innerHTML = `
      ${data.profile ? `
        <div class="vision-banner">
          <div class="vision-label">Visi ${API.esc(data.profile.division_name)} — FY ${data.profile.fiscal_year}</div>
          <div class="vision-text">${API.esc(data.profile.vision)}</div>
        </div>` : ''}

      <div class="grid grid-4" style="margin-bottom:16px">
        <div class="kpi-card primary">
          <div class="kpi-label">Fill Rate Manpower</div>
          <div class="kpi-value">${t.fill_rate_pct}%</div>
          <div class="kpi-sub">${t.actual_hc} terisi dari ${t.standard_hc} formasi</div>
        </div>
        <div class="kpi-card warn">
          <div class="kpi-label">Vacant / Kekosongan</div>
          <div class="kpi-value">${t.vacant_hc}</div>
          <div class="kpi-sub">${t.critical_vacant} posisi kritikal kosong</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Struktur Organisasi</div>
          <div class="kpi-value">${orgCounts.DEPARTMENT || 0} Dept</div>
          <div class="kpi-sub">${orgCounts.SUB_DEPARTMENT || 0} Sub Dept · ${orgCounts.SECTION || 0} Section</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Posisi &amp; Lokasi Aktif</div>
          <div class="kpi-value">${t.position_count}</div>
          <div class="kpi-sub">${data.location_count} lokasi (HQ / Region / Distrik)</div>
        </div>
      </div>

      <div class="grid grid-2">
        <div class="card">
          <div class="card-header">
            <h3 class="card-title">Manning per Department</h3>
            <a href="#manning" class="btn btn-secondary btn-sm">Detail Gap</a>
          </div>
          ${deptBars}
          <div class="bar-track" style="height:4px;margin-top:12px"><div class="bar-fill ${fillClass}" style="width:${Math.min(100, t.fill_rate_pct)}%"></div></div>
        </div>
        <div class="card">
          <div class="card-header">
            <h3 class="card-title">Manning per Level Jabatan</h3>
            <a href="#org" class="btn btn-secondary btn-sm">Buka OChart</a>
          </div>
          <div class="table-wrap"><table>
            <thead><tr><th>Level</th><th class="num">Std</th><th class="num">Akt</th><th class="num">Gap</th></tr></thead>
            <tbody>${levelRows || '<tr><td colspan="4" class="muted">Tidak ada data.</td></tr>'}</tbody>
          </table></div>
        </div>
      </div>
      ${auditHtml}
    `;
  }
};
