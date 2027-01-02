# 高雄大學設備管理系統（MySQL 8.4 + PHP 8.3 PDO + 純原生前端）

本專案採用統一架構：**核心業務邏輯與資料完整性規則下沉至 MySQL 8.4 的 Stored Procedure、View 與 Trigger**；對外由 **薄型 PHP 8.3 PDO 單一入口（`public/index.php` + `.htaccess`）** 提供 RESTful JSON API 與深色玻璃風格前端介面（`public/index.html` + 原生 ES Modules，無需 Node/npm 建置）。

---

## 一、快速啟動（Docker）

### 1. 啟動 MySQL 與 PHP 容器
```powershell
docker compose up -d --build
```
- 前端介面與 API：`http://localhost:8000`
- MySQL 8.4：`127.0.0.1:3306`（`app_db` / `app_user` / `mysql`）

### 2. 依序匯入資料庫與各子系統 SQL
```powershell
docker cp init.sql mysql-dev:/tmp/init.sql
docker cp user_subsystem.sql mysql-dev:/tmp/user_subsystem.sql
docker cp equipment_subsystem.sql mysql-dev:/tmp/equipment_subsystem.sql
docker cp inspection_subsystem.sql mysql-dev:/tmp/inspection_subsystem.sql
docker cp scrap_subsystem.sql.sql mysql-dev:/tmp/scrap_subsystem.sql
docker cp announcement_subsystem.sql mysql-dev:/tmp/announcement_subsystem.sql
docker cp dashboard_subsystem.sql mysql-dev:/tmp/dashboard_subsystem.sql
docker cp seed_dev.sql mysql-dev:/tmp/seed_dev.sql

docker exec mysql-dev sh -c "mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/init.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/user_subsystem.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/equipment_subsystem.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/inspection_subsystem.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/scrap_subsystem.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/announcement_subsystem.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/dashboard_subsystem.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/seed_dev.sql"
```

### 3. 執行自動化測試（18 項全流程驗證）
```powershell
docker exec php-web php /var/www/html/tests/test_api.php
```

---

## 二、預設測試帳號（密碼皆為 `Passw0rd!`）

| 帳號 | 姓名 | 角色 | 可見主要頁面 |
| :--- | :--- | :--- | :--- |
| `manager_lin` | 林小美 | 設備管理人員（管理員）＋ 財產保管人 | 總覽、公告、我的設備、報廢申請、抽查缺失改善、**人員與單位管理**、**抽查作業管理**、個人資料 |
| `custodian_wang` | 王大明 | 財產保管人（教師） | 總覽、公告、我的設備、報廢申請、抽查缺失改善、個人資料 |
| `handler_chen` | 陳管理 | 報廢處理人員 | 總覽、公告（可發布/管理）、**報廢審核**、個人資料 |

---

## 三、身分驗證機制（Bearer Token，不使用 Session Cookie）

- 登入端點 `POST /api/auth/login` 使用 PHP `password_verify()` 驗證 bcrypt 雜湊，成功後產生隨機 Token，資料庫 `AUTH_TOKEN` 僅存 **SHA-256 雜湊值**（效期 8 小時）。
- 前端將 Token 存於 `sessionStorage`，每次請求帶入 `Authorization: Bearer <token>`；登出或帳號停用即立即撤銷 Token。
- `ALLOW_X_USER_ID=1`（於 `docker-compose.yml` 設定）**僅供自動化測試腳本使用**；正式部署時請移除或設為 `0`。

---

## 四、API 端點總覽

| 分類 | 端點 |
| :--- | :--- |
| 系統與登入 | `GET /api/health`、`POST /api/auth/login`、`POST /api/auth/logout`、`GET /api/auth/me` |
| 個人資料 | `PATCH /api/me`、`POST /api/me/password` |
| 管理員（設備管理人員） | `GET/POST /api/admin/users`、`PATCH /api/admin/users/{id}`、`POST /api/admin/users/{id}/reset-password`、`POST /api/admin/units`、`PATCH /api/admin/units/{id}` |
| Dashboard | `GET /api/dashboard` |
| 參考與設備維修 | `GET /api/units`、`GET /api/custodians`、`GET/POST /api/equipment`、`GET/PATCH /api/equipment/{id}`、`GET /api/equipment/{id}/change-logs`、`GET/POST /api/equipment/{id}/maintenance`、`PATCH /api/equipment/{id}/maintenance/{rid}` |
| 設備抽查 | `GET/POST /api/inspection/tasks`、`GET /api/inspection/equipment`、`POST /api/inspection/tasks/{id}/targets`、`POST /api/inspection/tasks/{id}/notify`、`GET /api/inspection/tasks/{id}/audits`、`POST /api/inspection/audits/{id}/result`、`POST /api/inspection/audits/{id}/defects`、`POST /api/inspection/audits/{id}/close`、`POST /api/inspection/defects/{aid}/{seq}/report`、`POST /api/inspection/defects/{aid}/{seq}/recheck`、`GET /api/inspection/results` |
| 設備報廢 | `GET/POST /api/scrap`、`POST /api/scrap/{id}/review`、`POST /api/scrap/{id}/notify`、`POST /api/scrap/{id}/complete` |
| 公告 | `GET/POST /api/announcements`、`PATCH/DELETE /api/announcements/{id}` |
