/* Main SPA router, auth shell, modal/drawer, and 4-level cascading location filter */
window.App = {
  user: null,
  currentView: 'dashboard',

  can(perm) {
    return !!(this.user && this.user.permissions && this.user.permissions[perm]);
  },

  async init() {
    document.getElementById('login-form').addEventListener('submit', (e) => this.handleLogin(e));
    document.querySelectorAll('[data-fill]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const [u, p] = btn.dataset.fill.split(':');
        document.getElementById('login-username').value = u;
        document.getElementById('login-password').value = p;
      });
    });
    document.getElementById('btn-logout').addEventListener('click', () => this.handleLogout());
    document.getElementById('btn-toggle-sidebar').addEventListener('click', () => {
      document.getElementById('sidebar').classList.toggle('open');
    });
    document.getElementById('modal-close').addEventListener('click', () => this.closeModal());
    document.getElementById('modal-backdrop').addEventListener('click', (e) => {
      if (e.target.id === 'modal-backdrop') this.closeModal();
    });
    document.getElementById('drawer-close').addEventListener('click', () => this.closeDrawer());
    document.getElementById('drawer-backdrop').addEventListener('click', (e) => {
      if (e.target.id === 'drawer-backdrop') this.closeDrawer();
    });

    window.addEventListener('hashchange', () => this.routeFromHash());

    if (API.getToken()) {
      try {
        const me = await API.get('/api/auth/me');
        this.user = me.user;
        this.showApp();
      } catch (_) {
        this.showLogin();
      }
    } else {
      this.showLogin();
    }
  },

  showLogin() {
    document.getElementById('app-shell').classList.add('hidden');
    document.getElementById('login-screen').classList.remove('hidden');
  },

  showApp() {
    document.getElementById('login-screen').classList.add('hidden');
    document.getElementById('app-shell').classList.remove('hidden');
    document.getElementById('user-name').textContent = this.user.full_name;
    document.getElementById('user-role').textContent = this.user.role_label;
    document.getElementById('user-avatar').textContent = (this.user.full_name || 'U').slice(0, 1).toUpperCase();

    document.querySelectorAll('[data-perm]').forEach((el) => {
      el.classList.toggle('hidden', !this.can(el.dataset.perm));
    });

    const scopeEl = document.getElementById('scope-indicator');
    if (this.user.scopes && this.user.scopes.length > 0) {
      const sc = this.user.scopes[0];
      scopeEl.textContent = `Scope: ${[sc.region, sc.company, sc.district].filter(Boolean).join(' / ')}`;
      scopeEl.classList.remove('hidden');
    } else {
      scopeEl.classList.add('hidden');
    }

    this.refreshApprovalBadge();
    if (window.AiAssistant) window.AiAssistant.init();
    this.routeFromHash();
  },

  async refreshApprovalBadge() {
    try {
      const res = await API.get('/api/approvals/pending-count');
      this.updateApprovalBadge(res.count || 0);
    } catch (_) {}
  },

  updateApprovalBadge(count) {
    const el = document.getElementById('nav-approval-badge');
    if (!el) return;
    const n = Number(count || 0);
    el.textContent = String(n);
    el.classList.toggle('hidden', n <= 0);
  },

  async handleLogin(e) {
    e.preventDefault();
    const errEl = document.getElementById('login-error');
    errEl.classList.add('hidden');
    try {
      const res = await API.post('/api/auth/login', {
        username: document.getElementById('login-username').value.trim(),
        password: document.getElementById('login-password').value
      });
      API.setToken(res.token);
      this.user = res.user;
      this.showApp();
    } catch (err) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  },

  async handleLogout() {
    try { await API.post('/api/auth/logout'); } catch (_) {}
    API.setToken('');
    this.user = null;
    this.showLogin();
  },

  routeFromHash() {
    const raw = (location.hash || '#dashboard').replace('#', '');
    const view = raw || 'dashboard';
    this.navigate(view);
  },

  async navigate(view) {
    this.currentView = view;
    document.querySelectorAll('#sidebar-nav .nav-item[data-view]').forEach((a) => {
      a.classList.toggle('active', a.dataset.view === view);
    });
    document.getElementById('sidebar').classList.remove('open');

    const meta = {
      dashboard: ['Dashboard', 'Ringkasan organisasi & manning Planning Division HTI'],
      profile: ['Profil Divisi & Visi Misi', 'Visi, misi, nilai, dan objektif strategis tahunan'],
      org: ['Struktur Organisasi & OChart', 'Division → 5 Department → Sub Dept → Section & Posisi'],
      manning: ['Standard Manning & Gap', 'Perbandingan formasi standar vs aktual manpower'],
      employees: ['Aktual Man Power', 'Direktori lengkap karyawan divisi Planning + Import Excel/CSV'],
      charter: ['Role Charter & Job Description', 'Integrasi JD cascading dari Division Head sampai bawah'],
      approval: ['Approval Inbox & Tracking', 'Persetujuan dokumen berjenjang (bawah → atas)'],
      kpi: ['KPI Management & Cascading', 'Target KPI tahunan, cascading, tracking realisasi & scorecard'],
      budget: ['Budget Capex & Opex', 'Penyusunan pagu tahunan/bulanan, serapan real-time & import Excel/CSV'],
      procurement: ['PR / PO & Pengajuan Khusus', 'Purchase Request sesuai budget, pengajuan khusus non/over-budget & tracking PO'],
      assets: ['Monitoring Aset Planning', 'Register aset, jadwal kalibrasi/maintenance, mutasi approval & integrasi PO Capex'],
      development: ['People Development & Succession', 'Plan suksesor, standard kompetensi (1–5), assessment & 9-Box, serta training/IDP'],
      master: ['Master Data', 'Lokasi 4-level, Grade Band 1–20, Matriks Limit Approval & Kategori Aset'],
      admin: ['User & Audit Log', 'Manajemen pengguna, RBAC/scope lokasi, dan jejak audit']
    }[view] || ['Dashboard', ''];

    document.getElementById('page-title').textContent = meta[0];
    document.getElementById('page-subtitle').textContent = meta[1];

    const container = document.getElementById('content');
    container.innerHTML = '<div class="card muted">Memuat data...</div>';

    try {
      if (view === 'dashboard') await DashboardView.render(container);
      else if (view === 'profile') await ProfileView.render(container);
      else if (view === 'org') await OrgView.render(container);
      else if (view === 'manning') await ManpowerView.renderManning(container);
      else if (view === 'employees') await ManpowerView.renderEmployees(container);
      else if (view === 'charter') await CharterView.render(container);
      else if (view === 'approval') await ApprovalView.render(container);
      else if (view === 'kpi') await KpiView.render(container);
      else if (view === 'budget') await BudgetView.render(container);
      else if (view === 'procurement') await ProcurementView.render(container);
      else if (view === 'assets') await AssetsView.render(container);
      else if (view === 'development') await DevelopmentView.render(container);
      else if (view === 'master') await MasterView.render(container);
      else if (view === 'admin') await AdminView.render(container);
      else await DashboardView.render(container);
    } catch (err) {
      container.innerHTML = `<div class="card form-error">Gagal memuat halaman: ${API.esc(err.message)}</div>`;
    }
  },

  // Reusable 4-level cascading location filter (Region -> Mitra -> Company -> District)
  async renderLocationFilter(mountEl, state, onChange) {
    const opts = await API.get('/api/locations/filters' + API.qs({
      region: state.region, mitra: state.mitra, company: state.company
    }));
    const mkOpts = (arr, cur, allLabel) =>
      `<option value="">${allLabel}</option>` + arr.map((v) =>
        `<option value="${API.esc(v)}" ${v === cur ? 'selected' : ''}>${API.esc(v)}</option>`
      ).join('');

    mountEl.innerHTML = `
      <label><span>Region</span><select data-lvl="region">${mkOpts(opts.regions, state.region, 'Semua Region')}</select></label>
      <label><span>Mitra</span><select data-lvl="mitra">${mkOpts(opts.mitras, state.mitra, 'Semua Mitra')}</select></label>
      <label><span>Company</span><select data-lvl="company">${mkOpts(opts.companies, state.company, 'Semua Company')}</select></label>
      <label><span>District</span><select data-lvl="district">${mkOpts(opts.districts, state.district, 'Semua District')}</select></label>
    `;

    mountEl.querySelectorAll('select').forEach((sel) => {
      sel.addEventListener('change', async () => {
        const lvl = sel.dataset.lvl;
        state[lvl] = sel.value;
        if (lvl === 'region') { state.mitra = ''; state.company = ''; state.district = ''; }
        if (lvl === 'mitra') { state.company = ''; state.district = ''; }
        if (lvl === 'company') { state.district = ''; }
        await this.renderLocationFilter(mountEl, state, onChange);
        onChange();
      });
    });
  },

  openModal(title, bodyHtml, footerHtml = '', wide = false) {
    document.getElementById('modal-title').textContent = title;
    document.getElementById('modal-body').innerHTML = bodyHtml;
    document.getElementById('modal-footer').innerHTML = footerHtml;
    document.getElementById('modal-box').classList.toggle('wide', !!wide);
    document.getElementById('modal-backdrop').classList.remove('hidden');
  },

  closeModal() {
    document.getElementById('modal-backdrop').classList.add('hidden');
  },

  openDrawer(title, bodyHtml) {
    document.getElementById('drawer-title').textContent = title;
    document.getElementById('drawer-body').innerHTML = bodyHtml;
    document.getElementById('drawer-backdrop').classList.remove('hidden');
  },

  closeDrawer() {
    document.getElementById('drawer-backdrop').classList.add('hidden');
  }
};

document.addEventListener('DOMContentLoaded', () => App.init());
