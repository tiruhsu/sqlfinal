"""pytest 共用 Fixture：每次測試前後重置為乾淨的開發測試資料狀態。"""

from pathlib import Path

from fastapi.testclient import TestClient
import pymysql
from pymysql.constants import CLIENT
import pytest

from backend.config import get_settings
from backend.main import app

SEED_SQL_PATH = Path(__file__).resolve().parent.parent / "seed_dev.sql"

USER1_HEADERS = {"X-User-Id": "1"}  # 王大明（CUSTODIAN）
USER2_HEADERS = {"X-User-Id": "2"}  # 林小美（CUSTODIAN + EQUIPMENT_MANAGER）
NON_CUSTODIAN_HEADERS = {"X-User-Id": "3"}  # 陳管理（僅 SCRAP_HANDLER）


def reset_dev_database() -> None:
    """清除測試產生的 TEST-% 紀錄並重新執行 backend/seed_dev.sql。"""
    settings = get_settings()
    seed_sql = SEED_SQL_PATH.read_text(encoding="utf-8")

    conn = pymysql.connect(
        host=settings.db_host,
        port=settings.db_port,
        user=settings.db_user,
        password=settings.db_password,
        database=settings.db_name,
        charset="utf8mb4",
        autocommit=False,
        client_flag=CLIENT.MULTI_STATEMENTS,
    )
    try:
        with conn.cursor() as cursor:
            cursor.execute(
                "DELETE FROM `EQUIPMENT_MAINTENANCE` WHERE `property_id` LIKE 'TEST-%'"
            )
            cursor.execute(
                "DELETE FROM `EQUIPMENT_CHANGE_LOG` WHERE `property_id` LIKE 'TEST-%'"
            )
            cursor.execute(
                "DELETE FROM `EQUIPMENT` WHERE `property_id` LIKE 'TEST-%'"
            )
        conn.commit()

        with conn.cursor() as cursor:
            cursor.execute(seed_sql)
            while cursor.nextset():
                pass
        conn.commit()
    finally:
        conn.close()


@pytest.fixture(autouse=True)
def clean_database():
    """每個測試執行前重置資料庫，整個測試結束後亦維持乾淨基準資料。"""
    reset_dev_database()
    yield
    reset_dev_database()


@pytest.fixture()
def client() -> TestClient:
    return TestClient(app)
