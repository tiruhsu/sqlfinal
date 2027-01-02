import { api, getToken, setToken, setUnauthorizedHandler } from './api.js';
import { esc, toast } from './ui.js';
import { renderDashboard } from './views/dashboard.js';
import { renderAdminUsers } from './views/admin_users.js';
import { renderEquipment } from './views/equipment.js';
import { renderInspection } from './views/inspection.js';
import { renderScrap } from './views/scrap.js';
import { renderAnnouncements } from './views/announcements.js';
import { renderProfile } from './views/profile.js';

let currentUser = null;

const ICONS = {
  dashboard: '<svg class="nav-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="3" y="3" width="7" height="7" rx="1.5"/><rect x="14" y="3" width="7" height="7" rx="1.5"/><rect x="3" y="14" width="7" height="7" rx="1.5"/><rect x="14" y="14" width="7" height="7" rx="1.5"/></svg>',
  users: '<svg class="nav-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M23 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/></svg>',
  equipment: '<svg class="nav-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="2" y="3" width="20" height="14" rx="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/></svg>',
  inspection: '<svg class="nav-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M9 11l3 3L22 4"/><path d="M21 12v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11"/></svg>',
  scrap: '<svg class="nav-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/><path d="M10 11v6"/><path d="M14 11v6"/></svg>',
  ann: '<svg class="nav-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M18 8A6 6 0 0 0 6 8c0 7-3 9-3 9h18s-3-2-3-9"/><path d="M13.73 21a2 2 0 0 1-3.46 0"/></svg>',
};

function showLogin() {
  currentUser = null;
  document.getElementById('app-shell').classList.add('hidden');
  document.getElementById('login-screen').classList.remove('hidden');
}

function buildSidebar(user) {
  document.getElementById('sidebar-user-name').textContent = `${user.name}（${user.unit_name}）`;
  const badges = [];
  if (user.is_manager) badges.push('設備管理人員');
  if (user.is_custodian) badges.push(`財產保管人(${user.person_type || ''})`);
  if (user.is_handler) badges.push('報廢處理人員');
  document.getElementById('sidebar-role-badges').innerHTML = badges
    .map(b => `<span class="role-tag">${esc(b)}</span>`).join('');

  const nav = document.getElementById('sidebar-nav');
  let html = `
    <a href="#dashboard" class="nav-item" data-route="dashboard">${ICONS.dashboard}<span>總覽 Dashboard</span></a>
    <a href="#announcements" class="nav-item" data-route="announcements">${ICONS.ann}<span>公告</span></a>
  `;

  if (user.is_custodian) {
    html += `
      <div class="nav-group-label">保管人功能</div>
      <div class="nav-tree">
        <a href="#equipment" class="nav-item" data-route="equipment">${ICONS.equipment}<span>我的設備</span></a>
        <a href="#scrap-my" class="nav-item" data-route="scrap-my">${ICONS.scrap}<span>報廢申請</span></a>
        <a href="#inspection-defects" class="nav-item" data-route="inspection-defects">${ICONS.inspection}<span>抽查缺失改善</span></a>
      </div>
    `;
  }

  if (user.is_manager) {
    html += `
      <div class="nav-group-label">管理員功能</div>
      <div class="nav-tree">
        <a href="#admin-users" class="nav-item" data-route="admin-users">${ICONS.users}<span>人員與單位管理</span></a>
        <a href="#inspection-manage" class="nav-item" data-route="inspection-manage">${ICONS.inspection}<span>抽查作業管理</span></a>
      </div>
    `;
  }

  if (user.is_handler) {
    html += `
      <div class="nav-group-label">報廢處理功能</div>
      <div class="nav-tree">
        <a href="#scrap-review" class="nav-item" data-route="scrap-review">${ICONS.scrap}<span>報廢審核</span></a>
      </div>
    `;
  }

  nav.innerHTML = html;
}

async function route() {
  if (!currentUser) return;
  const hash = (location.hash || '#dashboard').replace(/^#/, '');
  const content = document.getElementById('page-content');

  document.querySelectorAll('.nav-item[data-route]').forEach(el => {
    el.classList.toggle('active', el.dataset.route === hash);
  });

  content.innerHTML = '<div class="empty-state">載入中...</div>';
  try {
    switch (hash) {
      case 'dashboard':
        await renderDashboard(content, currentUser);
        break;
      case 'equipment':
        if (!currentUser.is_custodian) return (location.hash = '#dashboard');
        await renderEquipment(content, currentUser);
        break;
      case 'scrap-my':
        if (!currentUser.is_custodian) return (location.hash = '#dashboard');
        await renderScrap(content, currentUser, 'custodian');
        break;
      case 'scrap-review':
        if (!currentUser.is_handler) return (location.hash = '#dashboard');
        await renderScrap(content, currentUser, 'handler');
        break;
      case 'inspection-defects':
        if (!currentUser.is_custodian) return (location.hash = '#dashboard');
        await renderInspection(content, currentUser, 'custodian');
        break;
      case 'inspection-manage':
        if (!currentUser.is_manager) return (location.hash = '#dashboard');
        await renderInspection(content, currentUser, 'manager');
        break;
      case 'admin-users':
        if (!currentUser.is_manager) return (location.hash = '#dashboard');
        await renderAdminUsers(content, currentUser);
        break;
      case 'announcements':
        await renderAnnouncements(content, currentUser);
        break;
      case 'profile':
        await renderProfile(content, currentUser, async () => {
          currentUser = await api('/api/auth/me');
          buildSidebar(currentUser);
        }, () => {
          setToken(null);
          showLogin();
        });
        break;
      default:
        location.hash = '#dashboard';
    }
  } catch (err) {
    content.innerHTML = `<div class="form-error">${esc(err.message)}</div>`;
  }
}

async function enterApp(user) {
  currentUser = user;
  document.getElementById('login-screen').classList.add('hidden');
  document.getElementById('app-shell').classList.remove('hidden');
  buildSidebar(user);
  if (!location.hash) location.hash = '#dashboard';
  await route();
}

// Login form
document.getElementById('login-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const errEl = document.getElementById('login-error');
  errEl.classList.add('hidden');
  const account = document.getElementById('login-account').value.trim();
  const password = document.getElementById('login-password').value;

  try {
    const res = await api('/api/auth/login', {
      method: 'POST',
      body: { account, password },
      skipAuthRedirect: true,
    });
    setToken(res.token);
    toast(`歡迎回來，${res.user.name}`);
    await enterApp(res.user);
  } catch (err) {
    errEl.textContent = err.message;
    errEl.classList.remove('hidden');
  }
});

document.querySelectorAll('.chip-btn[data-fill]').forEach(btn => {
  btn.addEventListener('click', () => {
    document.getElementById('login-account').value = btn.dataset.fill;
    document.getElementById('login-password').value = 'Passw0rd!';
  });
});

document.querySelector('.nav-item[data-route="profile"]').addEventListener('click', () => {
  location.hash = '#profile';
});

document.getElementById('btn-logout').addEventListener('click', async () => {
  try { await api('/api/auth/logout', { method: 'POST', skipAuthRedirect: true }); } catch {}
  setToken(null);
  toast('已登出');
  showLogin();
});

window.addEventListener('hashchange', route);
setUnauthorizedHandler(() => {
  toast('登入已逾時，請重新登入', 'err');
  showLogin();
});

// Boot
(async function boot() {
  if (!getToken()) {
    showLogin();
    return;
  }
  try {
    const user = await api('/api/auth/me', { skipAuthRedirect: true });
    await enterApp(user);
  } catch {
    setToken(null);
    showLogin();
  }
})();
