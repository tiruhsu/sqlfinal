"""FastAPI 共用身分驗證與權限檢查 Dependency。"""

from dataclasses import dataclass
from typing import Optional

from fastapi import Header, HTTPException, status

from backend.database import get_db_connection


@dataclass(frozen=True)
class CurrentCustodian:
    """目前已驗證之財產保管人身分資訊。"""

    user_id: int
    name: str
    account: str
    person_type: str
    unit_id: int
    unit_name: str


def get_current_custodian(
    x_user_id: Optional[str] = Header(
        default=None,
        alias="X-User-Id",
        description="開發階段模擬登入之使用者編號（正整數），例如 1 或 2",
    ),
) -> CurrentCustodian:
    """驗證目前請求者為有效使用者且具備財產保管人（CUSTODIAN）角色。

    TODO(auth-integration):
        未來整合「使用者管理子系統」時，請將此處改為從
        `Authorization: Bearer <JWT>` 或 Session Cookie 解析已簽章的 `user_id`，
        其餘路由函式無需修改即可沿用 `CurrentCustodian` 介面。
    """
    if x_user_id is None or not x_user_id.strip():
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="缺少身分驗證標頭 X-User-Id",
        )

    try:
        user_id = int(x_user_id.strip())
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="無效的使用者編號格式，X-User-Id 須為正整數",
        ) from exc

    if user_id <= 0:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="無效的使用者編號，X-User-Id 須為正整數",
        )

    sql = """
        SELECT
            u.user_id,
            u.name,
            u.account,
            u.unit_id,
            un.unit_name,
            c.person_type
        FROM `USER_ACCOUNT` AS u
        JOIN `UNIT` AS un ON u.unit_id = un.unit_id
        LEFT JOIN `CUSTODIAN` AS c ON u.user_id = c.user_id
        WHERE u.user_id = %s
    """

    with get_db_connection() as conn:
        with conn.cursor() as cursor:
            cursor.execute(sql, (user_id,))
            row = cursor.fetchone()

    if row is None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="查無此使用者帳號，請確認 X-User-Id 是否正確",
        )

    if row["person_type"] is None:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="此帳號不具備財產保管人（CUSTODIAN）角色權限",
        )

    return CurrentCustodian(
        user_id=row["user_id"],
        name=row["name"],
        account=row["account"],
        person_type=row["person_type"],
        unit_id=row["unit_id"],
        unit_name=row["unit_name"],
    )
