import { api } from '../api.js';
import { esc, statusPill, openModal, toast } from '../ui.js';

export async function renderAdminUsers(container, currentUser) {
  let activeTab = 'users';

  async function load() {
    const [users, units] = await Promise.all([
      api('/api/admin/users'),
      api('/api/units'),
    ]);

    container.innerHTML = `
      <div class="page-header">
        <div>
          <h2>人員與單位管理</h2>
          <p>設備管理人員專用：新增人員、指派角色、停用帳號、重設密碼與維護單位</p>
        </div>
        <div class="btn-group">
          <button class="btn btn-primary" id="btn-new-user">+ 新增人員</button>
          <button class="btn" id="btn-new-unit">+ 新增單位</button>
        </div>
      </div>

      <div class="sub-tabs">
        <button class="sub-tab ${activeTab === 'users' ? 'active' : ''}" data-t="users">人員清單 (${users.length})</button>
        <button class="sub-tab ${activeTab === 'units' ? 'active' : ''}" data-t="units">單位清單 (${units.length})</button>
      </div>

      <div class="table-panel glass-panel" id="admin-panel"></div>
    `;

    container.querySelectorAll('.sub-tab').forEach(b => {
      b.onclick = () => { activeTab = b.dataset.t; drawPanel(); };
    });

    document.getElementById('btn-new-user').onclick = () => openUserModal(null, units, load);
    document.getElementById('btn-new-unit').onclick = () => openUnitModal(null, load);

    function drawPanel() {
      const panel = document.getElementById('admin-panel');
      if (activeTab === 'users') {
        panel.innerHTML = `
          <div class="table-wrap">
            <table>
              <thead>
                <tr><th>ID</th><th>姓名 / 職稱</th><th>帳號</th><th>所屬單位</th><th>角色</th><th>狀態</th><th>操作</th></tr>
              </thead>
              <tbody>
                ${users.map(u => {
                  const roles = [];
                  if (u.is_custodian) roles.push(`保管人(${u.person_type})`);
                  if (u.is_manager) roles.push(`管理員#${u.manager_office_ext}`);
                  if (u.is_handler) roles.push(`報廢#${u.handler_office_ext}`);
                  return `
                    <tr>
                      <td>${u.user_id}</td>
                      <td><strong>${esc(u.name)}</strong><div style="font-size:12px;color:var(--text-muted);">${esc(u.job_title || '')}</div></td>
                      <td><code>${esc(u.account)}</code></td>
                      <td>${esc(u.unit_name)}</td>
                      <td>${roles.map(r => `<span class="pill pill-purple" style="margin:2px;">${esc(r)}</span>`).join('')}</td>
                      <td>${statusPill(u.is_active ? '啟用' : '停用')}</td>
                      <td>
                        <div class="btn-group">
                          <button class="btn btn-sm" data-edit-u="${u.user_id}">編輯</button>
                          <button class="btn btn-sm" data-pwd-u="${u.user_id}">重設密碼</button>
                          ${u.user_id !== currentUser.user_id ? `<button class="btn btn-sm ${u.is_active ? 'btn-danger' : ''}" data-toggle-u="${u.user_id}" data-active="${u.is_active ? '1' : '0'}">${u.is_active ? '停用' : '啟用'}</button>` : ''}
                        </div>
                      </td>
                    </tr>
                  `;
                }).join('')}
              </tbody>
            </table>
          </div>
        `;
        panel.querySelectorAll('[data-edit-u]').forEach(btn => {
          btn.onclick = () => openUserModal(users.find(x => x.user_id === Number(btn.dataset.editU)), units, load);
        });
        panel.querySelectorAll('[data-pwd-u]').forEach(btn => {
          btn.onclick = () => openResetPwdModal(users.find(x => x.user_id === Number(btn.dataset.pwdU)));
        });
        panel.querySelectorAll('[data-toggle-u]').forEach(btn => {
          btn.onclick = async () => {
            const uid = Number(btn.dataset.toggleU);
            const nextActive = btn.dataset.active !== '1';
            try {
              await api(`/api/admin/users/${uid}`, { method: 'PATCH', body: { is_active: nextActive } });
              toast(nextActive ? '已啟用帳號' : '已停用帳號並撤銷登入憑證');
              await load();
            } catch (err) { toast(err.message, 'err'); }
          };
        });
      } else {
        panel.innerHTML = `
          <div class="table-wrap">
            <table>
              <thead><tr><th>單位編號</th><th>單位名稱</th><th>單位類別</th><th>操作</th></tr></thead>
              <tbody>
                ${units.map(un => `
                  <tr>
                    <td>${un.unit_id}</td>
                    <td><strong>${esc(un.unit_name)}</strong></td>
                    <td><span class="pill pill-purple">${esc(un.unit_type)}</span></td>
                    <td><button class="btn btn-sm" data-edit-unit="${un.unit_id}">編輯</button></td>
                  </tr>
                `).join('')}
              </tbody>
            </table>
          </div>
        `;
        panel.querySelectorAll('[data-edit-unit]').forEach(btn => {
          btn.onclick = () => openUnitModal(units.find(x => x.unit_id === Number(btn.dataset.editUnit)), load);
        });
      }
    }
    drawPanel();
  }

  await load();
}

function openUserModal(user, units, onDone) {
  const isEdit = Boolean(user);
  const html = `
    <form id="user-form" class="form-stack">
      <div class="form-grid">
        <label class="field"><span>姓名 *</span><input class="input" name="name" value="${esc(user?.name || '')}" required /></label>
        <label class="field"><span>職稱</span><input class="input" name="job_title" value="${esc(user?.job_title || '')}" /></label>
        <label class="field"><span>電話</span><input class="input" name="phone" value="${esc(user?.phone || '')}" /></label>
        <label class="field"><span>Email</span><input class="input" name="email" type="email" value="${esc(user?.email || '')}" /></label>
        ${!isEdit ? `<label class="field"><span>登入帳號 *</span><input class="input" name="account" required /></label>` : ''}
        ${!isEdit ? `<label class="field"><span>初始密碼（至少 8 碼）*</span><input class="input" name="password" type="password" minlength="8" required /></label>` : ''}
        <label class="field">
          <span>所屬單位 *</span>
          <select class="select" name="unit_id" required>
            ${units.map(u => `<option value="${u.unit_id}" ${user?.unit_id === u.unit_id ? 'selected' : ''}>${esc(u.unit_name)}</option>`).join('')}
          </select>
        </label>
      </div>

      <div class="field">
        <span>角色指派（至少勾選一項，可複選）</span>
        <div class="check-row">
          <input type="checkbox" id="r-cust" ${user?.is_custodian ? 'checked' : ''} />
          <label for="r-cust" style="flex:1;">財產保管人</label>
          <select class="select" id="r-ptype" style="width:130px;">
            <option value="教師" ${user?.person_type === '教師' ? 'selected' : ''}>教師</option>
            <option value="職員" ${user?.person_type === '職員' ? 'selected' : ''}>職員</option>
          </select>
        </div>
        <div class="check-row">
          <input type="checkbox" id="r-mgr" ${user?.is_manager ? 'checked' : ''} />
          <label for="r-mgr" style="flex:1;">設備管理人員（管理員）</label>
          <input class="input" id="r-mext" placeholder="辦公室分機" style="width:130px;" value="${esc(user?.manager_office_ext || '')}" />
        </div>
        <div class="check-row">
          <input type="checkbox" id="r-hdl" ${user?.is_handler ? 'checked' : ''} />
          <label for="r-hdl" style="flex:1;">報廢處理人員</label>
          <input class="input" id="r-hext" placeholder="辦公室分機" style="width:130px;" value="${esc(user?.handler_office_ext || '')}" />
        </div>
      </div>

      <div class="modal-foot">
        <button type="submit" class="btn btn-primary">${isEdit ? '儲存變更' : '建立人員'}</button>
      </div>
    </form>
  `;

  openModal(isEdit ? `編輯人員：${user.name}` : '新增人員', html, (bodyEl, close) => {
    bodyEl.querySelector('#user-form').onsubmit = async (e) => {
      e.preventDefault();
      const fd = new FormData(e.target);
      const roles = {};
      if (bodyEl.querySelector('#r-cust').checked) {
        roles.custodian = { person_type: bodyEl.querySelector('#r-ptype').value };
      }
      if (bodyEl.querySelector('#r-mgr').checked) {
        roles.manager = { office_ext: bodyEl.querySelector('#r-mext').value.trim() };
      }
      if (bodyEl.querySelector('#r-hdl').checked) {
        roles.handler = { office_ext: bodyEl.querySelector('#r-hext').value.trim() };
      }

      const payload = {
        name: fd.get('name'),
        job_title: fd.get('job_title') || null,
        phone: fd.get('phone') || null,
        email: fd.get('email') || null,
        unit_id: Number(fd.get('unit_id')),
        roles,
      };
      if (!isEdit) {
        payload.account = fd.get('account');
        payload.password = fd.get('password');
      }

      try {
        if (isEdit) {
          await api(`/api/admin/users/${user.user_id}`, { method: 'PATCH', body: payload });
          toast('人員資料已更新');
        } else {
          await api('/api/admin/users', { method: 'POST', body: payload });
          toast('已新增人員');
        }
        close();
        await onDone();
      } catch (err) {
        toast(err.message, 'err');
      }
    };
  });
}

function openResetPwdModal(user) {
  openModal(`重設密碼：${user.name}`, `
    <form id="rp-form" class="form-stack">
      <label class="field">
        <span>新密碼（至少 8 個字元）</span>
        <input class="input" type="password" name="new_password" minlength="8" required />
      </label>
      <div class="modal-foot"><button type="submit" class="btn btn-primary">確認重設</button></div>
    </form>
  `, (el, close) => {
    el.querySelector('#rp-form').onsubmit = async (e) => {
      e.preventDefault();
      const new_password = new FormData(e.target).get('new_password');
      try {
        await api(`/api/admin/users/${user.user_id}/reset-password`, { method: 'POST', body: { new_password } });
        toast('密碼已重設並撤銷舊憑證');
        close();
      } catch (err) { toast(err.message, 'err'); }
    };
  });
}

function openUnitModal(unit, onDone) {
  const isEdit = Boolean(unit);
  openModal(isEdit ? '編輯單位' : '新增單位', `
    <form id="unit-form" class="form-stack">
      <label class="field"><span>單位名稱 *</span><input class="input" name="unit_name" value="${esc(unit?.unit_name || '')}" required /></label>
      <label class="field">
        <span>單位類別 *</span>
        <select class="select" name="unit_type">
          ${['行政單位', '教學單位', '研究單位'].map(t => `<option value="${t}" ${unit?.unit_type === t ? 'selected' : ''}>${t}</option>`).join('')}
        </select>
      </label>
      <div class="modal-foot"><button type="submit" class="btn btn-primary">儲存</button></div>
    </form>
  `, (el, close) => {
    el.querySelector('#unit-form').onsubmit = async (e) => {
      e.preventDefault();
      const fd = new FormData(e.target);
      const body = { unit_name: fd.get('unit_name'), unit_type: fd.get('unit_type') };
      try {
        if (isEdit) await api(`/api/admin/units/${unit.unit_id}`, { method: 'PATCH', body });
        else await api('/api/admin/units', { method: 'POST', body });
        toast(isEdit ? '單位已更新' : '單位已新增');
        close();
        await onDone();
      } catch (err) { toast(err.message, 'err'); }
    };
  });
}
