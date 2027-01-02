# 高雄大學設備管理系統（MySQL 8.4 + PHP 8.3 PDO）

本專案採用統一架構：**核心資料邏輯與完整性規則放在 MySQL 8.4 的 Stored Procedure、View 與 Trigger**，對外由 **薄型 PHP 8.3 PDO API（單一入口 `public/index.php` + `.htaccess`）** 提供安全存取。

---

## 一、專案結構

```text
sqlfinal/
├── Dockerfile                  # php:8.3-apache + pdo_mysql + mod_rewrite（DocumentRoot -> public/）
├── docker-compose.yml          # mysql-dev (3306) + php-web (8000)
├── init.sql                    # 13 張資料表與基礎 Trigger
├── equipment_subsystem.sql     # 設備管理與維修子系統（2 Views, 3 Triggers, 11 Procedures）
├── inspection_subsystem.sql    # 設備抽查子系統（3 Views, 6 Triggers, 9 Procedures）
├── scrap_subsystem.sql.sql     # 設備報廢子系統（1 View, 3 Triggers, 5 Procedures）
├── seed_dev.sql                # 開發與測試基準資料（冪等可重複執行）
├── public/
│   ├── .htaccess               # Apache 網址重寫至 index.php
│   └── index.php               # RESTful 單一入口（薄型 PDO CALL 分發）
├── src/
│   ├── db.php                  # PDO 連線與 call_sp() 輔助函式
│   ├── auth.php                # 身分驗證（優先 $_SESSION['user_id']，開發期 fallback X-User-Id）
│   └── response.php            # JSON 回應與 SQLSTATE 45000 錯誤碼對應
├── tests/
│   └── test_api.php            # 自動化 API 與 Procedure 驗證腳本
└── system_functions_report.html# 各子系統函數與實測結果互動式網頁報告
```

---

## 二、快速啟動（Docker）

### 1. 啟動 MySQL 與 PHP 容器
```powershell
docker compose up -d --build
```
- PHP API 服務：`http://127.0.0.1:8000`
- MySQL 8.4：`127.0.0.1:3306`（`app_db` / `app_user` / `mysql`）

### 2. 匯入資料庫結構、各子系統 SQL 與測試資料
```powershell
docker cp init.sql mysql-dev:/tmp/init.sql
docker cp equipment_subsystem.sql mysql-dev:/tmp/equipment_subsystem.sql
docker cp inspection_subsystem.sql mysql-dev:/tmp/inspection_subsystem.sql
docker cp scrap_subsystem.sql.sql mysql-dev:/tmp/scrap_subsystem.sql
docker cp seed_dev.sql mysql-dev:/tmp/seed_dev.sql

docker exec mysql-dev sh -c "mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/init.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/equipment_subsystem.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/inspection_subsystem.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/scrap_subsystem.sql && mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/seed_dev.sql"
```

### 3. 執行自動化測試
```powershell
docker exec php-web php /var/www/html/tests/test_api.php
```

---

## 三、身分驗證與組員整合說明

- **開發期**：受保護端點須帶入 Header `X-User-Id`（`1` 王大明、`2` 林小美、`3` 陳管理非保管人）。
- **正式登入整合**：`src/auth.php` 的 `require_authenticated_custodian()` 已預留 `$_SESSION['user_id']` 切換點；登入子系統完成後，只要於登入成功時寫入 `$_SESSION['user_id']` 並移除 `X-User-Id` fallback 即可全站切換。
- **掛載其他子系統**：在 `public/index.php` 預留區新增路由，透過 `call_sp($pdo, 'CALL sp_...', [...])` 直接呼叫 `inspection_subsystem.sql` 與 `scrap_subsystem.sql.sql` 的預存程序。
