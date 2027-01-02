"""前端表單下拉選單輔助 API 路由（單位清單與可移轉保管人清單）。"""

from fastapi import APIRouter, Depends

from backend.database import get_db_connection
from backend.dependencies import CurrentCustodian, get_current_custodian
from backend.schemas.common import CustodianOut, UnitOut

router = APIRouter()


@router.get(
    "/units",
    response_model=list[UnitOut],
    summary="取得所有單位清單",
    description="供前端新增／修改設備表單製作「所屬單位」下拉選單使用（須具備財產保管人身分）。",
)
def list_units(
    _: CurrentCustodian = Depends(get_current_custodian),
) -> list[UnitOut]:
    sql = """
        SELECT `unit_id`, `unit_name`, `unit_type`
        FROM `UNIT`
        ORDER BY `unit_id` ASC
    """
    with get_db_connection() as conn:
        with conn.cursor() as cursor:
            cursor.execute(sql)
            rows = cursor.fetchall()
    return [UnitOut(**row) for row in rows]


@router.get(
    "/custodians",
    response_model=list[CustodianOut],
    summary="取得可移轉之保管人清單",
    description="供前端設備移轉表單製作「新保管人」下拉選單使用，僅回傳具 CUSTODIAN 角色之教職員（須具備財產保管人身分）。",
)
def list_custodians(
    _: CurrentCustodian = Depends(get_current_custodian),
) -> list[CustodianOut]:
    sql = """
        SELECT
            c.`user_id`,
            u.`name`,
            c.`person_type`,
            u.`unit_id`,
            un.`unit_name`
        FROM `CUSTODIAN` AS c
        JOIN `USER_ACCOUNT` AS u ON c.`user_id` = u.`user_id`
        JOIN `UNIT` AS un ON u.`unit_id` = un.`unit_id`
        ORDER BY c.`user_id` ASC
    """
    with get_db_connection() as conn:
        with conn.cursor() as cursor:
            cursor.execute(sql)
            rows = cursor.fetchall()
    return [CustodianOut(**row) for row in rows]
