import { api } from '../api.js';
import { esc, statusPill, openModal, toast } from '../ui.js';

export async function renderAnnouncements(container, user) {
  const canManage = Boolean(user.is_manager || user.is_handler);

  async function load() {
    const rows = await api('/api/announcements' + (canManage ? '?all=1' : ''));

    container.innerHTML = `
      <div class="page-header">
        <div>
          <h2>系統公告</h2>
          <p>${canManage ? '檢視所有公告，並可發布、編輯或刪除自己發布的公告' : '目前生效中的抽查時程、報廢庫房開放與重要事項公告'}</p>
        </div>
        ${canManage ? '<button class="btn btn-primary" id="btn-new-ann">+ 發布公告</button>' : ''}
      </div>

      <div class="table-panel glass-panel">
        <div class="table-wrap">
          <table>
            <thead><tr><th>類別</th><th>標題 / 內容</th><th>生效期間</th><th>發布人</th><th>狀態</th>${canManage ? '<th>操作</th>' : ''}</tr></thead>
            <tbody>
              ${rows.length === 0 ? `<tr><td colspan="${canManage ? 6 : 5}" class="empty-state">目前沒有公告</td></tr>` : rows.map(a => `
                <tr>
                  <td><span class="pill pill-purple">${esc(a.announcement_type)}</span></td>
                  <td><strong>${esc(a.title)}</strong><div style="font-size:12.5px;color:var(--text-muted);white-space:pre-wrap;">${esc(a.content)}</div></td>
                  <td>${esc(a.effective_date)} ~ ${esc(a.expiry_date)}</td>
                  <td>${esc(a.publisher_name)}</td>
                  <td>${statusPill(a.is_effective ? '生效中' : '非生效期間')}</td>
                  ${canManage ? `
                    <td>
                      ${a.publisher_id === user.user_id ? `
                        <div class="btn-group">
                          <button class="btn btn-sm" data-edit-a="${a.announcement_id}">編輯</button>
                          <button class="btn btn-sm btn-danger" data-del-a="${a.announcement_id}">刪除</button>
                        </div>
                      ` : '—'}
                    </td>
                  ` : ''}
                </tr>
              `).join('')}
            </tbody>
          </table>
        </div>
      </div>
    `;

    if (canManage) {
      document.getElementById('btn-new-ann').onclick = () => openAnnModal(null, load);
      container.querySelectorAll('[data-edit-a]').forEach(b => {
        b.onclick = () => openAnnModal(rows.find(x => x.announcement_id === Number(b.dataset.editA)), load);
      });
      container.querySelectorAll('[data-del-a]').forEach(b => {
        b.onclick = async () => {
          try {
            await api(`/api/announcements/${b.dataset.delA}`, { method: 'DELETE' });
            toast('公告已刪除');
            await load();
          } catch (err) { toast(err.message, 'err'); }
        };
      });
    }
  }

  await load();
}

function openAnnModal(ann, onDone) {
  const isEdit = Boolean(ann);
  const today = new Date().toISOString().slice(0, 10);
  openModal(isEdit ? '編輯公告' : '發布公告', `
    <form id="ann-form" class="form-stack">
      <label class="field"><span>公告類別 *</span>
        <select class="select" name="announcement_type">
          ${['抽查時程', '報廢庫房開放', '其他重要事項'].map(t => `<option value="${t}" ${ann?.announcement_type === t ? 'selected' : ''}>${t}</option>`).join('')}
        </select>
      </label>
      <label class="field"><span>標題 *</span><input class="input" name="title" value="${esc(ann?.title || '')}" required /></label>
      <label class="field"><span>內容 *</span><textarea class="textarea" name="content" required>${esc(ann?.content || '')}</textarea></label>
      <div class="form-grid">
        <label class="field"><span>生效日期 *</span><input class="input" type="date" name="effective_date" value="${esc(ann?.effective_date || today)}" required /></label>
        <label class="field"><span>截止日期 *</span><input class="input" type="date" name="expiry_date" value="${esc(ann?.expiry_date || today)}" required /></label>
      </div>
      <div class="modal-foot"><button type="submit" class="btn btn-primary">${isEdit ? '儲存' : '發布'}</button></div>
    </form>
  `, (el, close) => {
    el.querySelector('#ann-form').onsubmit = async (e) => {
      e.preventDefault();
      const fd = new FormData(e.target);
      const body = {
        announcement_type: fd.get('announcement_type'),
        title: fd.get('title'),
        content: fd.get('content'),
        effective_date: fd.get('effective_date'),
        expiry_date: fd.get('expiry_date'),
      };
      try {
        if (isEdit) await api(`/api/announcements/${ann.announcement_id}`, { method: 'PATCH', body });
        else await api('/api/announcements', { method: 'POST', body });
        toast(isEdit ? '公告已更新' : '公告已發布');
        close();
        await onDone();
      } catch (err) { toast(err.message, 'err'); }
    };
  });
}
