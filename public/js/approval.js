/* M9: Approval Workflow Inbox & Timeline Tracking */
window.ApprovalView = {
  tab: 'inbox',

  statusBadge(st) {
    const map = {
      APPROVED: 'badge-green',
      IN_REVIEW: 'badge-blue',
      SUBMITTED: 'badge-blue',
      PENDING: 'badge-amber',
      WAITING: 'badge-gray',
      REVISION: 'badge-amber',
      REJECTED: 'badge-red',
      DRAFT: 'badge-gray'
    };
    return `<span class="badge ${map[st] || 'badge-gray'}">${API.esc(st)}</span>`;
  },

  async render(container) {
    const [inboxRes, allRes] = await Promise.all([
      API.get('/api/approvals?scope=inbox'),
      API.get('/api/approvals?scope=' + (this.tab === 'mine' ? 'mine' : 'all'))
    ]);
    const inboxCount = inboxRes.pending_count || 0;
    const list = this.tab === 'inbox' ? (inboxRes.items || []) : (allRes.items || []);

    App.updateApprovalBadge(inboxCount);

    container.innerHTML = `
      <div class="tabs">
        <button class="tab-btn ${this.tab === 'inbox' ? 'active' : ''}" data-tab="inbox">Menunggu Saya (${inboxCount})</button>
        <button class="tab-btn ${this.tab === 'mine' ? 'active' : ''}" data-tab="mine">Pengajuan Saya</button>
        <button class="tab-btn ${this.tab === 'all' ? 'active' : ''}" data-tab="all">Semua Dokumen</button>
      </div>
      <div class="card">
        <div class="card-header">
          <h3 class="card-title">${this.tab === 'inbox' ? 'Inbox Persetujuan Menunggu Aksi Anda' : (this.tab === 'mine' ? 'Daftar Pengajuan Saya' : 'Tracking Semua Approval Dokumen')}</h3>
          <span class="muted" style="font-size:12px">Aturan limit &amp; SLA mengikuti Master Matriks Limit Approval.</span>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>No. Request</th><th>Dokumen</th><th>Pengaju</th><th>Tahap Saat Ini</th><th>Status</th><th>Diajukan</th><th></th></tr></thead>
          <tbody>
            ${list.map((r) => `
              <tr>
                <td class="mono"><strong>${API.esc(r.request_no)}</strong></td>
                <td>
                  <strong>${API.esc(r.title)}</strong>
                  <div class="muted" style="font-size:11px">${API.esc(r.doc_type)}${r.amount > 0 ? ' · ' + API.fmtRp(r.amount) : ''}</div>
                </td>
                <td>${API.esc(r.requester_name || '-')}<div class="muted" style="font-size:11px">${API.esc(r.requester_position_title || '')}</div></td>
                <td style="font-size:12px">${r.current_step ? API.esc(r.current_step.step_label) : '<span class="muted">Selesai</span>'}</td>
                <td>${this.statusBadge(r.status)}</td>
                <td class="mono muted" style="font-size:11px">${API.esc(r.submitted_at || '-')}</td>
                <td>
                  <button class="btn ${r.can_act ? 'btn-primary' : 'btn-secondary'} btn-sm" data-open-ap="${r.id}">
                    ${r.can_act ? 'Proses' : 'Detail'}
                  </button>
                </td>
              </tr>
            `).join('') || '<tr><td colspan="7" class="muted">Tidak ada dokumen pada tab ini.</td></tr>'}
          </tbody>
        </table></div>
      </div>
    `;

    container.querySelectorAll('.tab-btn').forEach((btn) => {
      btn.addEventListener('click', () => { this.tab = btn.dataset.tab; this.render(container); });
    });
    container.querySelectorAll('[data-open-ap]').forEach((btn) => {
      btn.addEventListener('click', () => this.openDetailDrawer(Number(btn.dataset.openAp), () => this.render(container)));
    });
  },

  async openDetailDrawer(requestId, onUpdated) {
    const res = await API.get(`/api/approvals/${requestId}`);
    const r = res.item;

    const stepsHtml = (r.steps || []).map((s) => `
      <div class="timeline-item st-${API.esc(s.status)}">
        <div class="tl-dot"></div>
        <div class="tl-content">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:8px">
            <strong>${s.step_order}. ${API.esc(s.step_label)}</strong>
            ${this.statusBadge(s.status)}
          </div>
          ${s.acted_by_name ? `<div class="muted" style="font-size:12px">Oleh: ${API.esc(s.acted_by_name)} · ${API.esc(s.acted_at || '')}</div>` : ''}
          ${s.comment ? `<div class="tl-comment">"${API.esc(s.comment)}"</div>` : ''}
        </div>
      </div>
    `).join('');

    const actionsHtml = (r.actions || []).map((a) => `
      <div style="font-size:12px;padding:6px 0;border-bottom:1px solid var(--border)">
        <span class="badge badge-gray">${API.esc(a.action)}</span>
        <strong>${API.esc(a.actor_name)}</strong>
        <span class="mono muted" style="font-size:11px">· ${API.esc(a.created_at)}</span>
        ${a.comment ? `<div class="muted" style="margin-top:2px">${API.esc(a.comment)}</div>` : ''}
      </div>
    `).join('');

    App.openDrawer(r.request_no, `
      <div style="margin-bottom:12px">
        ${this.statusBadge(r.status)}
        <span class="badge badge-blue">${API.esc(r.doc_type)}</span>
      </div>
      <h4 style="margin:0 0 6px">${API.esc(r.title)}</h4>
      <p class="muted" style="margin:0 0 12px;font-size:13px">${API.esc(r.summary || '')}</p>
      <dl class="kv">
        <dt>Pengaju</dt><dd>${API.esc(r.requester_name || '-')}</dd>
        <dt>Lokasi</dt><dd>${API.esc([r.region, r.district].filter(Boolean).join(' / ') || '-')}</dd>
        <dt>SLA Due (UTC)</dt><dd class="mono">${API.esc(r.sla_due_at || '-')}</dd>
      </dl>

      ${r.can_act ? `
        <div style="background:var(--primary-soft);border:1px solid #b8d9c8;border-radius:8px;padding:12px;margin-bottom:16px">
          <div style="font-weight:700;margin-bottom:8px;color:var(--primary)">Tindakan Anda (${API.esc(r.current_step?.step_label || '')})</div>
          <label style="margin-bottom:8px"><span>Komentar (wajib untuk Revisi / Tolak)</span><textarea id="ap-comment" placeholder="Tulis catatan persetujuan atau alasan revisi..."></textarea></label>
          <div class="btn-group">
            <button class="btn btn-primary btn-sm" data-act="APPROVE">Setujui (Approve)</button>
            <button class="btn btn-secondary btn-sm" data-act="REVISION">Minta Revisi</button>
            <button class="btn btn-danger btn-sm" data-act="REJECT">Tolak (Reject)</button>
          </div>
        </div>
      ` : ''}

      <h4 style="margin:14px 0 8px">Alur Persetujuan (Bawah → Atas)</h4>
      <div class="timeline">${stepsHtml}</div>

      <h4 style="margin:16px 0 6px">Riwayat Aksi</h4>
      <div>${actionsHtml || '<div class="muted">Belum ada riwayat.</div>'}</div>
    `);

    if (r.can_act) {
      document.querySelectorAll('#drawer-body [data-act]').forEach((btn) => {
        btn.addEventListener('click', async () => {
          const action = btn.dataset.act;
          const comment = document.getElementById('ap-comment').value.trim();
          try {
            const out = await API.post(`/api/approvals/${r.id}/act`, { action, comment });
            App.updateApprovalBadge(out.pending_count || 0);
            API.toast(`Aksi ${action} berhasil dicatat.`);
            App.closeDrawer();
            if (onUpdated) onUpdated();
          } catch (err) { API.toast(err.message, 'error'); }
        });
      });
    }
  }
};
