import { api } from '../api.js';
import { esc, statusPill, openModal, openDrawer, toast } from '../ui.js';

export async function renderEquipment(container) {
  const [units, custodians] = await Promise.all([api('/api/units'), api('/api/custodians')]);

  container.innerHTML = `
    <div class="page-header">
      <div>
        <h2>我的設備</h2>
        <p>查詢、新增與維護本人保管之設備，支援異動紀錄、維修歷程與報廢申請</p>
      </div>
      <button class="btn btn-primary" id="btn-add-eq">+ 新增設備</button>
    </div>

    <div class="table-panel glass-panel">
      <div class="panel-head">
        <div class="toolbar-controls">
          <input class="input" id="eq-q-pid" placeholder="財產編號..." />
          <input class="input" id="eq-q-name" placeholder="設備名稱..." />
          <select class="select" id="eq-q-status">
            <option value="">全部狀態</option>
            <option value="使用中">使用中</option>
            <option value="報廢申請中">報廢申請中</option>
          </select>
          <select class="select" id="eq-q-exp">
            <option value="">屆齡篩選</option>
            <option value="true">已屆齡</option>
            <option value="false">未屆齡</option>
          </select>
          <button class="btn btn-sm" id="eq-q-go">篩選</button>
        </div>
      </div>
      <div class="table-wrap">
        <table>
          <thead><tr><th>財產編號</th><th>設備名稱</th><th>所屬單位</th><th>存放位置</th><th>屆齡日期</th><th>狀態</th><th>操作</th></tr></thead>
          <tbody id="eq-tbody"></tbody>
        </table>
      </div>
    </div>
  `;

  async function loadList() {
    const qs = new URLSearchParams();
    const pid = document.getElementById('eq-q-pid').value.trim();
    const name = document.getElementById('eq-q-name').value.trim();
    const status = document.getElementById('eq-q-status').value;
    const exp = document.getElementById('eq-q-exp').value;
    if (pid) qs.set('property_id', pid);
    if (name) qs.set('equipment_name', name);
    if (status) qs.set('status', status);
    if (exp) qs.set('is_expired', exp);

    const rows = await api('/api/equipment' + (qs.toString() ? `?${qs}` : ''));
    const tbody = document.getElementById('eq-tbody');
    tbody.innerHTML = rows.length === 0
      ? '<tr><td colspan="7" class="empty-state">目前沒有符合條件的設備</td></tr>'
      : rows.map(r => `
        <tr>
          <td><code>${esc(r.property_id)}</code></td>
          <td><strong>${esc(r.equipment_name)}</strong><div style="font-size:12px;color:var(--text-muted);">${esc(r.spec_model || '')}</div></td>
          <td>${esc(r.unit_name)}</td>
          <td>${esc(r.location)}</td>
          <td>${esc(r.expiry_date)} ${r.is_expired ? '<span class="pill pill-amber">已屆齡</span>' : ''}</td>
          <td>${statusPill(r.status)}</td>
          <td><button class="btn btn-sm" data-open-eq="${esc(r.property_id)}">詳情 / 操作</button></td>
        </tr>
      `).join('');

    tbody.querySelectorAll('[data-open-eq]').forEach(btn => {
      btn.onclick = () => openEquipmentDrawer(btn.dataset.openEq, units, custodians, loadList);
    });
  }

  document.getElementById('eq-q-go').onclick = loadList;
  document.getElementById('btn-add-eq').onclick = () => openCreateEqModal(units, loadList);
  await loadList();
}

function openCreateEqModal(units, onDone) {
  openModal('新增設備', `
    <form id="create-eq-form" class="form-stack">
      <div class="form-grid">
        <label class="field"><span>財產編號 *</span><input class="input" name="property_id" required /></label>
        <label class="field"><span>設備名稱 *</span><input class="input" name="equipment_name" required /></label>
        <label class="field"><span>規格型號</span><input class="input" name="spec_model" /></label>
        <label class="field"><span>購入日期 *</span><input class="input" name="purchase_date" type="date" required /></label>
        <label class="field"><span>使用年限（年）*</span><input class="input" name="useful_life_years" type="number" min="1" value="5" required /></label>
        <label class="field"><span>購入金額 *</span><input class="input" name="purchase_amount" type="number" min="0" step="0.01" required /></label>
        <label class="field"><span>經費來源 *</span><input class="input" name="funding_source" value="校務基金" required /></label>
        <label class="field"><span>存放位置 *</span><input class="input" name="location" required /></label>
        <label class="field"><span>所屬單位 *</span>
          <select class="select" name="unit_id">${units.map(u => `<option value="${u.unit_id}">${esc(u.unit_name)}</option>`).join('')}</select>
        </label>
      </div>
      <div class="modal-foot"><button type="submit" class="btn btn-primary">建立設備</button></div>
    </form>
  `, (el, close) => {
    el.querySelector('#create-eq-form').onsubmit = async (e) => {
      e.preventDefault();
      const fd = new FormData(e.target);
      try {
        await api('/api/equipment', {
          method: 'POST',
          body: {
            property_id: fd.get('property_id'),
            equipment_name: fd.get('equipment_name'),
            spec_model: fd.get('spec_model') || null,
            purchase_date: fd.get('purchase_date'),
            useful_life_years: Number(fd.get('useful_life_years')),
            purchase_amount: Number(fd.get('purchase_amount')),
            funding_source: fd.get('funding_source'),
            location: fd.get('location'),
            unit_id: Number(fd.get('unit_id')),
          },
        });
        toast('設備已新增');
        close();
        await onDone();
      } catch (err) { toast(err.message, 'err'); }
    };
  });
}

async function openEquipmentDrawer(propertyId, units, custodians, onRefresh) {
  const [eq, logs, maints] = await Promise.all([
    api(`/api/equipment/${encodeURIComponent(propertyId)}`),
    api(`/api/equipment/${encodeURIComponent(propertyId)}/change-logs`),
    api(`/api/equipment/${encodeURIComponent(propertyId)}/maintenance`),
  ]);

  const disabled = eq.status === '報廢申請中';
  openDrawer(`設備詳情：${eq.property_id}`, `
    <div style="margin-bottom:14px;display:flex;align-items:center;justify-content:space-between;gap:8px;">
      <div><strong>${esc(eq.equipment_name)}</strong> ${statusPill(eq.status)}</div>
      ${!disabled ? `<button class="btn btn-sm btn-danger" id="btn-apply-scrap">申請報廢</button>` : ''}
    </div>

    <form id="edit-eq-form" class="form-stack" style="margin-bottom:22px;">
      <div class="form-grid">
        <label class="field"><span>設備名稱</span><input class="input" name="equipment_name" value="${esc(eq.equipment_name)}" ${disabled ? 'disabled' : ''} /></label>
        <label class="field"><span>存放位置</span><input class="input" name="location" value="${esc(eq.location)}" ${disabled ? 'disabled' : ''} /></label>
        <label class="field"><span>保管人移轉</span>
          <select class="select" name="custodian_id" ${disabled ? 'disabled' : ''}>
            ${custodians.map(c => `<option value="${c.user_id}" ${c.user_id === eq.custodian_id ? 'selected' : ''}>${esc(c.name)} (${esc(c.unit_name)})</option>`).join('')}
          </select>
        </label>
        <label class="field"><span>所屬單位</span>
          <select class="select" name="unit_id" ${disabled ? 'disabled' : ''}>
            ${units.map(u => `<option value="${u.unit_id}" ${u.unit_id === eq.unit_id ? 'selected' : ''}>${esc(u.unit_name)}</option>`).join('')}
          </select>
        </label>
      </div>
      ${!disabled ? '<button type="submit" class="btn btn-primary btn-sm">儲存修改並寫入異動紀錄</button>' : '<div style="font-size:12px;color:var(--amber-text);">報廢申請中，已鎖定基本資料與維修修改。</div>'}
    </form>

    <h4 style="margin:0 0 8px;">維修紀錄 (${maints.length}) ${!disabled ? '<button class="btn btn-sm" id="btn-add-maint" style="margin-left:8px;">+ 新增報修</button>' : ''}</h4>
    <div class="table-wrap" style="margin-bottom:20px;">
      <table>
        <thead><tr><th>日期</th><th>故障原因</th><th>狀態</th><th>完工日</th></tr></thead>
        <tbody>
          ${maints.length === 0 ? '<tr><td colspan="4" class="empty-state">尚無維修紀錄</td></tr>' : maints.map(m => `
            <tr>
              <td>${esc(m.repair_date)}</td>
              <td>${esc(m.fault_reason)}</td>
              <td>${statusPill(m.repair_status)}</td>
              <td>${esc(m.completion_date || '—')}</td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    </div>

    <h4 style="margin:0 0 8px;">異動紀錄 (${logs.length})</h4>
    <div class="table-wrap">
      <table>
        <thead><tr><th>#</th><th>時間</th><th>類別</th><th>異動後內容</th></tr></thead>
        <tbody>
          ${logs.length === 0 ? '<tr><td colspan="4" class="empty-state">尚無異動紀錄</td></tr>' : logs.map(l => `
            <tr><td>${l.change_seq}</td><td>${esc(l.change_date)}</td><td>${esc(l.change_type)}</td><td>${esc(l.after_value)}</td></tr>
          `).join('')}
        </tbody>
      </table>
    </div>
  `, (el, close) => {
    const form = el.querySelector('#edit-eq-form');
    form.onsubmit = async (e) => {
      e.preventDefault();
      const fd = new FormData(form);
      try {
        await api(`/api/equipment/${encodeURIComponent(propertyId)}`, {
          method: 'PATCH',
          body: {
            equipment_name: fd.get('equipment_name'),
            location: fd.get('location'),
            custodian_id: Number(fd.get('custodian_id')),
            unit_id: Number(fd.get('unit_id')),
          },
        });
        toast('設備已更新');
        close();
        await onRefresh();
      } catch (err) { toast(err.message, 'err'); }
    };

    const scrapBtn = el.querySelector('#btn-apply-scrap');
    if (scrapBtn) {
      scrapBtn.onclick = () => {
        openModal(`申請報廢：${propertyId}`, `
          <form id="scrap-apply-form" class="form-stack">
            <label class="field"><span>報廢原因 *</span><textarea class="textarea" name="reason" required></textarea></label>
            <div class="modal-foot"><button type="submit" class="btn btn-primary">送出報廢申請</button></div>
          </form>
        `, (mEl, mClose) => {
          mEl.querySelector('#scrap-apply-form').onsubmit = async (e) => {
            e.preventDefault();
            try {
              await api('/api/scrap', { method: 'POST', body: { property_id: propertyId, reason: new FormData(e.target).get('reason') } });
              toast('報廢申請已送出');
              mClose();
              close();
              await onRefresh();
            } catch (err) { toast(err.message, 'err'); }
          };
        });
      };
    }

    const maintBtn = el.querySelector('#btn-add-maint');
    if (maintBtn) {
      maintBtn.onclick = () => {
        const today = new Date().toISOString().slice(0, 10);
        openModal(`新增報修：${propertyId}`, `
          <form id="maint-form" class="form-stack">
            <label class="field"><span>報修日期 *</span><input class="input" type="date" name="repair_date" value="${today}" required /></label>
            <label class="field"><span>故障原因 *</span><textarea class="textarea" name="fault_reason" required></textarea></label>
            <div class="modal-foot"><button type="submit" class="btn btn-primary">送出報修</button></div>
          </form>
        `, (mEl, mClose) => {
          mEl.querySelector('#maint-form').onsubmit = async (e) => {
            e.preventDefault();
            const fd = new FormData(e.target);
            try {
              await api(`/api/equipment/${encodeURIComponent(propertyId)}/maintenance`, {
                method: 'POST',
                body: { repair_date: fd.get('repair_date'), fault_reason: fd.get('fault_reason') },
              });
              toast('報修紀錄已新增');
              mClose();
              close();
              await onRefresh();
            } catch (err) { toast(err.message, 'err'); }
          };
        });
      };
    }
  });
}
