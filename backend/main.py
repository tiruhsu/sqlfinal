"""高雄大學設備管理系統 — FastAPI 後端主程式入口。"""

from fastapi import FastAPI, HTTPException, status
from fastapi.middleware.cors import CORSMiddleware

from backend.config import get_settings
from backend.database import get_db_connection
from backend.routers import equipment, reference
from backend.schemas.common import HealthOut

settings = get_settings()

app = FastAPI(
    title="高雄大學設備管理系統 API",
    description=(
        "高雄大學設備管理系統後端 RESTful API（目前包含設備管理、異動紀錄、"
        "維修紀錄與輔助下拉選單子系統，並預留其他子系統 Router 掛載入口）。\n\n"
        "### 開發階段身分驗證說明\n"
        "所有受保護端點請於 HTTP Header 帶入 `X-User-Id`（例如 `1` 為王大明、`2` 為林小美）。"
    ),
    version="1.0.0",
)

# 當 CORS_ORIGINS 為 "*" 時關閉 allow_credentials，避免違反瀏覽器 CORS 規範；
# 僅在明確指定允許網域（例如 http://localhost:5173）時啟用 allow_credentials=True。
_allow_all_origins = "*" in settings.cors_origins
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"] if _allow_all_origins else settings.cors_origins,
    allow_credentials=not _allow_all_origins,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get(
    "/api/health",
    response_model=HealthOut,
    tags=["系統狀態"],
    summary="健康檢查",
    description="檢查 FastAPI 服務與 MySQL 資料庫連線是否正常。",
)
def health_check() -> HealthOut:
    try:
        with get_db_connection() as conn:
            with conn.cursor() as cursor:
                cursor.execute("SELECT 1")
                cursor.fetchone()
    except Exception as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=f"資料庫連線失敗：{exc}",
        ) from exc
    return HealthOut(status="ok", database="connected")


# ==============================================================================
# 子系統 Router 掛載區
# ==============================================================================
app.include_router(reference.router, prefix="/api", tags=["輔助下拉選單"])
app.include_router(equipment.router, prefix="/api", tags=["設備管理與維修"])

# 預留給其他組員直接掛載之子系統入口：
# from backend.routers import auth, inspection, scrap, announcement
# app.include_router(auth.router, prefix="/api", tags=["使用者管理"])
# app.include_router(inspection.router, prefix="/api", tags=["抽查管理"])
# app.include_router(scrap.router, prefix="/api", tags=["報廢管理"])
# app.include_router(announcement.router, prefix="/api", tags=["公告管理"])
