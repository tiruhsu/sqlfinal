"""應用程式設定模組（支援以環境變數覆寫本地預設值）。"""

from dataclasses import dataclass, field
import os


def _parse_cors_origins(raw: str) -> list[str]:
    origins = [item.strip() for item in raw.split(",") if item.strip()]
    return origins or ["*"]


@dataclass(frozen=True)
class Settings:
    db_host: str = field(default_factory=lambda: os.getenv("DB_HOST", "127.0.0.1"))
    db_port: int = field(default_factory=lambda: int(os.getenv("DB_PORT", "3306")))
    db_name: str = field(default_factory=lambda: os.getenv("DB_NAME", "app_db"))
    db_user: str = field(default_factory=lambda: os.getenv("DB_USER", "app_user"))
    db_password: str = field(default_factory=lambda: os.getenv("DB_PASSWORD", "mysql"))
    cors_origins: list[str] = field(
        default_factory=lambda: _parse_cors_origins(os.getenv("CORS_ORIGINS", "*"))
    )


def get_settings() -> Settings:
    """每次呼叫讀取目前環境變數，方便測試環境動態覆寫設定。"""
    return Settings()
