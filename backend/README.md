# 高雄大學設備管理系統 — 後端 API 開發與串接說明

本目錄為「高雄大學設備管理系統」之 FastAPI 後端服務，目前已實作**設備管理、設備異動紀錄、設備維修紀錄與前端下拉選單輔助 API**，並預留其他子系統（使用者管理、抽查、報廢、公告）的模組化掛載入口。

---

## 一、快速啟動步驟（MySQL + FastAPI）

請先切換至專案根目錄（`sqlfinal/`）執行以下指令。

### 1. 啟動 MySQL 容器並匯入 Schema 與開發測試資料

```powershell
# 啟動本地 Docker MySQL 8.4（容器名稱：mysql-dev，埠號：3306）
docker compose up -d
```

為避免 Windows 終端機管線編碼造成中文 `ENUM` 亂碼，請先用 `docker cp` 複製進容器再於容器內以 `utf8mb4` 匯入：

```powershell
# 匯入資料表結構與 Trigger（只需在初始化時執行一次）
docker cp init.sql mysql-dev:/tmp/init.sql
docker exec mysql-dev sh -c "mysql -u root -proot --default-character-set=utf8mb4 app_db < /tmp/init.sql"

# 匯入本地開發測試資料（具冪等性，可隨時重複安全執行重置假資料）
docker cp backend/seed_dev.sql mysql-dev:/tmp/seed_dev.sql
docker exec mysql-dev sh -c "mysql -u app_user -pmysql --default-character-set=utf8mb4 app_db < /tmp/seed_dev.sql"
```

### 2. 建立虛擬環境並安裝 Python 套件

**Windows（PowerShell）：**
```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r backend\requirements.txt
```

**macOS / Linux：**
```bash
python3 -m venv .venv
./.venv/bin/python -m pip install -r backend/requirements.txt
```

### 3. 啟動 FastAPI 開發伺服器

**Windows（PowerShell）：**
```powershell
.\.venv\Scripts\python.exe -m uvicorn backend.main:app --reload --host 127.0.0.1 --port 8000
```

**macOS / Linux：**
```bash
./.venv/bin/python -m uvicorn backend.main:app --reload --host 127.0.0.1 --port 8000
```

啟動後可存取：
- 互動式 API 文件（Swagger UI）：`http://127.0.0.1:8000/docs`
- OpenAPI 規格檔：`http://127.0.0.1:8000/openapi.json`
- 健康檢查：`http://127.0.0.1:8000/api/health`

### 4. 環境變數覆寫（選用）

預設連線至本地 Docker MySQL（`127.0.0.1:3306` / `app_db` / `app_user` / `mysql`），可參考 `backend/.env.example` 以環境變數覆寫：

| 環境變數 | 預設值 | 說明 |
| :--- | :--- | :--- |
| `DB_HOST` | `127.0.0.1` | MySQL 主機位址 |
| `DB_PORT` | `3306` | MySQL 埠號 |
| `DB_NAME` | `app_db` | 資料庫名稱 |
| `DB_USER` | `app_user` | 資料庫帳號 |
| `DB_PASSWORD` | `mysql` | 資料庫密碼 |
| `CORS_ORIGINS` | `*` | 允許跨來源網域（多網域以逗號分隔，見下方 CORS 說明） |

### 5. 執行自動化測試

```powershell
.\.venv\Scripts\python.exe -m pytest backend\tests -v
```

> 測試會自動清除測試產生的 `TEST-%` 資料並還原 `backend/seed_dev.sql` 基準狀態。

---

## 二、前端串接指南

### 1. 開發階段身分驗證（`X-User-Id` Header）

正式登入子系統尚未整合前，除了 `GET /api/health` 外，**所有端點皆須於 HTTP Request Header 帶入 `X-User-Id`**（亦可在 `/docs` 右上角或各端點直接填入測試）：

```http
X-User-Id: 1
```

`backend/seed_dev.sql` 內建的測試帳號如下：

| `X-User-Id` | 姓名 | 帳號 | 角色 | 用途 |
| :---: | :--- | :--- | :--- | :--- |
| `1` | 王大明 | `custodian_wang` | `CUSTODIAN`（教師） | 保管 3 筆設備（一般使用中、已屆齡、報廢申請中） |
| `2` | 林小美 | `manager_lin` | `CUSTODIAN`（職員）＋ `EQUIPMENT_MANAGER` | 保管 2 筆設備（驗證跨保管人 403 與雙重身分） |
| `3` | 陳管理 | `handler_chen` | 僅 `SCRAP_HANDLER`（非保管人） | 呼叫保管人端點會回傳 `403 Forbidden` |

- 缺少或格式無效／不存在的 `X-User-Id` → 回傳 `401 Unauthorized`
- 存在帳號但不具備 `CUSTODIAN` 角色，或嘗試存取他人保管之設備 → 回傳 `403 Forbidden`
- 查無指定財產編號或維修編號 → 回傳 `404 Not Found`

### 2. 已實作 API 端點總覽

| Method & Path | 用途 |
| :--- | :--- |
| `GET /api/health` | 檢查後端與 MySQL 連線狀態（免驗證） |
| `GET /api/units` | 取得單位下拉選單清單 |
| `GET /api/custodians` | 取得可移轉保管人下拉選單清單 |
| `POST /api/equipment` | 新增設備（自動綁定登入保管人、`status` 固定為 `使用中`） |
| `GET /api/equipment` | 查詢／搜尋本人保管設備（支援 `property_id`、`equipment_name`、`unit_id`、`status`、`is_expired`） |
| `GET /api/equipment/{property_id}` | 查詢單一設備完整詳情（含單位名稱、保管人姓名與動態計算之 `expiry_date` / `is_expired`） |
| `PATCH /api/equipment/{property_id}` | 修改設備並於同 Transaction 自動寫入異動紀錄（禁傳 `status`、`報廢申請中` 回 `409`） |
| `GET /api/equipment/{property_id}/change-logs` | 查詢單一設備異動紀錄（依 `change_seq DESC` 排序） |
| `GET /api/equipment/{property_id}/maintenance` | 查詢單一設備維修歷史（`報廢申請中` 設備仍可查詢） |
| `POST /api/equipment/{property_id}/maintenance` | 新增報修紀錄（`報廢申請中` 回 `409`；驗完工日與狀態） |
| `PATCH /api/equipment/{property_id}/maintenance/{repair_id}` | 更新維修進度（`報廢申請中` 回 `409`；驗完工日與狀態） |

### 3. CORS 注意事項

- 預設 `CORS_ORIGINS=*` 時，後端會自動將 `allow_credentials` 設為 `False`，避免違反瀏覽器 CORS 規範。
- 若前端未來需要使用 Cookie / Session 或開啟 `credentials: 'include'`，請將環境變數設為明確的前端來源（例如 `CORS_ORIGINS=http://localhost:5173`），後端即會自動啟用 `allow_credentials=True`。

---

## 三、組員擴充與整合位置

### 1. 掛載其他子系統的 Router

1. 在 `backend/schemas/` 新增對應的 Pydantic 模型檔（例如 `scrap.py`、`inspection.py`）。
2. 在 `backend/routers/` 新增對應的路由檔（例如 `auth.py`、`inspection.py`、`scrap.py`、`announcement.py`），在檔案內建立 `router = APIRouter()`。
3. 開啟 `backend/main.py` 第 **57～67 行**（「子系統 Router 掛載區」），引入並以 `app.include_router(...)` 掛載即可：

```python
from backend.routers import auth, inspection, scrap, announcement
app.include_router(auth.router, prefix="/api", tags=["使用者管理"])
app.include_router(inspection.router, prefix="/api", tags=["抽查管理"])
app.include_router(scrap.router, prefix="/api", tags=["報廢管理"])
app.include_router(announcement.router, prefix="/api", tags=["公告管理"])
```

### 2. 替換正式登入驗證（JWT / Session）

所有需要保管人身分驗證的端點皆統一透過 `Depends(get_current_custodian)` 注入 `CurrentCustodian`。

使用者管理子系統完成登入功能後，**只需修改 `backend/dependencies.py` 第 23～95 行的 `get_current_custodian` 函式**（已標記 `TODO(auth-integration)`）：
- 將原本讀取 `Header(alias="X-User-Id")` 改為解析 `Authorization: Bearer <JWT>` 或 Session Cookie 並取得已驗證的 `user_id`。
- 維持原本的資料庫角色檢查與 `CurrentCustodian` 回傳型別，其餘所有子系統的路由程式碼**完全不需改動**。
