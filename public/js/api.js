/* API client & UI helpers for NewOrg-Planning */
window.API = {
  tokenKey: 'neworg_token',

  getToken() {
    return localStorage.getItem(this.tokenKey) || '';
  },

  setToken(token) {
    if (token) localStorage.setItem(this.tokenKey, token);
    else localStorage.removeItem(this.tokenKey);
  },

  async request(method, path, body = null) {
    const headers = { 'Accept': 'application/json' };
    const tok = this.getToken();
    if (tok) headers['Authorization'] = `Bearer ${tok}`;
    const opts = { method, headers };
    if (body !== null) {
      headers['Content-Type'] = 'application/json';
      opts.body = JSON.stringify(body);
    }
    const res = await fetch(path, opts);
    const text = await res.text();
    let data = {};
    try { data = text ? JSON.parse(text) : {}; } catch (_) { data = { raw: text }; }
    if (!res.ok) {
      if (res.status === 401 && path !== '/api/auth/login') {
        this.setToken('');
        window.App && window.App.showLogin();
      }
      const err = new Error(data.error || `HTTP ${res.status}`);
      err.status = res.status;
      throw err;
    }
    return data;
  },

  get(path) { return this.request('GET', path); },
  post(path, body) { return this.request('POST', path, body); },
  put(path, body) { return this.request('PUT', path, body); },
  del(path) { return this.request('DELETE', path); },

  qs(params) {
    const sp = new URLSearchParams();
    Object.entries(params || {}).forEach(([k, v]) => {
      if (v !== undefined && v !== null && String(v).trim() !== '') sp.set(k, v);
    });
    const s = sp.toString();
    return s ? `?${s}` : '';
  },

  esc(str) {
    return String(str ?? '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  },

  fmtNum(n) {
    return Number(n || 0).toLocaleString('id-ID');
  },

  fmtRp(n) {
    if (n === null || n === undefined || n === '') return '∞';
    return 'Rp ' + Number(n).toLocaleString('id-ID');
  },

  toast(msg, type = 'success') {
    const c = document.getElementById('toast-container');
    const el = document.createElement('div');
    el.className = `toast ${type}`;
    el.textContent = msg;
    c.appendChild(el);
    setTimeout(() => el.remove(), 3500);
  }
};
