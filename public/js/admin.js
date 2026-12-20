/* Admin: User Management (RBAC + Scope) & Audit Log */
window.AdminView = {
  tab: 'audit',

  async render(container) {
    const canUsers = App.can('manage_users');
    if (!canUsers) this.tab = 'audit';

    container.innerHTML = `
      <div class="tabs">
        ${canUsers ? `<button class="tab-btn ${this.tab === 'users' ? 'active' : ''}" data-tab="users">Manajemen User &amp; Scope</button>` : ''}
        <button class="tab-btn ${this.tab === 'audit' ? 'active' : ''}" data-tab="audit">Audit Log</button>
      </div>
      <div id="admin-body"></div>
    `;
    container.querySelectorAll('.tab-btn').forEach((btn) => {
      btn.addEventListener('click', () => { this.tab = btn.dataset.tab; this.render(container); });
    });

    const body = document.getElementById('admin-body');
    if (this.tab === 'users' && canUsers) await this.renderUsers(body);
    else await this.renderAudit(body);
  },

  async renderUsers(body) {
    const [uRes, posRes] = await Promise.all([API.get('/api/users'), API.get('/api/positions')]);
    const items = uRes.items || [];
    const roles = uRes.roles || {};
    const positions = posRes.items || [];

    body.innerHTML = `
      <div class="card">
        <div class="card-header">
          <h3 class="card-title">Pengguna, Role &amp; Cakupan Data (4-Level Lokasi)</h3>
          <button class="btn btn-primary btn-sm" id="btn-user-add">+ Tambah User</button>
        </div>
        <div class="table-wrap"><table>
          <thead><tr><th>Username</th><th>Nama</th><th>Role</th><th>Scope Lokasi</th><th>Status</th><th></th></tr></thead>
          <tbody>${items.map((u) => `
            <tr>
              <td class="mono"><strong>${API.esc(u.username)}</strong></td>
              <td>${API.esc(u.full_name)}<div class="muted" style="font-size:11px">${API.esc(u.email || '')}</div></td>
              <td><span class="badge badge-blue">${API.esc(u.role_label)}</span></td>
              <td class="muted" style="font-size:12px">${(u.scopes || []).length ? u.scopes.map((s) => API.esc([s.region, s.mitra, s.company, s.district].filter(Boolean).join(' / '))).join('; ') : 'Semua Lokasi'}</td>
              <td><span class="badge ${u.is_active ? 'badge-green' : 'badge-gray'}">${u.is_active ? 'Aktif' : 'Nonaktif'}</span></td>
              <td><button class="btn btn-secondary btn-sm" data-edit-user="${u.id}">Edit</button></td>
            </tr>`).join('')}
          </tbody>
        </table></div>
      </div>
    `;
    document.getElementById('btn-user-add').addEventListener('click', () => this.openUserModal(null, roles, positions, body));
    body.querySelectorAll('[data-edit-user]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const u = items.find((x) => x.id === Number(btn.dataset.editUser));
        this.openUserModal(u, roles, positions, body);
      });
    });
  },

  openUserModal(u, roles, positions, body) {
    const isEdit = !!u;
    const roleOpts = Object.entries(roles).map(([k, v]) => `<option value="${k}" ${u?.role === k ? 'selected' : ''}>${API.esc(v)}</option>`).join('');
    const posOpts = '<option value="">— Tanpa Posisi —</option>' + positions.map((p) => `<option value="${p.id}" ${u?.position_id === p.id ? 'selected' : ''}>${API.esc(p.title)}</option>`).join('');
    const sc = (u?.scopes && u.scopes[0]) || {};

    App.openModal(isEdit ? `Edit User ${u.username}` : 'Tambah User Baru', `
      <form id="user-form" class="form-grid">
        <label><span>Username</span><input name="username" value="${API.esc(u?.username || '')}" ${isEdit ? 'disabled' : 'required'}></label>
        <label><span>${isEdit ? 'Password Baru (kosong = tetap)' : 'Password'}</span><input name="password" type="password" ${isEdit ? '' : 'required'}></label>
        <label class="full"><span>Nama Lengkap</span><input name="full_name" value="${API.esc(u?.full_name || '')}" required></label>
        <label><span>Email</span><input name="email" value="${API.esc(u?.email || '')}"></label>
        <label><span>Role</span><select name="role">${roleOpts}</select></label>
        <label class="full"><span>Posisi (untuk Subtree Scope)</span><select name="position_id">${posOpts}</select></label>
        <label><span>Scope Region (opsional)</span><input name="sc_region" value="${API.esc(sc.region || '')}" placeholder="Sumatra"></label>
        <label><span>Scope Mitra</span><input name="sc_mitra" value="${API.esc(sc.mitra || '')}"></label>
        <label><span>Scope Company</span><input name="sc_company" value="${API.esc(sc.company || '')}"></label>
        <label><span>Scope District</span><input name="sc_district" value="${API.esc(sc.district || '')}"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-user-save">Simpan</button>
    `);

    document.getElementById('btn-user-save').addEventListener('click', async () => {
      const f = document.getElementById('user-form');
      const scopes = (f.sc_region.value || f.sc_mitra.value || f.sc_company.value || f.sc_district.value)
        ? [{ region: f.sc_region.value, mitra: f.sc_mitra.value, company: f.sc_company.value, district: f.sc_district.value }]
        : [];
      const payload = {
        full_name: f.full_name.value, email: f.email.value, role: f.role.value,
        position_id: f.position_id.value || null, scopes
      };
      if (f.password.value) payload.password = f.password.value;
      try {
        if (isEdit) await API.put(`/api/users/${u.id}`, payload);
        else { payload.username = f.username.value; await API.post('/api/users', payload); }
        App.closeModal();
        API.toast('User disimpan.');
        this.renderUsers(body);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  async renderAudit(body) {
    const res = await API.get('/api/audit-logs?limit=150');
    const items = res.items || [];
    body.innerHTML = `
      <div class="card">
        <div class="card-header"><h3 class="card-title">Jejak Audit (150 aktivitas terakhir)</h3></div>
        <div class="table-wrap"><table>
          <thead><tr><th>Waktu (UTC)</th><th>Aktor</th><th>Aksi</th><th>Entitas</th><th>Ringkasan</th></tr></thead>
          <tbody>${items.map((a) => `
            <tr>
              <td class="mono muted" style="white-space:nowrap">${API.esc(a.created_at)}</td>
              <td>${API.esc(a.actor_username)}</td>
              <td><span class="badge ${a.action === 'DELETE' ? 'badge-red' : (a.action === 'CREATE' ? 'badge-green' : 'badge-gray')}">${API.esc(a.action)}</span></td>
              <td class="mono">${API.esc(a.entity_type)}${a.entity_id ? '#' + API.esc(a.entity_id) : ''}</td>
              <td>${API.esc(a.summary || '')}</td>
            </tr>`).join('') || '<tr><td colspan="5" class="muted">Belum ada log.</td></tr>'}
          </tbody>
        </table></div>
      </div>
    `;
  }
};
