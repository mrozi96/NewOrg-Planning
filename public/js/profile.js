/* M1: Profil Divisi (Visi, Misi, Nilai, Objektif Strategis) */
window.ProfileView = {
  profiles: [],
  selectedYear: null,

  async render(container) {
    const res = await API.get('/api/profiles');
    this.profiles = res.items || [];
    if (!this.selectedYear && this.profiles.length) {
      this.selectedYear = this.profiles[0].fiscal_year;
    }
    const p = this.profiles.find((x) => x.fiscal_year === this.selectedYear) || this.profiles[0];
    const canEdit = App.can('manage_profile');

    const yearOpts = this.profiles.map((x) =>
      `<option value="${x.fiscal_year}" ${p && x.fiscal_year === p.fiscal_year ? 'selected' : ''}>FY ${x.fiscal_year} (${x.status})</option>`
    ).join('');

    container.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div class="btn-group">
            <label style="flex-direction:row;align-items:center;gap:8px">
              <span>Tahun Fiskal:</span>
              <select id="prof-year">${yearOpts || '<option>Belum ada</option>'}</select>
            </label>
          </div>
          ${canEdit ? `<div class="btn-group">
            <button id="btn-prof-edit" class="btn btn-primary btn-sm">Edit Profil</button>
            <button id="btn-prof-new" class="btn btn-secondary btn-sm">+ Versi Tahun Baru</button>
          </div>` : ''}
        </div>
        ${p ? `
          <div class="vision-banner">
            <div class="vision-label">Visi — ${API.esc(p.division_name)} (FY ${p.fiscal_year})</div>
            <div class="vision-text">${API.esc(p.vision)}</div>
          </div>
          <div class="grid grid-2">
            <div class="card" style="margin-bottom:0">
              <h3 class="card-title" style="margin-bottom:10px">Misi</h3>
              <ol class="mission-list">
                ${(p.mission || []).map((m) => `<li>${API.esc(m)}</li>`).join('') || '<li class="muted">Belum diisi</li>'}
              </ol>
            </div>
            <div class="card" style="margin-bottom:0">
              <h3 class="card-title" style="margin-bottom:10px">Nilai-Nilai Inti</h3>
              <div class="grid grid-2">
                ${(p.values || []).map((v) => `
                  <div style="background:var(--surface-alt);border:1px solid var(--border);border-radius:8px;padding:10px">
                    <div style="font-weight:700;color:var(--primary)">${API.esc(v.title)}</div>
                    <div class="muted" style="font-size:12px;margin-top:3px">${API.esc(v.description)}</div>
                  </div>
                `).join('')}
              </div>
            </div>
          </div>
          <div class="card" style="margin-top:16px;margin-bottom:0">
            <h3 class="card-title" style="margin-bottom:10px">Objektif Strategis Divisi</h3>
            <div class="table-wrap"><table>
              <thead><tr><th>Kode</th><th>Objektif</th><th>Deskripsi</th><th>Dept Terkait</th></tr></thead>
              <tbody>
                ${(p.objectives || []).map((o) => `
                  <tr>
                    <td class="mono"><strong>${API.esc(o.code)}</strong></td>
                    <td><strong>${API.esc(o.title)}</strong></td>
                    <td>${API.esc(o.description)}</td>
                    <td><span class="badge badge-green">${API.esc(o.dept_code || '-')}</span></td>
                  </tr>
                `).join('')}
              </tbody>
            </table></div>
          </div>
          <div class="muted" style="font-size:11px;margin-top:12px">Terakhir diperbarui oleh ${API.esc(p.updated_by || '-')} pada ${API.esc(p.updated_at || '-')}</div>
        ` : '<div class="muted">Belum ada profil divisi.</div>'}
      </div>
    `;

    const yrSel = document.getElementById('prof-year');
    if (yrSel) yrSel.addEventListener('change', () => { this.selectedYear = Number(yrSel.value); this.render(container); });
    const editBtn = document.getElementById('btn-prof-edit');
    if (editBtn && p) editBtn.addEventListener('click', () => this.openForm(p, container));
    const newBtn = document.getElementById('btn-prof-new');
    if (newBtn) newBtn.addEventListener('click', () => this.openForm({
      fiscal_year: (p ? p.fiscal_year + 1 : 2027),
      division_name: p ? p.division_name : 'Planning Division — HTI',
      vision: p ? p.vision : '',
      mission: p ? p.mission : [],
      values: p ? p.values : [],
      objectives: p ? p.objectives : [],
      status: 'DRAFT'
    }, container));
  },

  openForm(p, container) {
    const body = `
      <form id="prof-form" class="form-grid">
        <label><span>Tahun Fiskal</span><input name="fiscal_year" type="number" value="${API.esc(p.fiscal_year)}" required></label>
        <label><span>Status</span>
          <select name="status">
            ${['DRAFT', 'ACTIVE', 'ARCHIVED'].map((s) => `<option ${p.status === s ? 'selected' : ''}>${s}</option>`).join('')}
          </select>
        </label>
        <label class="full"><span>Nama Divisi</span><input name="division_name" value="${API.esc(p.division_name)}" required></label>
        <label class="full"><span>Visi</span><textarea name="vision" required>${API.esc(p.vision)}</textarea></label>
        <label class="full"><span>Misi (satu poin per baris)</span><textarea name="mission" style="min-height:100px">${API.esc((p.mission || []).join('\n'))}</textarea></label>
        <label class="full"><span>Nilai-Nilai (JSON array: [{title, description}])</span><textarea name="values_json" class="mono" style="min-height:90px">${API.esc(JSON.stringify(p.values || [], null, 2))}</textarea></label>
        <label class="full"><span>Objektif Strategis (JSON array: [{code, title, description, dept_code}])</span><textarea name="objectives_json" class="mono" style="min-height:110px">${API.esc(JSON.stringify(p.objectives || [], null, 2))}</textarea></label>
      </form>
    `;
    const footer = `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-prof-save">Simpan Profil</button>
    `;
    App.openModal(`Edit Profil Divisi (FY ${p.fiscal_year})`, body, footer, true);
    document.getElementById('btn-prof-save').addEventListener('click', async () => {
      const f = document.getElementById('prof-form');
      try {
        const values = JSON.parse(f.values_json.value || '[]');
        const objectives = JSON.parse(f.objectives_json.value || '[]');
        await API.post('/api/profiles', {
          fiscal_year: Number(f.fiscal_year.value),
          status: f.status.value,
          division_name: f.division_name.value,
          vision: f.vision.value,
          mission: f.mission.value.split('\n').map((s) => s.trim()).filter(Boolean),
          values,
          objectives
        });
        this.selectedYear = Number(f.fiscal_year.value);
        App.closeModal();
        API.toast('Profil divisi berhasil disimpan.');
        this.render(container);
      } catch (err) {
        API.toast(err.message, 'error');
      }
    });
  }
};
