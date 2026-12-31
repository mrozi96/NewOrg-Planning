/* M3+: Standard Manning Calculator UI (Drivers, Mandah, Roster, Microplanning, Norms/WLA, Simulation & Apply) */
window.ManningCalcView = {
  fiscalYear: 2026,
  driverFilter: { region: '', mitra: '', company: '', district: '' },
  driverQuery: '',
  simFilter: { region: '', mitra: '', company: '', district: '' },
  selectedSimId: null,

  // --- TAB 2: DRIVER BEBAN KERJA LOKASI ---
  async renderDrivers(container) {
    const canEdit = App.can('manage_manpower');
    container.innerHTML = `
      <div class="filter-bar">
        <div id="mc-drv-loc" style="display:flex;flex-wrap:wrap;gap:10px;flex:3"></div>
        <label style="flex:0 0 130px"><span>Tahun Fiskal</span>
          <select id="mc-drv-fy">
            <option value="2026" ${this.fiscalYear === 2026 ? 'selected' : ''}>FY 2026 (RO)</option>
            <option value="2027" ${this.fiscalYear === 2027 ? 'selected' : ''}>FY 2027 (BPC)</option>
          </select>
        </label>
        <label style="flex:1 1 180px"><span>Cari Distrik / Kode</span><input id="mc-drv-q" type="search" value="${API.esc(this.driverQuery)}" placeholder="Kode / distrik..."></label>
      </div>
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Driver Beban Kerja Distrik (FY ${this.fiscalYear})</h3>
            <div class="muted" style="font-size:12px">Luas efektif, petak, tanam/panen, TMA, sistem day-off (22-8 / 11-4 / 5-2), mandah, &amp; mikroplanning (Full / Guide Pancang).</div>
          </div>
          <div class="btn-group">
            ${canEdit ? '<button class="btn btn-secondary btn-sm" id="btn-mc-sync-iop">Sync dari IOP</button>' : ''}
            <a class="btn btn-secondary btn-sm" href="/api/manning-calc/drivers/template.csv" target="_blank">Template CSV</a>
            ${canEdit ? '<button class="btn btn-primary btn-sm" id="btn-mc-drv-imp">Import Excel/CSV</button>' : ''}
          </div>
        </div>
        <div id="mc-drv-wrap" class="table-wrap"><div class="muted">Memuat driver lokasi...</div></div>
      </div>
    `;
    await App.renderLocationFilter(document.getElementById('mc-drv-loc'), this.driverFilter, () => this.loadDrivers(canEdit));
    document.getElementById('mc-drv-fy').addEventListener('change', (e) => {
      this.fiscalYear = Number(e.target.value);
      this.renderDrivers(container);
    });
    document.getElementById('mc-drv-q').addEventListener('input', (e) => {
      this.driverQuery = e.target.value;
      clearTimeout(this._drvDeb);
      this._drvDeb = setTimeout(() => this.loadDrivers(canEdit), 250);
    });
    const syncBtn = document.getElementById('btn-mc-sync-iop');
    if (syncBtn) syncBtn.addEventListener('click', () => this.openSyncIopModal(canEdit));
    const impBtn = document.getElementById('btn-mc-drv-imp');
    if (impBtn) impBtn.addEventListener('click', () => this.openDriverImportModal(canEdit));
    await this.loadDrivers(canEdit);
  },

  openSyncIopModal(canEdit) {
    App.openModal('Sync Driver Beban Kerja dari Database IOP', `
      <div class="muted" style="font-size:12px;margin-bottom:12px">
        Menarik <strong>Luas Efektif, Jumlah Petak, Luas Gambut</strong> (Standing Stock IOP), <strong>Target Tanam</strong>, dan <strong>Target Panen</strong> langsung dari database IOP. Setting <em>Roster, Mandah, &amp; Mikroplanning</em> yang sudah Anda atur tetap dipertahankan.
      </div>
      <form id="mc-iop-form" class="form-grid">
        <label><span>Tahun Fiskal</span>
          <select name="fiscal_year">
            <option value="2026" ${this.fiscalYear === 2026 ? 'selected' : ''}>FY 2026 (Tanam Bankable 533 rb Ha + Panen RO 2026)</option>
            <option value="2027" ${this.fiscalYear === 2027 ? 'selected' : ''}>FY 2027 (Tanam &amp; Panen BPC 2027)</option>
          </select>
        </label>
        <label><span>Tipe Target Tanam</span>
          <select name="planting_type">
            <option value="bankable" selected>Bankable / BPC</option>
            <option value="olympic">Olympic (hanya FY 2026)</option>
          </select>
        </label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-mc-iop-run">Jalankan Sync IOP</button>
    `);
    document.getElementById('btn-mc-iop-run').addEventListener('click', async () => {
      const f = document.getElementById('mc-iop-form');
      const fy = Number(f.fiscal_year.value);
      const ptype = f.planting_type.value;
      const btn = document.getElementById('btn-mc-iop-run');
      btn.disabled = true;
      btn.textContent = 'Menyinkronkan...';
      try {
        const res = await API.post('/api/manning-calc/drivers/sync-iop', { fiscal_year: fy, planting_type: ptype });
        this.fiscalYear = fy;
        App.closeModal();
        API.toast(`Sync IOP FY${fy} selesai: ${res.matched_districts} distrik (Eff ${API.fmtNum(res.total_effective_ha)} Ha, Tanam ${API.fmtNum(res.total_planting_ha)} Ha, Panen ${API.fmtNum(res.total_harvest_ha)} Ha).`);
        const fySel = document.getElementById('mc-drv-fy');
        if (fySel) fySel.value = String(fy);
        this.loadDrivers(canEdit);
      } catch (err) {
        btn.disabled = false;
        btn.textContent = 'Jalankan Sync IOP';
        API.toast(err.message, 'error');
      }
    });
  },

  async loadDrivers(canEdit) {
    const res = await API.get('/api/manning-calc/drivers' + API.qs({
      ...this.driverFilter, fiscal_year: this.fiscalYear, q: this.driverQuery
    }));
    const items = res.items || [];
    const wrap = document.getElementById('mc-drv-wrap');
    if (!wrap) return;

    const microBadge = (m) => m === 'GUIDE_PANCANG'
      ? '<span class="badge badge-amber">Guide Pancang</span>'
      : '<span class="badge badge-green">Full</span>';
    const classBadge = (c) => ({ A: 'badge-red', B: 'badge-amber', C: 'badge-gray' }[c] || 'badge-gray');

    wrap.innerHTML = `<table>
      <thead>
        <tr>
          <th>Kode / Distrik</th><th>Region / Company</th><th class="num">Eff Ha</th><th>Kelas</th>
          <th class="num">Petak</th><th class="num">Tanam+Panen Ha</th><th class="num">TMA</th>
          <th>Roster</th><th>Mikroplanning</th><th>Mandah</th>${canEdit ? '<th></th>' : ''}
        </tr>
      </thead>
      <tbody>
        ${items.map((d) => `
          <tr>
            <td><div class="mono" style="font-size:11px">${API.esc(d.location_code)}</div><strong>${API.esc(d.district)}</strong></td>
            <td>${API.esc(d.region)}<div class="muted" style="font-size:11px">${API.esc(d.company)}</div></td>
            <td class="num"><strong>${API.fmtNum(d.effective_ha)}</strong></td>
            <td><span class="badge ${classBadge(d.district_class)}">Kelas ${API.esc(d.district_class)}</span></td>
            <td class="num">${API.fmtNum(d.compartment_count)}</td>
            <td class="num">${API.fmtNum(d.annual_ops_ha)}<div class="muted" style="font-size:10px">T:${API.fmtNum(d.annual_planting_ha)} / P:${API.fmtNum(d.annual_harvest_ha)}</div></td>
            <td class="num">${API.fmtNum(d.tma_points)}</td>
            <td><span class="badge badge-blue">${API.esc(d.roster_system)}</span></td>
            <td>${microBadge(d.microplanning_mode)}</td>
            <td>
              ${d.effective_mandah_hc > 0
                ? `<span class="badge badge-amber">${d.mandah_camp_count || (d.mandah_sites || []).length} camp (+${d.effective_mandah_hc} FS)</span>`
                : '<span class="muted">—</span>'}
            </td>
            ${canEdit ? `
              <td>
                <div class="btn-group">
                  <button class="btn btn-secondary btn-sm" data-edit-drv="${d.location_id}">Edit</button>
                  <button class="btn btn-secondary btn-sm" data-mandah-drv="${d.location_id}">Mandah</button>
                </div>
              </td>` : ''}
          </tr>
        `).join('') || '<tr><td colspan="11" class="muted">Tidak ada distrik pada filter ini.</td></tr>'}
      </tbody>
    </table>`;

    wrap.querySelectorAll('[data-edit-drv]').forEach((b) => {
      b.addEventListener('click', () => {
        const d = items.find((x) => x.location_id === Number(b.dataset.editDrv));
        this.openDriverModal(d, canEdit);
      });
    });
    wrap.querySelectorAll('[data-mandah-drv]').forEach((b) => {
      b.addEventListener('click', () => {
        const d = items.find((x) => x.location_id === Number(b.dataset.mandahDrv));
        this.openMandahModal(d, canEdit);
      });
    });
  },

  openDriverModal(d, canEdit) {
    App.openModal(`Edit Driver: ${d.district} (${d.location_code})`, `
      <form id="mc-drv-form" class="form-grid">
        <label><span>Luas Gross (Ha)</span><input name="gross_ha" type="number" step="0.1" value="${d.gross_ha}"></label>
        <label><span>Luas Efektif (Ha) — Penentu Kelas A/B/C</span><input name="effective_ha" type="number" step="0.1" value="${d.effective_ha}" required></label>
        <label><span>Jumlah Petak (Compartment)</span><input name="compartment_count" type="number" value="${d.compartment_count}"></label>
        <label><span>Titik TMA Gambut</span><input name="tma_points" type="number" value="${d.tma_points}"></label>
        <label><span>Target Tanam / Tahun (Ha)</span><input name="annual_planting_ha" type="number" step="0.1" value="${d.annual_planting_ha}"></label>
        <label><span>Target Panen / Tahun (Ha)</span><input name="annual_harvest_ha" type="number" step="0.1" value="${d.annual_harvest_ha}"></label>
        <label><span>Luas Gambut (Ha)</span><input name="peat_ha" type="number" step="0.1" value="${d.peat_ha}"></label>
        <label><span>Jumlah Plot PSP</span><input name="psp_plots" type="number" value="${d.psp_plots}"></label>
        <label><span>Sistem Day Off (Roster)</span>
          <select name="roster_system">
            ${['22-8', '11-4', '5-2'].map((r) => `<option value="${r}" ${d.roster_system === r ? 'selected' : ''}>${r} (Faktor ${r === '5-2' ? '1.40x' : '1.36x'})</option>`).join('')}
          </select>
        </label>
        <label><span>Sistem Mikroplanning</span>
          <select name="microplanning_mode">
            <option value="FULL" ${d.microplanning_mode === 'FULL' ? 'selected' : ''}>FULL (Mikroplanning Lengkap)</option>
            <option value="GUIDE_PANCANG" ${d.microplanning_mode === 'GUIDE_PANCANG' ? 'selected' : ''}>GUIDE_PANCANG (Guide Pancang Saja)</option>
          </select>
        </label>
        <label><span>Jumlah Camp Mandah (Surveyor Terpisah)</span><input name="mandah_camp_count" type="number" min="0" value="${d.mandah_camp_count}"></label>
        <label><span>Surveyor / Camp Mandah</span><input name="mandah_surveyor_per_camp" type="number" step="0.5" min="0" value="${d.mandah_surveyor_per_camp}"></label>
        <label><span>Rata-rata Jarak Mandah (km)</span><input name="mandah_distance_km" type="number" step="0.5" min="0" value="${d.mandah_distance_km}"></label>
        <label class="full"><span>Catatan</span><input name="notes" value="${API.esc(d.notes || '')}"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-mc-drv-save">Simpan Driver</button>
    `);

    document.getElementById('btn-mc-drv-save').addEventListener('click', async () => {
      const f = document.getElementById('mc-drv-form');
      try {
        await API.post('/api/manning-calc/drivers', {
          location_id: d.location_id,
          fiscal_year: this.fiscalYear,
          gross_ha: Number(f.gross_ha.value || 0),
          effective_ha: Number(f.effective_ha.value || 0),
          compartment_count: Number(f.compartment_count.value || 0),
          annual_planting_ha: Number(f.annual_planting_ha.value || 0),
          annual_harvest_ha: Number(f.annual_harvest_ha.value || 0),
          peat_ha: Number(f.peat_ha.value || 0),
          tma_points: Number(f.tma_points.value || 0),
          psp_plots: Number(f.psp_plots.value || 0),
          roster_system: f.roster_system.value,
          microplanning_mode: f.microplanning_mode.value,
          mandah_camp_count: Number(f.mandah_camp_count.value || 0),
          mandah_surveyor_per_camp: Number(f.mandah_surveyor_per_camp.value || 1),
          mandah_distance_km: Number(f.mandah_distance_km.value || 0),
          notes: f.notes.value
        });
        App.closeModal();
        API.toast('Driver lokasi disimpan.');
        this.loadDrivers(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openMandahModal(d, canEdit) {
    const sites = d.mandah_sites || [];
    App.openModal(`Lokasi Kerja Mandah — ${d.district}`, `
      <div class="muted" style="font-size:12px;margin-bottom:10px">
        Daftarkan camp/lokasi mandah Surveyor yang terpisah dari kantor distrik. Bila daftar ini diisi, kalkulator otomatis menjumlahkan Surveyor HC dari setiap camp di bawah ini.
      </div>
      <div class="table-wrap" style="margin-bottom:14px"><table>
        <thead><tr><th>Nama Camp / Lokasi Mandah</th><th class="num">Jarak (km)</th><th class="num">Surveyor HC</th><th>Catatan</th><th></th></tr></thead>
        <tbody>
          ${sites.map((s) => `
            <tr>
              <td><strong>${API.esc(s.site_name)}</strong></td>
              <td class="num">${s.distance_km}</td>
              <td class="num">${s.surveyor_hc}</td>
              <td class="muted" style="font-size:12px">${API.esc(s.notes || '—')}</td>
              <td><button class="btn btn-danger btn-sm" data-del-ms="${s.id}">Hapus</button></td>
            </tr>
          `).join('') || '<tr><td colspan="5" class="muted">Belum ada camp mandah terdaftar (menggunakan hitungan cepat: ' + d.mandah_camp_count + ' camp).</td></tr>'}
        </tbody>
      </table></div>
      <form id="mc-ms-form" class="form-grid">
        <label class="full"><span>Tambah Camp / Lokasi Mandah Baru</span><input name="site_name" required placeholder="Contoh: Camp Mandah Sektor Barat"></label>
        <label><span>Jarak dari Kantor Distrik (km)</span><input name="distance_km" type="number" step="0.5" value="30"></label>
        <label><span>Kebutuhan Surveyor (HC)</span><input name="surveyor_hc" type="number" step="0.5" min="0.5" value="1"></label>
        <label class="full"><span>Catatan Akses</span><input name="notes" placeholder="Akses sungai / menginap di camp"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Tutup</button>
      <button class="btn btn-primary" id="btn-mc-ms-add">+ Tambah Camp Mandah</button>
    `, true);

    document.querySelectorAll('[data-del-ms]').forEach((b) => {
      b.addEventListener('click', async () => {
        try {
          await API.del(`/api/manning-calc/mandah-sites/${b.dataset.delMs}`);
          App.closeModal();
          API.toast('Camp mandah dihapus.');
          this.loadDrivers(canEdit);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });

    document.getElementById('btn-mc-ms-add').addEventListener('click', async () => {
      const f = document.getElementById('mc-ms-form');
      if (!f.site_name.value.trim()) return API.toast('Nama camp wajib diisi.', 'error');
      try {
        await API.post('/api/manning-calc/mandah-sites', {
          location_id: d.location_id,
          fiscal_year: this.fiscalYear,
          site_name: f.site_name.value,
          distance_km: Number(f.distance_km.value || 0),
          surveyor_hc: Number(f.surveyor_hc.value || 1),
          notes: f.notes.value
        });
        App.closeModal();
        API.toast('Camp mandah ditambahkan.');
        this.loadDrivers(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openDriverImportModal(canEdit) {
    let lastPayload = null;
    App.openModal('Import Driver Lokasi (CSV / XLSX)', `
      <div class="form-stack">
        <div class="muted" style="font-size:12px">
          Unggah file <strong>.csv</strong> atau <strong>.xlsx</strong>. Kolom wajib: <code>location_code</code>, <code>effective_ha</code>.
          Opsional: <code>gross_ha</code>, <code>compartment_count</code>, <code>annual_planting_ha</code>, <code>annual_harvest_ha</code>, <code>peat_ha</code>, <code>tma_points</code>, <code>psp_plots</code>, <code>roster_system</code> (22-8/11-4/5-2), <code>microplanning_mode</code> (FULL/GUIDE_PANCANG), <code>mandah_camp_count</code>, <code>mandah_distance_km</code>, <code>mandah_surveyor_per_camp</code>.
        </div>
        <input type="file" id="mc-imp-file" accept=".csv,.xlsx">
        <div id="mc-imp-preview"></div>
      </div>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Tutup</button>
      <button class="btn btn-primary hidden" id="btn-mc-imp-commit">Konfirmasi &amp; Import</button>
    `, true);

    document.getElementById('mc-imp-file').addEventListener('change', async (e) => {
      const file = e.target.files[0];
      if (!file) return;
      const area = document.getElementById('mc-imp-preview');
      area.innerHTML = '<div class="muted">Memvalidasi file...</div>';
      try {
        const b64 = await new Promise((resolve, reject) => {
          const reader = new FileReader();
          reader.onload = () => {
            const res = String(reader.result || '');
            resolve(res.includes(',') ? res.split(',')[1] : res);
          };
          reader.onerror = reject;
          reader.readAsDataURL(file);
        });
        lastPayload = { filename: file.name, file_base64: b64, fiscal_year: this.fiscalYear };
        const prev = await API.post('/api/manning-calc/drivers/import/preview', lastPayload);
        area.innerHTML = `
          <div class="btn-group" style="margin:10px 0">
            <span class="badge badge-blue">Total: ${prev.total_rows}</span>
            <span class="badge badge-green">Valid: ${prev.valid_count}</span>
            <span class="badge ${prev.error_count ? 'badge-red' : 'badge-gray'}">Error: ${prev.error_count}</span>
          </div>
          <div class="table-wrap" style="max-height:260px;overflow:auto"><table>
            <thead><tr><th>Baris</th><th>Kode Lokasi</th><th>Eff Ha</th><th>Roster</th><th>Mikro</th><th>Mandah</th><th>Aksi</th><th>Catatan</th></tr></thead>
            <tbody>${prev.preview.map((r) => `
              <tr>
                <td>${r.row}</td><td class="mono">${API.esc(r.location_code)}</td>
                <td class="num">${API.fmtNum(r.effective_ha)}</td>
                <td>${API.esc(r.roster_system)}</td><td>${API.esc(r.microplanning_mode)}</td>
                <td class="num">${r.mandah_camp_count}</td>
                <td><span class="badge ${r.action === 'ERROR' ? 'badge-red' : (r.action === 'CREATE' ? 'badge-green' : 'badge-blue')}">${r.action}</span></td>
                <td class="muted" style="font-size:11px">${API.esc((r.errors || []).join('; '))}</td>
              </tr>`).join('')}
            </tbody>
          </table></div>
        `;
        document.getElementById('btn-mc-imp-commit').classList.toggle('hidden', prev.valid_count === 0);
      } catch (err) {
        area.innerHTML = `<div class="form-error">${API.esc(err.message)}</div>`;
      }
    });

    document.getElementById('btn-mc-imp-commit').addEventListener('click', async () => {
      if (!lastPayload) return;
      try {
        const res = await API.post('/api/manning-calc/drivers/import/commit', lastPayload);
        App.closeModal();
        API.toast(`Import driver selesai: ${res.created} baru, ${res.updated} update, ${res.skipped} dilewati.`);
        this.loadDrivers(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  // --- TAB 3: MASTER NORMA & WLA ---
  async renderNorms(container) {
    const canEdit = App.can('manage_manpower');
    const res = await API.get('/api/manning-calc/norms');
    const items = res.items || [];

    container.innerHTML = `
      <div class="card">
        <div class="card-header">
          <div>
            <h3 class="card-title">Master Norma Perhitungan Manning &amp; WLA</h3>
            <div class="muted" style="font-size:12px">
              Aturan matching berdasar prioritas terkecil. Default pembulatan: <strong>Threshold &ge; 0.3</strong> naik. Faktor Roster: 22-8 (1.36x), 11-4 (1.36x), 5-2 (1.40x).
            </div>
          </div>
          ${canEdit ? '<button class="btn btn-primary btn-sm" id="btn-mc-norm-add">+ Tambah Norma</button>' : ''}
        </div>
        <div class="table-wrap"><table>
          <thead>
            <tr>
              <th>Prio</th><th>Kode / Nama Norma</th><th>Target Posisi</th><th>Metode &amp; Rumus</th>
              <th>Pengali Lapangan</th><th>Pembulatan &amp; Batas</th>${canEdit ? '<th></th>' : ''}
            </tr>
          </thead>
          <tbody>
            ${items.map((n) => {
              const formula = n.method === 'FIXED'
                ? `Fixed = <strong>${n.fixed_hc}</strong> HC`
                : n.method === 'RATIO'
                  ? `<code>${API.esc(n.driver_key)}</code> / <strong>${API.fmtNum(n.norm_value)}</strong>`
                  : n.method === 'TIERED'
                    ? `Kelas A:${n.tier_map?.A ?? '-'} / B:${n.tier_map?.B ?? '-'} / C:${n.tier_map?.C ?? '-'}`
                    : `WLA (${(n.wla_tasks || []).length} task, ${n.effective_hours_yr} jam/thn, +${n.allowance_pct}%)`;
              const flags = [];
              if (n.apply_roster) flags.push(`<span class="badge badge-blue">Roster${n.roster_override ? ' ' + n.roster_override : ''}</span>`);
              if (n.apply_mandah) flags.push(`<span class="badge badge-amber">Mandah +${n.mandah_travel_allowance_pct}%</span>`);
              if (n.apply_microplanning) flags.push(`<span class="badge badge-green">Mikro F:${n.micro_full_factor} / G:${n.micro_guide_factor}</span>`);
              return `
                <tr>
                  <td class="mono">${n.priority}</td>
                  <td>
                    <div class="mono" style="font-size:11px">${API.esc(n.code)} ${n.is_active ? '' : '<span class="badge badge-gray">NONAKTIF</span>'}</div>
                    <strong>${API.esc(n.name)}</strong>
                  </td>
                  <td><span class="badge badge-gray">${API.esc(n.match_type)}</span><div class="mono" style="font-size:11px;margin-top:2px">${API.esc(n.match_value)}</div></td>
                  <td><span class="badge badge-blue">${API.esc(n.method)}</span><div style="font-size:12px;margin-top:3px">${formula}</div></td>
                  <td>${flags.join(' ') || '<span class="muted">—</span>'}</td>
                  <td style="font-size:12px">
                    ${API.esc(n.round_rule)}${n.round_rule === 'THRESHOLD' ? ` (&ge;${n.round_threshold})` : ''}
                    <div class="muted">Min ${n.min_hc}${n.max_hc ? ` · Max ${n.max_hc}` : ''}</div>
                  </td>
                  ${canEdit ? `
                    <td>
                      <div class="btn-group">
                        <button class="btn btn-secondary btn-sm" data-edit-norm="${n.id}">Edit</button>
                        ${n.method === 'WLA' ? `<button class="btn btn-secondary btn-sm" data-wla-norm="${n.id}">WLA (${(n.wla_tasks || []).length})</button>` : ''}
                      </div>
                    </td>` : ''}
                </tr>
              `;
            }).join('')}
          </tbody>
        </table></div>
      </div>
    `;

    const addBtn = document.getElementById('btn-mc-norm-add');
    if (addBtn) addBtn.addEventListener('click', () => this.openNormModal(null, container));
    container.querySelectorAll('[data-edit-norm]').forEach((b) => {
      b.addEventListener('click', () => {
        const n = items.find((x) => x.id === Number(b.dataset.editNorm));
        this.openNormModal(n, container);
      });
    });
    container.querySelectorAll('[data-wla-norm]').forEach((b) => {
      b.addEventListener('click', () => {
        const n = items.find((x) => x.id === Number(b.dataset.wlaNorm));
        this.openWlaModal(n, container);
      });
    });
  },

  openNormModal(n, container) {
    const isEdit = !!n;
    const drivers = ['effective_ha', 'gross_ha', 'compartment_count', 'annual_planting_ha', 'annual_harvest_ha', 'annual_ops_ha', 'peat_ha', 'tma_points', 'psp_plots', 'district_count'];
    App.openModal(isEdit ? `Edit Norma ${n.code}` : 'Tambah Norma Manning Baru', `
      <form id="mc-norm-form" class="form-grid">
        <label><span>Kode Norma</span><input name="code" value="${API.esc(n?.code || '')}" required placeholder="NORM-CUSTOM-01"></label>
        <label><span>Prioritas (kecil = utama)</span><input name="priority" type="number" value="${n?.priority ?? 30}"></label>
        <label class="full"><span>Nama Norma</span><input name="name" value="${API.esc(n?.name || '')}" required></label>
        <label><span>Tipe Matching</span>
          <select name="match_type">
            ${['CODE_GLOB', 'TITLE_CONTAINS', 'LEVEL'].map((m) => `<option value="${m}" ${n?.match_type === m ? 'selected' : ''}>${m}</option>`).join('')}
          </select>
        </label>
        <label><span>Pola Match (glob * / koma)</span><input name="match_value" value="${API.esc(n?.match_value || '')}" required placeholder="POS-DP-*-FS"></label>
        <label><span>Metode Hitung</span>
          <select name="method">
            ${['RATIO', 'FIXED', 'WLA', 'TIERED'].map((m) => `<option value="${m}" ${n?.method === m ? 'selected' : ''}>${m}</option>`).join('')}
          </select>
        </label>
        <label><span>Driver Key (untuk RATIO)</span>
          <select name="driver_key">
            <option value="">— Pilih Driver —</option>
            ${drivers.map((dk) => `<option value="${dk}" ${n?.driver_key === dk ? 'selected' : ''}>${dk}</option>`).join('')}
          </select>
        </label>
        <label><span>Norm Value (Driver per 1 FTE)</span><input name="norm_value" type="number" step="0.1" value="${n?.norm_value ?? 3000}"></label>
        <label><span>Fixed HC (untuk FIXED)</span><input name="fixed_hc" type="number" step="0.5" value="${n?.fixed_hc ?? 1}"></label>
        <label><span>Jam Efektif/Thn (WLA)</span><input name="effective_hours_yr" type="number" value="${n?.effective_hours_yr ?? 1680}"></label>
        <label><span>Allowance % (WLA)</span><input name="allowance_pct" type="number" step="1" value="${n?.allowance_pct ?? 15}"></label>
        <label class="full"><span>Tier JSON (untuk TIERED, mis. {"A":3,"B":2,"C":1})</span><input name="tier_json" value="${API.esc(n?.tier_json || '{"A":3,"B":2,"C":1}')}"></label>

        <label><span><input type="checkbox" name="apply_roster" ${n?.apply_roster ? 'checked' : ''} style="width:auto"> Terapkan Faktor Roster (Day Off)</span>
          <select name="roster_override">
            <option value="">Ikuti Roster Distrik</option>
            ${['22-8', '11-4', '5-2'].map((r) => `<option value="${r}" ${n?.roster_override === r ? 'selected' : ''}>Paksa ${r}</option>`).join('')}
          </select>
        </label>
        <label><span><input type="checkbox" name="apply_mandah" ${n?.apply_mandah ? 'checked' : ''} style="width:auto"> Tambahkan Tim Mandah (+Allowance %)</span>
          <input name="mandah_travel_allowance_pct" type="number" step="1" value="${n?.mandah_travel_allowance_pct ?? 0}" placeholder="0">
        </label>
        <label><span><input type="checkbox" name="apply_microplanning" ${n?.apply_microplanning ? 'checked' : ''} style="width:auto"> Faktor Mikroplanning FULL</span>
          <input name="micro_full_factor" type="number" step="0.05" value="${n?.micro_full_factor ?? 1.0}">
        </label>
        <label><span>Faktor Mikroplanning GUIDE_PANCANG</span><input name="micro_guide_factor" type="number" step="0.05" value="${n?.micro_guide_factor ?? 0.5}"></label>

        <label><span>Aturan Pembulatan</span>
          <select name="round_rule">
            ${['THRESHOLD', 'CEIL', 'ROUND'].map((r) => `<option value="${r}" ${(n?.round_rule || 'THRESHOLD') === r ? 'selected' : ''}>${r}</option>`).join('')}
          </select>
        </label>
        <label><span>Threshold Pembulatan (default 0.3)</span><input name="round_threshold" type="number" step="0.05" min="0" max="1" value="${n?.round_threshold ?? 0.3}"></label>
        <label><span>Min HC</span><input name="min_hc" type="number" min="0" value="${n?.min_hc ?? 1}"></label>
        <label><span>Max HC (kosong = bebas)</span><input name="max_hc" type="number" min="1" value="${n?.max_hc ?? ''}"></label>
        <label class="full"><span>Catatan</span><input name="notes" value="${API.esc(n?.notes || '')}"></label>
      </form>
    `, `
      ${isEdit ? '<button class="btn btn-danger" id="btn-mc-norm-del" style="margin-right:auto">Hapus</button>' : ''}
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-mc-norm-save">Simpan Norma</button>
    `, true);

    const delBtn = document.getElementById('btn-mc-norm-del');
    if (delBtn) {
      delBtn.addEventListener('click', async () => {
        if (!confirm(`Hapus norma ${n.code}?`)) return;
        try {
          await API.del(`/api/manning-calc/norms/${n.id}`);
          App.closeModal();
          API.toast('Norma dihapus.');
          this.renderNorms(container);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    }

    document.getElementById('btn-mc-norm-save').addEventListener('click', async () => {
      const f = document.getElementById('mc-norm-form');
      const payload = {
        code: f.code.value, name: f.name.value, priority: Number(f.priority.value || 50),
        match_type: f.match_type.value, match_value: f.match_value.value,
        method: f.method.value, driver_key: f.driver_key.value,
        norm_value: Number(f.norm_value.value || 1), fixed_hc: Number(f.fixed_hc.value || 1),
        effective_hours_yr: Number(f.effective_hours_yr.value || 1680),
        allowance_pct: Number(f.allowance_pct.value || 15),
        tier_json: f.tier_json.value,
        apply_roster: f.apply_roster.checked, roster_override: f.roster_override.value || null,
        apply_mandah: f.apply_mandah.checked, mandah_travel_allowance_pct: Number(f.mandah_travel_allowance_pct.value || 0),
        apply_microplanning: f.apply_microplanning.checked,
        micro_full_factor: Number(f.micro_full_factor.value || 1),
        micro_guide_factor: Number(f.micro_guide_factor.value || 0.5),
        round_rule: f.round_rule.value, round_threshold: Number(f.round_threshold.value || 0.3),
        min_hc: Number(f.min_hc.value || 0), max_hc: f.max_hc.value === '' ? null : Number(f.max_hc.value),
        notes: f.notes.value
      };
      try {
        if (isEdit) await API.put(`/api/manning-calc/norms/${n.id}`, payload);
        else await API.post('/api/manning-calc/norms', payload);
        App.closeModal();
        API.toast('Norma manning disimpan.');
        this.renderNorms(container);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  openWlaModal(n, container) {
    const tasks = n.wla_tasks || [];
    const drivers = ['compartment_count', 'effective_ha', 'annual_ops_ha', 'annual_planting_ha', 'annual_harvest_ha', 'tma_points', 'psp_plots'];
    App.openModal(`WLA Tasks — ${n.code} (${n.name})`, `
      <div class="table-wrap" style="margin-bottom:14px"><table>
        <thead><tr><th>Aktivitas</th><th>Frekuensi</th><th>Driver</th><th class="num">Vol</th><th class="num">Jam/Unit</th><th>Scope Mikro</th><th></th></tr></thead>
        <tbody>
          ${tasks.map((t) => `
            <tr>
              <td><strong>${API.esc(t.task_name)}</strong><div class="muted" style="font-size:11px">${API.esc(t.notes || '')}</div></td>
              <td><span class="badge badge-blue">${API.esc(t.frequency)}</span></td>
              <td class="mono" style="font-size:11px">${API.esc(t.driver_key || '—')}</td>
              <td class="num">${t.volume}</td>
              <td class="num">${t.hours_per_unit}</td>
              <td><span class="badge badge-gray">${API.esc(t.microplanning_scope)}</span></td>
              <td><button class="btn btn-danger btn-sm" data-del-wla="${t.id}">Hapus</button></td>
            </tr>
          `).join('') || '<tr><td colspan="7" class="muted">Belum ada task WLA.</td></tr>'}
        </tbody>
      </table></div>
      <form id="mc-wla-form" class="form-grid">
        <label class="full"><span>Nama Aktivitas / Task Baru</span><input name="task_name" required placeholder="Contoh: Validasi Peta RKT"></label>
        <label><span>Frekuensi</span>
          <select name="frequency">
            ${['PER_DRIVER', 'MONTHLY', 'QUARTERLY', 'WEEKLY', 'DAILY', 'ANNUAL'].map((fr) => `<option value="${fr}">${fr}</option>`).join('')}
          </select>
        </label>
        <label><span>Driver Key (bila PER_DRIVER)</span>
          <select name="driver_key">
            <option value="">— Tidak pakai driver —</option>
            ${drivers.map((dk) => `<option value="${dk}">${dk}</option>`).join('')}
          </select>
        </label>
        <label><span>Volume / Pengali</span><input name="volume" type="number" step="0.05" value="1"></label>
        <label><span>Jam per Unit</span><input name="hours_per_unit" type="number" step="0.5" value="2"></label>
        <label><span>Berlaku Pada Mikroplanning</span>
          <select name="microplanning_scope">
            <option value="ALL">ALL (Semua)</option>
            <option value="FULL_ONLY">FULL_ONLY (Hanya Full)</option>
            <option value="GUIDE_ONLY">GUIDE_ONLY (Hanya Guide Pancang)</option>
          </select>
        </label>
        <label><span>Catatan</span><input name="notes"></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Tutup</button>
      <button class="btn btn-primary" id="btn-mc-wla-add">+ Tambah Task WLA</button>
    `, true);

    document.querySelectorAll('[data-del-wla]').forEach((b) => {
      b.addEventListener('click', async () => {
        try {
          await API.del(`/api/manning-calc/wla-tasks/${b.dataset.delWla}`);
          App.closeModal();
          API.toast('Task WLA dihapus.');
          this.renderNorms(container);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });

    document.getElementById('btn-mc-wla-add').addEventListener('click', async () => {
      const f = document.getElementById('mc-wla-form');
      if (!f.task_name.value.trim()) return API.toast('Nama task wajib diisi.', 'error');
      try {
        await API.post(`/api/manning-calc/norms/${n.id}/wla-tasks`, {
          task_name: f.task_name.value,
          frequency: f.frequency.value,
          driver_key: f.driver_key.value || null,
          volume: Number(f.volume.value || 1),
          hours_per_unit: Number(f.hours_per_unit.value || 1),
          microplanning_scope: f.microplanning_scope.value,
          notes: f.notes.value
        });
        App.closeModal();
        API.toast('Task WLA ditambahkan.');
        this.renderNorms(container);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  // --- TAB 4: SIMULASI & APPLY ---
  async renderSimulation(container) {
    const canEdit = App.can('manage_manpower');
    container.innerHTML = `
      <div class="filter-bar">
        <div id="mc-sim-loc" style="display:flex;flex-wrap:wrap;gap:10px;flex:3"></div>
        <label style="flex:0 0 130px"><span>Tahun Fiskal</span>
          <select id="mc-sim-fy">
            <option value="2026" ${this.fiscalYear === 2026 ? 'selected' : ''}>FY 2026 (RO)</option>
            <option value="2027" ${this.fiscalYear === 2027 ? 'selected' : ''}>FY 2027 (BPC)</option>
          </select>
        </label>
        <div style="display:flex;align-items:flex-end;gap:8px">
          ${canEdit ? '<button class="btn btn-primary" id="btn-mc-save-sim">Simpan Snapshot Simulasi</button>' : ''}
        </div>
      </div>
      <div id="mc-sim-preview"><div class="card muted">Menghitung simulasi manning...</div></div>
      <div class="card" style="margin-top:16px">
        <div class="card-header">
          <h3 class="card-title">Riwayat Simulasi &amp; Penetapan Standard Manning</h3>
          <span class="muted" style="font-size:12px">Alur: Simpan Simulasi &rarr; Ajukan Approval (MANNING_PLAN) &rarr; Terapkan ke Standard Manning.</span>
        </div>
        <div id="mc-sim-list" class="table-wrap"><div class="muted">Memuat riwayat simulasi...</div></div>
      </div>
    `;

    await App.renderLocationFilter(document.getElementById('mc-sim-loc'), this.simFilter, () => this.loadSimulationPreview(canEdit));
    document.getElementById('mc-sim-fy').addEventListener('change', (e) => {
      this.fiscalYear = Number(e.target.value);
      this.loadSimulationPreview(canEdit);
    });
    const saveBtn = document.getElementById('btn-mc-save-sim');
    if (saveBtn) saveBtn.addEventListener('click', () => this.openSaveSimModal(canEdit));

    await Promise.all([this.loadSimulationPreview(canEdit), this.loadSimulationList(canEdit)]);
  },

  async loadSimulationPreview(canEdit) {
    const data = await API.get('/api/manning-calc/preview' + API.qs({ ...this.simFilter, fiscal_year: this.fiscalYear }));
    const t = data.totals;
    const deltaSign = t.delta_std > 0 ? `+${t.delta_std}` : `${t.delta_std}`;

    const regRows = (data.by_region || []).map((r) => `
      <tr>
        <td><strong>${API.esc(r.region)}</strong></td>
        <td class="num">${r.positions}</td>
        <td class="num">${r.current_std_hc}</td>
        <td class="num"><strong>${r.recommended_hc}</strong></td>
        <td class="num"><span class="badge ${r.delta_std > 0 ? 'badge-amber' : (r.delta_std < 0 ? 'badge-blue' : 'badge-gray')}">${r.delta_std > 0 ? '+' : ''}${r.delta_std}</span></td>
        <td class="num">${r.actual_hc}</td>
        <td class="num">${r.mandah_hc > 0 ? '+' + r.mandah_hc : '—'}</td>
      </tr>
    `).join('');

    const lineRows = (data.lines || []).slice(0, 200).map((l) => `
      <tr>
        <td class="mono" style="font-size:11px">${API.esc(l.position_code)}</td>
        <td><strong>${API.esc(l.position_title)}</strong><div class="muted" style="font-size:11px">${API.esc(l.district || l.region || 'HQ')}</div></td>
        <td><span class="badge badge-gray">${API.esc(l.norm_code)}</span> <span class="muted" style="font-size:11px">${API.esc(l.method)}</span></td>
        <td style="font-size:11px">
          ${l.roster_factor > 1 ? `<span class="badge badge-blue">${API.esc(l.roster_system)}</span> ` : ''}
          ${l.microplanning_mode === 'GUIDE_PANCANG' ? '<span class="badge badge-amber">Guide</span> ' : ''}
          ${l.mandah_add > 0 ? `<span class="badge badge-amber">+${l.mandah_add} Mdh</span>` : ''}
        </td>
        <td class="num mono">${l.fte_final.toFixed(2)}</td>
        <td class="num">${l.current_std_hc}</td>
        <td class="num"><strong>${l.recommended_hc}</strong></td>
        <td class="num"><span class="badge ${l.delta_std > 0 ? 'badge-amber' : (l.delta_std < 0 ? 'badge-blue' : 'badge-gray')}">${l.delta_std > 0 ? '+' : ''}${l.delta_std}</span></td>
        <td class="num">${l.actual_hc}</td>
        <td class="muted" style="font-size:11px;max-width:260px">${API.esc(l.calc_detail)}</td>
      </tr>
    `).join('');

    const el = document.getElementById('mc-sim-preview');
    if (!el) return;
    el.innerHTML = `
      <div class="grid grid-4" style="margin-bottom:16px">
        <div class="kpi-card"><div class="kpi-label">Std Saat Ini</div><div class="kpi-value">${t.current_std_hc}</div><div class="kpi-sub">${t.position_count} posisi</div></div>
        <div class="kpi-card primary"><div class="kpi-label">Rekomendasi Kalkulator</div><div class="kpi-value">${t.recommended_hc}</div><div class="kpi-sub">Delta ${deltaSign} HC (${t.changed_positions} berubah)</div></div>
        <div class="kpi-card"><div class="kpi-label">Aktual HC</div><div class="kpi-value">${t.actual_hc}</div><div class="kpi-sub">Gap vs Rekom: ${t.actual_hc - t.recommended_hc}</div></div>
        <div class="kpi-card warn"><div class="kpi-label">Kontribusi Mandah</div><div class="kpi-value">+${t.total_mandah_hc}</div><div class="kpi-sub">Surveyor di camp terpisah</div></div>
      </div>

      <div class="card" style="margin-bottom:16px">
        <div class="card-header"><h3 class="card-title">Ringkasan Rekomendasi per Region</h3></div>
        <div class="table-wrap"><table>
          <thead><tr><th>Region</th><th class="num">Posisi</th><th class="num">Std Kini</th><th class="num">Rekomendasi</th><th class="num">Delta</th><th class="num">Aktual</th><th class="num">Mandah HC</th></tr></thead>
          <tbody>${regRows}</tbody>
        </table></div>
      </div>

      <div class="card">
        <div class="card-header">
          <h3 class="card-title">Rincian Kalkulasi per Posisi ${data.lines.length > 200 ? `(menampilkan 200 dari ${data.lines.length}, gunakan filter lokasi)` : `(${data.lines.length})`}</h3>
        </div>
        <div class="table-wrap"><table>
          <thead>
            <tr>
              <th>Kode</th><th>Posisi / Lokasi</th><th>Norma</th><th>Faktor</th>
              <th class="num">FTE</th><th class="num">Std Kini</th><th class="num">Rekom</th><th class="num">Delta</th><th class="num">Akt</th><th>Rincian Rumus</th>
            </tr>
          </thead>
          <tbody>${lineRows || '<tr><td colspan="10" class="muted">Tidak ada posisi pada filter ini.</td></tr>'}</tbody>
        </table></div>
      </div>
    `;
  },

  openSaveSimModal(canEdit) {
    App.openModal('Simpan Snapshot Simulasi Manning', `
      <form id="mc-save-sim-form" class="form-stack">
        <label><span>Nama Simulasi</span><input name="name" required value="Usulan Standard Manning FY ${this.fiscalYear}${this.simFilter.region ? ' - ' + this.simFilter.region : ''}"></label>
        <label><span>Catatan / Justifikasi</span><textarea name="notes" rows="3" placeholder="Penyesuaian berdasarkan luas efektif, roster, mandah, dan sistem mikroplanning..."></textarea></label>
      </form>
    `, `
      <button class="btn btn-secondary" onclick="App.closeModal()">Batal</button>
      <button class="btn btn-primary" id="btn-mc-sim-confirm">Simpan Snapshot</button>
    `);

    document.getElementById('btn-mc-sim-confirm').addEventListener('click', async () => {
      const f = document.getElementById('mc-save-sim-form');
      try {
        await API.post('/api/manning-calc/simulations', {
          name: f.name.value,
          notes: f.notes.value,
          fiscal_year: this.fiscalYear,
          ...this.simFilter
        });
        App.closeModal();
        API.toast('Snapshot simulasi berhasil disimpan.');
        this.loadSimulationList(canEdit);
      } catch (err) { API.toast(err.message, 'error'); }
    });
  },

  async loadSimulationList(canEdit) {
    const res = await API.get('/api/manning-calc/simulations' + API.qs({ fiscal_year: this.fiscalYear }));
    const items = res.items || [];
    const wrap = document.getElementById('mc-sim-list');
    if (!wrap) return;

    const stBadge = (s) => ({
      DRAFT: 'badge-gray', IN_REVIEW: 'badge-amber', REVISION: 'badge-amber',
      APPROVED: 'badge-green', APPLIED: 'badge-blue', REJECTED: 'badge-red'
    }[s] || 'badge-gray');

    wrap.innerHTML = `<table>
      <thead>
        <tr>
          <th>Kode</th><th>Nama Simulasi</th><th>Status</th><th class="num">Posisi</th>
          <th class="num">Std Kini</th><th class="num">Rekomendasi</th><th class="num">Delta</th><th>Aksi</th>
        </tr>
      </thead>
      <tbody>
        ${items.map((s) => `
          <tr>
            <td class="mono">${API.esc(s.code)}</td>
            <td><strong>${API.esc(s.name)}</strong><div class="muted" style="font-size:11px">oleh ${API.esc(s.created_by || '-')} · ${API.esc(s.created_at || '')}</div></td>
            <td><span class="badge ${stBadge(s.status)}">${API.esc(s.status)}</span></td>
            <td class="num">${s.total_positions}</td>
            <td class="num">${s.total_current_std}</td>
            <td class="num"><strong>${s.total_recommended_hc}</strong></td>
            <td class="num">${s.total_delta_std > 0 ? '+' : ''}${s.total_delta_std}</td>
            <td>
              <div class="btn-group">
                <a class="btn btn-secondary btn-sm" href="/api/manning-calc/simulations/${s.id}/export.csv" target="_blank">CSV</a>
                ${canEdit && ['DRAFT', 'REVISION', 'REJECTED'].includes(s.status)
                  ? `<button class="btn btn-primary btn-sm" data-sub-sim="${s.id}">Ajukan Approval</button>` : ''}
                ${canEdit && s.status === 'APPROVED'
                  ? `<button class="btn btn-primary btn-sm" data-app-sim="${s.id}">Terapkan ke Std</button>` : ''}
              </div>
            </td>
          </tr>
        `).join('') || '<tr><td colspan="8" class="muted">Belum ada snapshot simulasi tersimpan.</td></tr>'}
      </tbody>
    </table>`;

    wrap.querySelectorAll('[data-sub-sim]').forEach((b) => {
      b.addEventListener('click', async () => {
        if (!confirm('Ajukan simulasi ini ke Approval Workflow (MANNING_PLAN)?')) return;
        try {
          await API.post(`/api/manning-calc/simulations/${b.dataset.subSim}/submit`, {});
          API.toast('Simulasi diajukan untuk approval.');
          App.refreshApprovalBadge();
          this.loadSimulationList(canEdit);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });

    wrap.querySelectorAll('[data-app-sim]').forEach((b) => {
      b.addEventListener('click', async () => {
        if (!confirm('Terapkan hasil rekomendasi simulasi ini ke tabel Standard Manning FY ' + this.fiscalYear + '?')) return;
        try {
          await API.post(`/api/manning-calc/simulations/${b.dataset.appSim}/apply`, {});
          API.toast('Standard Manning berhasil diperbarui dari simulasi!');
          this.loadSimulationList(canEdit);
          this.loadSimulationPreview(canEdit);
        } catch (err) { API.toast(err.message, 'error'); }
      });
    });
  }
};
