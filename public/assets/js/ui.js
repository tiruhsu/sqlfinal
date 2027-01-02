export function esc(str) {
  if (str === null || str === undefined) return '';
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

export function statusPill(text) {
  const s = String(text || '');
  const green = ['使用中', '核可', '改善完成', '已完成', '已結案', '已完成報廢', '啟用', '無缺失', '生效中'];
  const red = ['報廢申請中', '待審核', '不核可', '退回重改', '停用', '有缺失', '已逾期'];
  let cls = 'pill-amber';
  if (green.some(k => s.includes(k))) cls = 'pill-green';
  else if (red.some(k => s.includes(k))) cls = 'pill-red';
  return `<span class="pill ${cls}">${esc(s)}</span>`;
}

export function toast(message, type = 'ok') {
  const root = document.getElementById('toast-root');
  const el = document.createElement('div');
  el.className = `toast ${type}`;
  el.textContent = message;
  root.appendChild(el);
  setTimeout(() => el.remove(), 3200);
}

export function openModal(title, bodyHtml, onMount) {
  const root = document.getElementById('modal-root');
  root.innerHTML = `
    <div class="modal-box glass-panel" role="dialog" aria-modal="true">
      <div class="modal-head">
        <h3>${esc(title)}</h3>
        <button type="button" class="btn btn-sm" id="modal-close-btn">關閉</button>
      </div>
      <div id="modal-body">${bodyHtml}</div>
    </div>
  `;
  root.classList.remove('hidden');
  const close = () => {
    root.classList.add('hidden');
    root.innerHTML = '';
  };
  root.querySelector('#modal-close-btn').onclick = close;
  root.onclick = (e) => { if (e.target === root) close(); };
  if (onMount) onMount(root.querySelector('#modal-body'), close);
  return close;
}

export function openDrawer(title, bodyHtml, onMount) {
  const root = document.getElementById('drawer-root');
  root.innerHTML = `
    <div class="drawer-box glass-panel" role="dialog" aria-modal="true">
      <div class="modal-head">
        <h3>${esc(title)}</h3>
        <button type="button" class="btn btn-sm" id="drawer-close-btn">關閉</button>
      </div>
      <div id="drawer-body">${bodyHtml}</div>
    </div>
  `;
  root.classList.remove('hidden');
  const close = () => {
    root.classList.add('hidden');
    root.innerHTML = '';
  };
  root.querySelector('#drawer-close-btn').onclick = close;
  root.onclick = (e) => { if (e.target === root) close(); };
  if (onMount) onMount(root.querySelector('#drawer-body'), close);
  return close;
}

export function showRecipientsModal(title, recipients) {
  const rows = Array.isArray(recipients) ? recipients : [recipients];
  const html = rows.length === 0
    ? '<div class="empty-state">沒有待通知的收件人（可能皆已寄送過通知）。</div>'
    : `
      <p style="color:var(--text-muted);margin-top:0;">已於資料庫記錄通知日期，以下為通知收件人清單（未實際寄信）：</p>
      <div class="table-wrap">
        <table>
          <thead><tr><th>收件人</th><th>Email</th><th>財產編號</th><th>設備名稱</th></tr></thead>
          <tbody>
            ${rows.map(r => `
              <tr>
                <td>${esc(r.custodian_name || r.applicant_name || '')}</td>
                <td>${esc(r.email || '—')}</td>
                <td>${esc(r.property_id || r.snapshot_property_id || '')}</td>
                <td>${esc(r.equipment_name || r.snapshot_equipment_name || '')}</td>
              </tr>
            `).join('')}
          </tbody>
        </table>
      </div>
    `;
  openModal(title, html);
}
