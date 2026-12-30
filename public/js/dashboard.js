/* Executive Dashboard Overview View (Integrated M1-M8: Manning, KPI, Budget, PR/PO, Assets, Approvals) */
window.DashboardView = {
  filterState: { region: '', mitra: '', company: '', district: '' },

  async render(container) {
    container.innerHTML = `
      <div id="dash-loc-filter" class="filter-bar"></div>
      <div id="dash-body"><div class="card muted">Memuat Dashboard Eksekutif...</div></div>
    `;
    await App.renderLocationFilter(document.getElementById('dash-loc-filter'), this.filterState, () => this.loadBody());
    await this.loadBody();
  },

  async loadBody() {
    const data = await API.get('/api/dashboard' + API.qs({ ...this.filterState, fiscal_year: 2026 }));
    const t = data.manning.totals;
    const kpi = (data.kpi_summary && data.kpi_summary.overall) || {};
    const bdg = (data.budget_summary && data.budget_summary.totals) || {};
    const pr = data.pr_summary || {};
    const ast = (data.asset_summary && data.asset_summary.totals) || {};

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

    const bdgDeptRows = ((data.budget_summary && data.budget_summary.by_department) || []).map((d) => `
      <tr>
        <td><strong>${API.esc(d.dept_name)}</strong></td>
        <td class="num">${API.fmtRp(d.annual_budget)}</td>
        <td class="num">${API.fmtRp(d.committed_amount)}</td>
        <td class="num">${API.fmtRp(d.actual_amount)}</td>
        <td class="num"><span class="badge ${d.utilization_pct > 100 ? 'badge-red' : 'badge-green'}">${d.utilization_pct}%</span></td>
      </tr>
    `).join('');

    const astCatRows = ((data.asset_summary && data.asset_summary.by_category) || []).map((c) => `
      <tr>
        <td><strong>${API.esc(c.category_name)}</strong></td>
        <td class="num">${c.count}</td>
        <td class="num">${API.fmtRp(c.total_cost)}</td>
        <td class="num">${API.fmtRp(c.book_value)}</td>
        <td class="num">${c.calib_overdue > 0 ? `<span class="badge badge-red">${c.calib_overdue} Overdue</span>` : '<span class="badge badge-green">OK</span>'}</td>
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

    const kpiScore = kpi.avg_score != null ? Number(kpi.avg_score).toFixed(1) : '—';
    const kpiRag = kpi.rag_status || 'GRAY';
    const kpiCls = kpiRag === 'GREEN' ? 'primary' : (kpiRag === 'YELLOW' ? 'warn' : '');

    document.getElementById('dash-body').innerHTML = `
      ${data.profile ? `
        <div class="vision-banner">
          <div class="vision-label">Visi ${API.esc(data.profile.division_name)} — FY ${data.profile.fiscal_year}</div>
          <div class="vision-text">${API.esc(data.profile.vision)}</div>
        </div>` : ''}

      <div class="grid grid-4" style="margin-bottom:16px">
        <div class="kpi-card primary">
          <div class="kpi-label">Manning Fill Rate</div>
          <div class="kpi-value">${t.fill_rate_pct}%</div>
          <div class="kpi-sub">${t.actual_hc} / ${t.standard_hc} HC · Vacant ${t.vacant_hc} (${t.critical_vacant} kritikal)</div>
        </div>
        <div class="kpi-card ${kpiCls}">
          <div class="kpi-label">Skor KPI Divisi (YTD)</div>
          <div class="kpi-value">${kpiScore}%</div>
          <div class="kpi-sub">Hijau ${kpi.green_count || 0} · Kuning ${kpi.yellow_count || 0} · Merah ${kpi.red_count || 0}</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Serapan Budget FY 2026</div>
          <div class="kpi-value">${bdg.utilization_pct || 0}%</div>
          <div class="kpi-sub">Pagu ${API.fmtRp(bdg.annual_budget || 0)} · PR Khusus: ${pr.special_prs || 0}</div>
        </div>
        <div class="kpi-card ${(ast.calib_overdue || 0) > 0 ? 'warn' : ''}">
          <div class="kpi-label">Aset Planning &amp; Kalibrasi</div>
          <div class="kpi-value">${ast.total_count || 0} Unit</div>
          <div class="kpi-sub">${API.fmtRp(ast.total_cost || 0)} · Overdue Kalibrasi: <strong>${ast.calib_overdue || 0}</strong></div>
        </div>
      </div>

      ${data.pending_approvals > 0 ? `
        <div class="card" style="background:#fffbeb;border-color:#fde68a;margin-bottom:16px;padding:12px 16px;display:flex;justify-content:space-between;align-items:center">
          <div><strong>${data.pending_approvals} pengajuan</strong> menunggu persetujuan Anda di Approval Inbox.</div>
          <a href="#approval" class="btn btn-primary btn-sm">Buka Approval Inbox</a>
        </div>` : ''}

      <div class="grid grid-2" style="margin-bottom:16px">
        <div class="card">
          <div class="card-header">
            <h3 class="card-title">Manning per Department</h3>
            <a href="#manning" class="btn btn-secondary btn-sm">Detail &amp; Kalkulator</a>
          </div>
          ${deptBars}
        </div>
        <div class="card">
          <div class="card-header">
            <h3 class="card-title">Serapan Budget Capex &amp; Opex per Department</h3>
            <a href="#budget" class="btn btn-secondary btn-sm">Buka Budget</a>
          </div>
          <div class="table-wrap"><table>
            <thead><tr><th>Dept</th><th class="num">Pagu</th><th class="num">Committed</th><th class="num">Actual</th><th class="num">%</th></tr></thead>
            <tbody>${bdgDeptRows || '<tr><td colspan="5" class="muted">Belum ada data budget.</td></tr>'}</tbody>
          </table></div>
        </div>
      </div>

      <div class="card" style="margin-bottom:16px">
        <div class="card-header">
          <h3 class="card-title">Ringkasan Aset Planning per Kategori (Master Dinamis)</h3>
          <a href="#assets" class="btn btn-secondary btn-sm">Buka Monitoring Aset</a>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Kategori Aset</th><th class="num">Unit</th><th class="num">Nilai Perolehan</th><th class="num">Nilai Buku</th><th class="num">Kalibrasi</th></tr></thead>
          <tbody>${astCatRows || '<tr><td colspan="5" class="muted">Belum ada aset pada filter ini.</td></tr>'}</tbody>
        </table></div>
      </div>

      ${auditHtml}
    `;
  }
};
