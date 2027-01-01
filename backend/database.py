"""PyMySQL 資料庫連線與交易（Transaction）管理模組。"""

from contextlib import contextmanager
from typing import Iterator

import pymysql
from pymysql.connections import Connection
from pymysql.cursors import DictCursor

from backend.config import get_settings


def create_connection() -> Connection:
    """建立使用 utf8mb4 與 DictCursor 的 MySQL 連線（預設關閉 autocommit）。"""
    settings = get_settings()
    return pymysql.connect(
        host=settings.db_host,
        port=settings.db_port,
        user=settings.db_user,
        password=settings.db_password,
        database=settings.db_name,
        charset="utf8mb4",
        cursorclass=DictCursor,
        autocommit=False,
    )


@contextmanager
def get_db_connection() -> Iterator[Connection]:
    """提供一般唯讀查詢用連線，離開區塊時自動關閉。"""
    conn = create_connection()
    try:
        yield conn
    finally:
        conn.close()


@contextmanager
def db_transaction() -> Iterator[Connection]:
    """提供具原子性的交易連線：正常離開自動 commit，發生例外自動 rollback。"""
    conn = create_connection()
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
