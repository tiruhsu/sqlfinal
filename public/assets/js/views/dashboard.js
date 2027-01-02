import { api } from '../api.js';
import { esc, statusPill } from '../ui.js';
import { renderBarChart, renderDonutChart } from '../charts.js';

export async function renderDashboard(container, user) {
  const data = await api('/api/dashboard');
  const s = data.stats || {};

  const kpis = [];
  if (user.is_custodian) {
    kpis.push(
      { label: '我的保管設備', value: s.my_equipment_count ?? 0, badge: '使用中', cls: 'delta-green' },
      { label: '已屆齡設備', value: s.my_expired_count ?? 0, badge: '可申請報廢', cls: (s.my_expired_count > 0 ? 'delta-amber' : 'delta-green') },
      { label: '待改善缺失', value: s.my_pending_defects ?? 0, badge: '抽查追蹤', cls: (s.my_pending_defects > 0 ? 'delta-red' : 'delta-green') },
      { label: '報廢申請中', value: s.my_scrapping_count ?? 0, badge: '流程鎖定', cls: (s.my_scrapping_count > 0 ? 'delta-amber' : 'delta-green') },
    );
  }
  if (user.is_manager) {
    kpis.push(
      { label: '系統啟用人員', value: `${s.active_users ?? 0}/${s.total_users ?? 0}`, badge: '帳號管理', cls: 'delta-green' },
      { label: '未結案查核', value: s.open_audits ?? 0, badge: '抽查進度', cls: (s.open_audits > 0 ? 'delta-amber' : 'delta-green') },
      { label: '逾期未改善缺失', value: s.overdue_defects ?? 0, badge: '需追蹤', cls: (s.overdue_defects > 0 ? 'delta-red' : 'delta-green') },
    );
  }
  if (user.is_handler) {
    kpis.push(
      { label: '待審核報廢', value: s.scrap_pending_review ?? 0, badge: '待審核', cls: (s.scrap_pending_review > 0 ? 'delta-red' : 'delta-green') },
      { label: '待寄核准通知', value: s.scrap_pending_notice ?? 0, badge: '待通知', cls: 'delta-amber' },
      { label: '待完成報廢', value: s.scrap_pending_complete ?? 0, badge: '待入庫', cls: 'delta-amber' },
    );
  }

  const topKpis = kpis.slice(0, 4);
  const recent = data.recent || [];

  container.innerHTML = `
    <div class="page-header">
      <div>
        <h2>總覽 Dashboard</h2>
        <p>歡迎回來，${esc(user.name)} — 系統依您的角色自動彙整統計與近期動態</p>
      </div>
    </div>

    <div class="kpi-grid">
      ${topKpis.map(k => `
        <div class="kpi-card glass-panel">
          <div class="kpi-label">${esc(k.label)}</div>
          <div class="kpi-row">
            <span class="kpi-value">${esc(k.value)}</span>
            <span class="delta-pill ${k.cls}">${esc(k.badge)}</span>
          </div>
        </div>
      `).join('')}
    </div>

    <div class="charts-grid">
      <div class="chart-panel glass-panel">
        <div class="panel-head">
          <h3>近 7 年設備購入趨勢</h3>
          <span class="delta-pill delta-green">${user.is_manager ? '全校統計' : '本人保管'}</span>
        </div>
        ${renderBarChart(data.charts?.bar || [])}
      </div>
      <div class="chart-panel glass-panel">
        <div class="panel-head">
          <h3>各單位設備分布</h3>
        </div>
        ${renderDonutChart(data.charts?.donut || [])}
      </div>
    </div>

    <div class="table-panel glass-panel">
      <div class="panel-head">
        <h3>最近異動與申請動態</h3>
        <div class="toolbar-controls">
          <input type="text" id="dash-search" class="input" placeholder="搜尋財產編號或說明..." />
          <select id="dash-cat" class="select">
            <option value="">全部類別</option>
            <option value="異動">異動</option>
            <option value="維修">維修</option>
            <option value="報廢">報廢</option>
          </select>
          <select id="dash-sort" class="select">
            <option value="desc">日期：新到舊</option>
            <option value="asc">日期：舊到新</option>
          </select>
        </div>
      </div>
      <div class="table-wrap">
        <table>
          <thead><tr><th>日期</th><th>類別</th><th>財產編號</th><th>說明</th><th>狀態</th></tr></thead>
          <tbody id="dash-recent-body"></tbody>
        </table>
      </div>
    </div>
  `;

  function drawTable() {
    const q = document.getElementById('dash-search').value.trim().toLowerCase();
    const cat = document.getElementById('dash-cat').value;
    const sort = document.getElementById('dash-sort').value;

    let rows = recent.filter(r => {
      if (cat && r.category !== cat) return false;
      if (q && !`${r.property_id} ${r.description} ${r.status}`.toLowerCase().includes(q)) return false;
      return true;
    });
    rows = [...rows].sort((a, b) => sort === 'asc'
      ? String(a.activity_date).localeCompare(String(b.activity_date))
      : String(b.activity_date).localeCompare(String(a.activity_date)));

    const tbody = document.getElementById('dash-recent-body');
    tbody.innerHTML = rows.length === 0
      ? '<tr><td colspan="5" class="empty-state">目前沒有符合條件的紀錄</td></tr>'
      : rows.map(r => `
        <tr>
          <td>${esc(r.activity_date)}</td>
          <td><span class="pill pill-purple">${esc(r.category)}</span></td>
          <td><code>${esc(r.property_id)}</code></td>
          <td>${esc(r.description)}</td>
          <td>${statusPill(r.status)}</td>
        </tr>
      `).join('');
  }

  document.getElementById('dash-search').addEventListener('input', drawTable);
  document.getElementById('dash-cat').addEventListener('change', drawTable);
  document.getElementById('dash-sort').addEventListener('change', drawTable);
  drawTable();
}
