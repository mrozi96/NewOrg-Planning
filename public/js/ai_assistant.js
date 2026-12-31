/* Fase 7: AI Assistant Floating Widget (Function Calling) */
window.AiAssistant = {
  isOpen: false,
  history: [],
  status: null,
  initialized: false,

  async init() {
    if (this.initialized) return;
    this.initialized = true;

    const btn = document.createElement('button');
    btn.id = 'ai-fab';
    btn.className = 'ai-fab';
    btn.title = 'AI Assistant (Function Calling)';
    btn.innerHTML = '&#10024; AI Assistant';
    document.body.appendChild(btn);

    const panel = document.createElement('div');
    panel.id = 'ai-panel';
    panel.className = 'ai-panel hidden';
    panel.innerHTML = `
      <div class="ai-panel-head">
        <div>
          <strong>AI Planning Assistant</strong>
          <div id="ai-mode-badge" class="muted" style="font-size:11px;color:#cde7db">Memeriksa status...</div>
        </div>
        <button id="ai-close" class="btn-icon" style="color:#fff">&times;</button>
      </div>
      <div class="ai-chips">
        <button class="ai-chip" data-q="Ringkasan manning dan posisi vacant saat ini">Manning &amp; Vacant</button>
        <button class="ai-chip" data-q="Aset apa saja yang kalibrasinya overdue?">Kalibrasi Overdue</button>
        <button class="ai-chip" data-q="Bagaimana serapan budget Capex dan Opex?">Serapan Budget</button>
        <button class="ai-chip" data-q="Tampilkan status plan suksesor posisi kritikal">Plan Suksesor</button>
        <button class="ai-chip" data-q="Cek approval inbox saya">Approval Inbox</button>
      </div>
      <div id="ai-messages" class="ai-messages">
        <div class="ai-msg model">Halo! Saya terhubung ke data <strong>NewOrg-Planning</strong> melalui <em>Function Calling</em> (Manning, KPI, Budget, PR/PO, Aset, Suksesor &amp; Approval). Silakan ketik pertanyaan Anda.</div>
      </div>
      <form id="ai-form" class="ai-form">
        <input id="ai-input" type="text" placeholder="Tanya data atau minta buat draft PR..." autocomplete="off">
        <button type="submit" class="btn btn-primary btn-sm">Kirim</button>
      </form>
    `;
    document.body.appendChild(panel);

    btn.addEventListener('click', () => this.toggle());
    document.getElementById('ai-close').addEventListener('click', () => this.toggle(false));
    panel.querySelectorAll('.ai-chip').forEach((c) => {
      c.addEventListener('click', () => {
        document.getElementById('ai-input').value = c.dataset.q;
        this.send();
      });
    });
    document.getElementById('ai-form').addEventListener('submit', (e) => {
      e.preventDefault();
      this.send();
    });

    try {
      this.status = await API.get('/api/ai/status');
      const b = document.getElementById('ai-mode-badge');
      if (b) {
        b.textContent = this.status.llm_configured
          ? `Gemini (${this.status.model}) · ${this.status.tool_count} tools`
          : `Mode Lokal · ${this.status.tool_count} tools aktif`;
      }
    } catch (_) {}
  },

  toggle(force) {
    this.isOpen = typeof force === 'boolean' ? force : !this.isOpen;
    const panel = document.getElementById('ai-panel');
    if (panel) panel.classList.toggle('hidden', !this.isOpen);
    if (this.isOpen) document.getElementById('ai-input')?.focus();
  },

  formatText(txt) {
    return API.esc(txt || '')
      .replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>')
      .replace(/`([^`]+)`/g, '<code>$1</code>')
      .replace(/_([^_]+)_/g, '<em>$1</em>')
      .replace(/\n/g, '<br>');
  },

  async send() {
    const inp = document.getElementById('ai-input');
    const msg = (inp.value || '').trim();
    if (!msg) return;
    inp.value = '';

    const box = document.getElementById('ai-messages');
    const uDiv = document.createElement('div');
    uDiv.className = 'ai-msg user';
    uDiv.textContent = msg;
    box.appendChild(uDiv);

    const loading = document.createElement('div');
    loading.className = 'ai-msg model muted';
    loading.textContent = 'Memanggil fungsi & menganalisis data...';
    box.appendChild(loading);
    box.scrollTop = box.scrollHeight;

    try {
      const res = await API.post('/api/ai/chat', { message: msg, history: this.history });
      loading.remove();
      this.history.push({ role: 'user', text: msg });
      this.history.push({ role: 'model', text: res.reply });

      const mDiv = document.createElement('div');
      mDiv.className = 'ai-msg model';
      const toolsHtml = (res.tools_used || []).length
        ? `<div class="ai-tools-used">${res.tools_used.map((t) => `<span class="badge badge-blue">&#128295; ${API.esc(t)}</span>`).join(' ')}</div>`
        : '';
      mDiv.innerHTML = toolsHtml + '<div>' + this.formatText(res.reply) + '</div>';
      box.appendChild(mDiv);
    } catch (err) {
      loading.className = 'ai-msg model';
      loading.innerHTML = `<span style="color:var(--danger)">Error: ${API.esc(err.message)}</span>`;
    }
    box.scrollTop = box.scrollHeight;
  }
};
