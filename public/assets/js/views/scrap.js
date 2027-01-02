import { api } from '../api.js';
import { esc, statusPill, openModal, toast, showRecipientsModal } from '../ui.js';

export async function renderScrap(container, user, mode) {
  async function load() {
    const isHandler = mode === 'handler';
    const rows = await api(isHandler ? '/api/scrap' : '/api/scrap?scope=mine');

    container.innerHTML = `
      <div class="page-header">
        <div>
          <h2>${isHandler ? '報廢審核與作業' : '我的報廢申請'}</h2>
          <p>${isHandler ? '審核報廢申請、寄出核准通知並登錄完成報廢（將刪除設備並保留快照）' : '查詢本人提出的報廢申請進度'}</p>
        </div>
      </div>

      <div class="table-panel glass-panel">
        <div class="table-wrap">
          <table>
            <thead>
              <tr><th>申請#</th><th>財產編號 / 設備名稱</th><th>申請人 / 日期</th><th>報廢原因</th><th>進度</th><th>審核意見</th>${isHandler ? '<th>操作</th>' : ''}</tr>
            </thead>
            <tbody>
              ${rows.length === 0 ? `<tr><td colspan="${isHandler ? 7 : 6}" class="empty-state">目前沒有報廢申請紀錄</td></tr>` : rows.map(r => `
                <tr>
                  <td>#${r.application_id}</td>
                  <td><code>${esc(r.snapshot_property_id)}</code><div>${esc(r.snapshot_equipment_name)}</div></td>
                  <td>${esc(r.applicant_name)}<div style="font-size:12px;color:var(--text-muted);">${esc(r.application_date)}</div></td>
                  <td>${esc(r.scrap_reason)}</td>
                  <td>${statusPill(r.progress)}</td>
                  <td>${esc(r.review_comment || '—')}</td>
                  ${isHandler ? `
                    <td>
                      <div class="btn-group">
                        ${r.review_result === '待審核' ? `<button class="btn btn-sm btn-primary" data-rev="${r.application_id}">審核</button>` : ''}
                        ${r.review_result === '核可' && !r.approval_notice_date ? `<button class="btn btn-sm btn-primary" data-not="${r.application_id}">核准通知</button>` : ''}
                        ${r.review_result === '核可' && r.approval_notice_date && !r.scrap_completion_date ? `<button class="btn btn-sm btn-danger" data-comp="${r.application_id}">完成報廢</button>` : ''}
                      </div>
                    </td>
                  ` : ''}
                </tr>
              `).join('')}
            </tbody>
          </table>
        </div>
      </div>
    `;

    if (isHandler) {
      container.querySelectorAll('[data-rev]').forEach(b => {
        b.onclick = () => {
          const id = b.dataset.rev;
          openModal(`審核報廢申請 #${id}`, `
            <form id="rev-form" class="form-stack">
              <label class="field"><span>審核結果</span>
                <select class="select" name="approved">
                  <option value="true">核可</option>
                  <option value="false">不核可（設備恢復使用中）</option>
                </select>
              </label>
              <label class="field"><span>審核意見 *</span><textarea class="textarea" name="comment" required></textarea></label>
              <div class="modal-foot"><button type="submit" class="btn btn-primary">送出審核</button></div>
            </form>
          `, (el, close) => {
            el.querySelector('#rev-form').onsubmit = async (e) => {
              e.preventDefault();
              const fd = new FormData(e.target);
              try {
                await api(`/api/scrap/${id}/review`, {
                  method: 'POST',
                  body: { approved: fd.get('approved') === 'true', comment: fd.get('comment') },
                });
                toast('已完成審核');
                close();
                await load();
              } catch (err) { toast(err.message, 'err'); }
            };
          });
        };
      });

      container.querySelectorAll('[data-not]').forEach(b => {
        b.onclick = async () => {
          const id = b.dataset.not;
          try {
            const rec = await api(`/api/scrap/${id}/notify`, { method: 'POST' });
            showRecipientsModal(`報廢核准通知收件人（申請 #${id}）`, [rec]);
            await load();
          } catch (err) { toast(err.message, 'err'); }
        };
      });

      container.querySelectorAll('[data-comp]').forEach(b => {
        b.onclick = () => {
          const id = b.dataset.comp;
          openModal(`確認完成報廢 #${id}`, `
            <p style="color:var(--amber-text);">完成報廢後將自 <code>EQUIPMENT</code> 刪除該設備資料，但報廢申請與快照會永久保留。確定執行？</p>
            <div class="modal-foot"><button class="btn btn-danger" id="confirm-comp">確認完成報廢</button></div>
          `, (el, close) => {
            el.querySelector('#confirm-comp').onclick = async () => {
              try {
                await api(`/api/scrap/${id}/complete`, { method: 'POST' });
                toast('已完成報廢並保留快照');
                close();
                await load();
              } catch (err) { toast(err.message, 'err'); }
            };
          });
        };
      });
    }
  }

  await load();
}
