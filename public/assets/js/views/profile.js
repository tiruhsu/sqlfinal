import { api } from '../api.js';
import { esc, toast } from '../ui.js';

export async function renderProfile(container, user, onUpdated, onPasswordChanged) {
  container.innerHTML = `
    <div class="page-header">
      <div>
        <h2>設定 / 個人資料</h2>
        <p>修改個人連絡電話、Email 或變更登入密碼</p>
      </div>
    </div>

    <div class="charts-grid">
      <div class="chart-panel glass-panel">
        <div class="panel-head"><h3>基本資料</h3></div>
        <form id="me-form" class="form-stack">
          <label class="field"><span>姓名 / 帳號</span><input class="input" value="${esc(user.name)} (${esc(user.account)})" disabled /></label>
          <label class="field"><span>所屬單位</span><input class="input" value="${esc(user.unit_name)}" disabled /></label>
          <label class="field"><span>連絡電話</span><input class="input" name="phone" value="${esc(user.phone || '')}" /></label>
          <label class="field"><span>Email</span><input class="input" type="email" name="email" value="${esc(user.email || '')}" /></label>
          <button type="submit" class="btn btn-primary">儲存個人資料</button>
        </form>
      </div>

      <div class="chart-panel glass-panel">
        <div class="panel-head"><h3>變更密碼</h3></div>
        <form id="pwd-form" class="form-stack">
          <label class="field"><span>原密碼 *</span><input class="input" type="password" name="old_password" required /></label>
          <label class="field"><span>新密碼（至少 8 個字元）*</span><input class="input" type="password" name="new_password" minlength="8" required /></label>
          <button type="submit" class="btn btn-primary">更新密碼（將重新登入）</button>
        </form>
      </div>
    </div>
  `;

  document.getElementById('me-form').onsubmit = async (e) => {
    e.preventDefault();
    const fd = new FormData(e.target);
    try {
      await api('/api/me', { method: 'PATCH', body: { phone: fd.get('phone') || null, email: fd.get('email') || null } });
      toast('個人資料已更新');
      await onUpdated();
    } catch (err) { toast(err.message, 'err'); }
  };

  document.getElementById('pwd-form').onsubmit = async (e) => {
    e.preventDefault();
    const fd = new FormData(e.target);
    try {
      await api('/api/me/password', {
        method: 'POST',
        body: { old_password: fd.get('old_password'), new_password: fd.get('new_password') },
      });
      toast('密碼已更新，請使用新密碼重新登入');
      onPasswordChanged();
    } catch (err) { toast(err.message, 'err'); }
  };
}
