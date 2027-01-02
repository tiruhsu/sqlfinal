import { api } from '../api.js';
import { esc, statusPill, openModal, toast, showRecipientsModal } from '../ui.js';

export async function renderInspection(container, user, mode) {
  if (mode === 'custodian') {
    await renderCustodianDefects(container);
  } else {
    await renderManagerInspection(container);
  }
}

async function renderCustodianDefects(container) {
  const res = await api('/api/inspection/results?scope=mine');
  const audits = res.audits || [];
  const defects = res.defects || [];

  container.innerHTML = `
    <div class="page-header">
      <div>
        <h2>抽查缺失改善</h2>
        <p>僅顯示本人保管設備的受抽查清單與缺失項目，並可填報改善情形</p>
      </div>
    </div>

    <div class="table-panel glass-panel" style="margin-bottom:18px;">
      <div class="panel-head"><h3>本人設備受抽查清單 (${audits.length})</h3></div>
      <div class="table-wrap">
        <table>
          <thead><tr><th>學年度</th><th>財產編號</th><th>設備名稱</th><th>通知日期</th><th>抽查日期</th><th>查核狀態</th><th>抽查結果</th></tr></thead>
          <tbody>
            ${audits.length === 0 ? '<tr><td colspan="7" class="empty-state">目前沒有待抽查或受抽查的本人設備</td></tr>' : audits.map(a => `
              <tr>
                <td>${esc(a.academic_year)}</td>
                <td><code>${esc(a.property_id)}</code></td>
                <td>${esc(a.equipment_name)}</td>
                <td>${esc(a.notify_date || '尚未通知')}</td>
                <td>${esc(a.audit_date || '待抽查')}</td>
                <td>${statusPill(a.audit_status)}</td>
                <td>${a.audit_result ? statusPill(a.audit_result) : '—'}</td>
              </tr>
            `).join('')}
          </tbody>
        </table>
      </div>
    </div>

    <div class="table-panel glass-panel">
      <div class="panel-head"><h3>本人設備缺失項目 (${defects.length})</h3></div>
      <div class="table-wrap">
        <table>
          <thead><tr><th>財產編號</th><th>設備名稱</th><th>缺失類別</th><th>缺失說明</th><th>改善期限</th><th>狀態</th><th>複查意見</th><th>操作</th></tr></thead>
          <tbody>
            ${defects.length === 0 ? '<tr><td colspan="8" class="empty-state">目前沒有需要改善的缺失項目</td></tr>' : defects.map(d => `
              <tr>
                <td><code>${esc(d.property_id)}</code></td>
                <td>${esc(d.equipment_name)}</td>
                <td>${esc(d.defect_type)}</td>
                <td>${esc(d.defect_description)}</td>
                <td>${esc(d.improvement_deadline)} ${d.overdue_days > 0 ? `<span class="pill pill-red">逾期 ${d.overdue_days} 天</span>` : ''}</td>
                <td>${statusPill(d.improvement_status)}</td>
                <td>${esc(d.recheck_comment || '—')}</td>
                <td>
                  ${['待改善', '退回重改'].includes(d.improvement_status)
                    ? `<button class="btn btn-sm btn-primary" data-rep="${d.audit_id}:${d.defect_seq}">填報改善</button>`
                    : '—'}
                </td>
              </tr>
            `).join('')}
          </tbody>
        </table>
      </div>
    </div>
  `;

  container.querySelectorAll('[data-rep]').forEach(btn => {
    btn.onclick = () => {
      const [aid, seq] = btn.dataset.rep.split(':');
      openModal('填報缺失改善情形', `
        <form id="rep-form" class="form-stack">
          <label class="field"><span>改善說明 *</span><textarea class="textarea" name="description" required></textarea></label>
          <div class="modal-foot"><button type="submit" class="btn btn-primary">送出回報</button></div>
        </form>
      `, (el, close) => {
        el.querySelector('#rep-form').onsubmit = async (e) => {
          e.preventDefault();
          try {
            await api(`/api/inspection/defects/${aid}/${seq}/report`, {
              method: 'POST',
              body: { description: new FormData(e.target).get('description') },
            });
            toast('已送出改善回報');
            close();
            await renderCustodianDefects(container);
          } catch (err) { toast(err.message, 'err'); }
        };
      });
    };
  });
}

async function renderManagerInspection(container) {
  let selectedTaskId = null;

  async function load() {
    const [tasks, results] = await Promise.all([
      api('/api/inspection/tasks'),
      api('/api/inspection/results'),
    ]);
    if (!selectedTaskId && tasks.length > 0) selectedTaskId = tasks[0].task_id;
    const audits = selectedTaskId ? await api(`/api/inspection/tasks/${selectedTaskId}/audits`) : [];
    const defects = (results.defects || []).filter(d => !selectedTaskId || d.task_id === selectedTaskId);

    container.innerHTML = `
      <div class="page-header">
        <div>
          <h2>抽查作業管理</h2>
          <p>建立年度抽查作業、挑選設備、寄送通知、登錄抽查結果、複查與結案</p>
        </div>
        <button class="btn btn-primary" id="btn-new-task">+ 建立抽查作業</button>
      </div>

      <div class="table-panel glass-panel" style="margin-bottom:18px;">
        <div class="panel-head"><h3>抽查作業清單</h3></div>
        <div class="table-wrap">
          <table>
            <thead><tr><th>編號</th><th>學年度</th><th>起迄日</th><th>進度</th><th>操作</th></tr></thead>
            <tbody>
              ${tasks.length === 0 ? '<tr><td colspan="5" class="empty-state">尚未建立任何抽查作業</td></tr>' : tasks.map(t => {
                const pct = t.total_count > 0 ? Math.round((t.closed_count / t.total_count) * 100) : 0;
                return `
                  <tr style="${t.task_id === selectedTaskId ? 'background:rgba(192,132,252,0.08);' : ''}">
                    <td>#${t.task_id}</td>
                    <td><strong>${esc(t.academic_year)}</strong></td>
                    <td>${esc(t.start_date)} ~ ${esc(t.end_date)}</td>
                    <td>
                      <div style="display:flex;align-items:center;gap:8px;">
                        <div class="progress-track"><div class="progress-fill" style="width:${pct}%"></div></div>
                        <span style="font-size:12px;color:var(--text-muted);">${t.closed_count}/${t.total_count} 結案</span>
                      </div>
                    </td>
                    <td>
                      <div class="btn-group">
                        <button class="btn btn-sm" data-sel-t="${t.task_id}">檢視明細</button>
                        <button class="btn btn-sm" data-add-tgt="${t.task_id}">挑選設備</button>
                        <button class="btn btn-sm btn-primary" data-notify-t="${t.task_id}">寄出通知</button>
                      </div>
                    </td>
                  </tr>
                `;
              }).join('')}
            </tbody>
          </table>
        </div>
      </div>

      ${selectedTaskId ? `
        <div class="table-panel glass-panel" style="margin-bottom:18px;">
          <div class="panel-head"><h3>作業 #${selectedTaskId} 查核紀錄 (${audits.length})</h3></div>
          <div class="table-wrap">
            <table>
              <thead><tr><th>查核#</th><th>財產編號</th><th>設備 / 保管人</th><th>通知日</th><th>抽查日</th><th>狀態</th><th>結果</th><th>操作</th></tr></thead>
              <tbody>
                ${audits.length === 0 ? '<tr><td colspan="8" class="empty-state">尚未挑選受抽查設備</td></tr>' : audits.map(a => `
                  <tr>
                    <td>#${a.audit_id}</td>
                    <td><code>${esc(a.property_id)}</code></td>
                    <td>${esc(a.equipment_name)}<div style="font-size:12px;color:var(--text-muted);">${esc(a.custodian_name)}</div></td>
                    <td>${esc(a.notify_date || '未通知')}</td>
                    <td>${esc(a.audit_date || '—')}</td>
                    <td>${statusPill(a.audit_status)}</td>
                    <td>${a.audit_result ? statusPill(a.audit_result) : '—'}</td>
                    <td>
                      <div class="btn-group">
                        ${a.audit_status === '已通知' && a.notify_date ? `<button class="btn btn-sm btn-primary" data-rec-a="${a.audit_id}">登錄結果</button>` : ''}
                        ${['已抽查', '缺失改善中'].includes(a.audit_status) ? `<button class="btn btn-sm" data-add-def="${a.audit_id}">+補缺失</button>` : ''}
                        ${['已抽查', '缺失改善中'].includes(a.audit_status) && a.unfinished_defect_count === 0 ? `<button class="btn btn-sm btn-primary" data-close-a="${a.audit_id}">結案</button>` : ''}
                      </div>
                    </td>
                  </tr>
                `).join('')}
              </tbody>
            </table>
          </div>
        </div>

        <div class="table-panel glass-panel">
          <div class="panel-head"><h3>缺失追蹤與複查 (${defects.length})</h3></div>
          <div class="table-wrap">
            <table>
              <thead><tr><th>查核#</th><th>設備</th><th>類別 / 說明</th><th>改善回報</th><th>狀態</th><th>操作</th></tr></thead>
              <tbody>
                ${defects.length === 0 ? '<tr><td colspan="6" class="empty-state">此作業目前沒有缺失項目</td></tr>' : defects.map(d => `
                  <tr>
                    <td>#${d.audit_id}-${d.defect_seq}</td>
                    <td>${esc(d.equipment_name)}</td>
                    <td><strong>${esc(d.defect_type)}</strong>：${esc(d.defect_description)}</td>
                    <td>${esc(d.improvement_description || '尚未回報')}</td>
                    <td>${statusPill(d.improvement_status)}</td>
                    <td>
                      ${d.improvement_status === '已回報待複查'
                        ? `<button class="btn btn-sm btn-primary" data-recheck="${d.audit_id}:${d.defect_seq}">複查</button>`
                        : '—'}
                    </td>
                  </tr>
                `).join('')}
              </tbody>
            </table>
          </div>
        </div>
      ` : ''}
    `;

    document.getElementById('btn-new-task').onclick = () => {
      const today = new Date().toISOString().slice(0, 10);
      openModal('建立抽查作業', `
        <form id="task-form" class="form-stack">
          <div class="form-grid">
            <label class="field"><span>學年度 *</span><input class="input" name="academic_year" value="115-1" required /></label>
            <label class="field"><span>說明</span><input class="input" name="description" value="年度定期抽查" /></label>
            <label class="field"><span>開始日期 *</span><input class="input" type="date" name="start_date" value="${today}" required /></label>
            <label class="field"><span>結束日期 *</span><input class="input" type="date" name="end_date" value="${today}" required /></label>
          </div>
          <div class="modal-foot"><button type="submit" class="btn btn-primary">建立作業</button></div>
        </form>
      `, (el, close) => {
        el.querySelector('#task-form').onsubmit = async (e) => {
          e.preventDefault();
          const fd = new FormData(e.target);
          try {
            const r = await api('/api/inspection/tasks', {
              method: 'POST',
              body: {
                academic_year: fd.get('academic_year'),
                description: fd.get('description') || null,
                start_date: fd.get('start_date'),
                end_date: fd.get('end_date'),
              },
            });
            selectedTaskId = r.task_id;
            toast(`已建立抽查作業 #${r.task_id}`);
            close();
            await load();
          } catch (err) { toast(err.message, 'err'); }
        };
      });
    };

    container.querySelectorAll('[data-sel-t]').forEach(b => {
      b.onclick = () => { selectedTaskId = Number(b.dataset.selT); load(); };
    });

    container.querySelectorAll('[data-add-tgt]').forEach(b => {
      b.onclick = async () => {
        const tid = Number(b.dataset.addTgt);
        const allEq = await api('/api/inspection/equipment');
        openModal(`挑選受抽查設備（作業 #${tid}）`, `
          <form id="tgt-form" class="form-stack">
            <div style="max-height:300px;overflow-y:auto;display:flex;flex-direction:column;gap:6px;">
              ${allEq.map(eq => `
                <label class="check-row">
                  <input type="checkbox" name="pids" value="${esc(eq.property_id)}" />
                  <code>${esc(eq.property_id)}</code>
                  <span>${esc(eq.equipment_name)}（${esc(eq.custodian_name)}）</span>
                </label>
              `).join('')}
            </div>
            <div class="modal-foot"><button type="submit" class="btn btn-primary">加入抽查清單</button></div>
          </form>
        `, (el, close) => {
          el.querySelector('#tgt-form').onsubmit = async (e) => {
            e.preventDefault();
            const pids = Array.from(el.querySelectorAll('input[name="pids"]:checked')).map(x => x.value);
            if (!pids.length) return toast('請至少勾選一件設備', 'err');
            try {
              await api(`/api/inspection/tasks/${tid}/targets`, { method: 'POST', body: { property_ids: pids } });
              toast(`已加入 ${pids.length} 件設備`);
              selectedTaskId = tid;
              close();
              await load();
            } catch (err) { toast(err.message, 'err'); }
          };
        });
      };
    });

    container.querySelectorAll('[data-notify-t]').forEach(b => {
      b.onclick = async () => {
        const tid = Number(b.dataset.notifyT);
        try {
          const list = await api(`/api/inspection/tasks/${tid}/notify`, { method: 'POST' });
          showRecipientsModal(`抽查通知收件人清單（作業 #${tid}）`, list);
          await load();
        } catch (err) { toast(err.message, 'err'); }
      };
    });

    container.querySelectorAll('[data-rec-a]').forEach(b => {
      b.onclick = () => {
        const aid = Number(b.dataset.recA);
        const today = new Date().toISOString().slice(0, 10);
        openModal(`登錄抽查結果（查核 #${aid}）`, `
          <form id="rec-form" class="form-stack">
            <label class="field"><span>抽查日期 *</span><input class="input" type="date" name="audit_date" value="${today}" required /></label>
            <label class="field"><span>備註</span><input class="input" name="remarks" placeholder="例如：帳物相符" /></label>
            <label class="check-row"><input type="checkbox" id="has-def" /><span>有缺失項目（勾選後填寫下列缺失，未勾選則直接無缺失結案）</span></label>
            <div id="def-fields" class="form-stack hidden">
              <label class="field"><span>缺失類別</span>
                <select class="select" name="dtype">
                  ${['標籤缺漏', '位置不符', '保管人不符', '設備毀損', '其他'].map(t => `<option value="${t}">${t}</option>`).join('')}
                </select>
              </label>
              <label class="field"><span>缺失說明</span><textarea class="textarea" name="ddesc"></textarea></label>
              <label class="field"><span>改善期限</span><input class="input" type="date" name="deadline" value="${today}" /></label>
            </div>
            <div class="modal-foot"><button type="submit" class="btn btn-primary">送出結果</button></div>
          </form>
        `, (el, close) => {
          const chk = el.querySelector('#has-def');
          const box = el.querySelector('#def-fields');
          chk.onchange = () => box.classList.toggle('hidden', !chk.checked);
          el.querySelector('#rec-form').onsubmit = async (e) => {
            e.preventDefault();
            const fd = new FormData(e.target);
            const defects = chk.checked
              ? [{ type: fd.get('dtype'), description: fd.get('ddesc'), deadline: fd.get('deadline') }]
              : null;
            try {
              await api(`/api/inspection/audits/${aid}/result`, {
                method: 'POST',
                body: { audit_date: fd.get('audit_date'), defects, remarks: fd.get('remarks') || null },
              });
              toast('已登錄抽查結果');
              close();
              await load();
            } catch (err) { toast(err.message, 'err'); }
          };
        });
      };
    });

    container.querySelectorAll('[data-add-def]').forEach(b => {
      b.onclick = () => {
        const aid = Number(b.dataset.addDef);
        const today = new Date().toISOString().slice(0, 10);
        openModal(`補登缺失（查核 #${aid}）`, `
          <form id="ad-form" class="form-stack">
            <label class="field"><span>缺失類別</span>
              <select class="select" name="type">
                ${['標籤缺漏', '位置不符', '保管人不符', '設備毀損', '其他'].map(t => `<option value="${t}">${t}</option>`).join('')}
              </select>
            </label>
            <label class="field"><span>缺失說明 *</span><textarea class="textarea" name="description" required></textarea></label>
            <label class="field"><span>改善期限 *</span><input class="input" type="date" name="deadline" value="${today}" required /></label>
            <div class="modal-foot"><button type="submit" class="btn btn-primary">新增缺失</button></div>
          </form>
        `, (el, close) => {
          el.querySelector('#ad-form').onsubmit = async (e) => {
            e.preventDefault();
            const fd = new FormData(e.target);
            try {
              await api(`/api/inspection/audits/${aid}/defects`, {
                method: 'POST',
                body: { type: fd.get('type'), description: fd.get('description'), deadline: fd.get('deadline') },
              });
              toast('已補登缺失');
              close();
              await load();
            } catch (err) { toast(err.message, 'err'); }
          };
        });
      };
    });

    container.querySelectorAll('[data-recheck]').forEach(b => {
      b.onclick = () => {
        const [aid, seq] = b.dataset.recheck.split(':');
        openModal(`複查缺失（#${aid}-${seq}）`, `
          <form id="rc-form" class="form-stack">
            <label class="field"><span>複查結果</span>
              <select class="select" name="passed">
                <option value="true">改善完成（通過）</option>
                <option value="false">退回重改（須填意見）</option>
              </select>
            </label>
            <label class="field"><span>複查意見</span><textarea class="textarea" name="comment"></textarea></label>
            <div class="modal-foot"><button type="submit" class="btn btn-primary">送出複查</button></div>
          </form>
        `, (el, close) => {
          el.querySelector('#rc-form').onsubmit = async (e) => {
            e.preventDefault();
            const fd = new FormData(e.target);
            try {
              await api(`/api/inspection/defects/${aid}/${seq}/recheck`, {
                method: 'POST',
                body: { passed: fd.get('passed') === 'true', comment: fd.get('comment') || null },
              });
              toast('已完成複查');
              close();
              await load();
            } catch (err) { toast(err.message, 'err'); }
          };
        });
      };
    });

    container.querySelectorAll('[data-close-a]').forEach(b => {
      b.onclick = async () => {
        try {
          await api(`/api/inspection/audits/${b.dataset.closeA}/close`, { method: 'POST' });
          toast('查核紀錄已結案');
          await load();
        } catch (err) { toast(err.message, 'err'); }
      };
    });
  }

  await load();
}
