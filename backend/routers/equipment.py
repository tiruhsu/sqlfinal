"""設備管理、設備異動紀錄與設備維修紀錄 RESTful API 路由。"""

import calendar
from datetime import date
from decimal import Decimal
import json
from typing import Any, Optional

from fastapi import APIRouter, Depends, HTTPException, Path, Query, status
import pymysql

from backend.database import db_transaction, get_db_connection
from backend.dependencies import CurrentCustodian, get_current_custodian
from backend.schemas.equipment import (
    EquipmentChangeLogOut,
    EquipmentCreate,
    EquipmentOut,
    EquipmentStatus,
    EquipmentUpdate,
)
from backend.schemas.maintenance import (
    MaintenanceCreate,
    MaintenanceOut,
    MaintenanceUpdate,
    validate_maintenance_rules,
)

router = APIRouter()
HTTP_422 = getattr(status, "HTTP_422_UNPROCESSABLE_CONTENT", 422)

_EQUIPMENT_DETAIL_SELECT = """
    SELECT
        e.`property_id`,
        e.`equipment_name`,
        e.`spec_model`,
        e.`purchase_date`,
        e.`useful_life_years`,
        e.`purchase_amount`,
        e.`funding_source`,
        e.`location`,
        e.`status`,
        e.`custodian_id`,
        u.`name` AS `custodian_name`,
        e.`unit_id`,
        un.`unit_name`
    FROM `EQUIPMENT` AS e
    JOIN `USER_ACCOUNT` AS u ON e.`custodian_id` = u.`user_id`
    JOIN `UNIT` AS un ON e.`unit_id` = un.`unit_id`
"""

# 僅允許透過白名單欄位動態組合 UPDATE 語句，完全防範 SQL Injection
_EQUIPMENT_UPDATE_COLUMNS: dict[str, str] = {
    "equipment_name": "`equipment_name`",
    "spec_model": "`spec_model`",
    "purchase_date": "`purchase_date`",
    "useful_life_years": "`useful_life_years`",
    "purchase_amount": "`purchase_amount`",
    "funding_source": "`funding_source`",
    "location": "`location`",
    "custodian_id": "`custodian_id`",
    "unit_id": "`unit_id`",
}

_OTHER_CHANGE_FIELDS: tuple[str, ...] = (
    "equipment_name",
    "spec_model",
    "purchase_date",
    "useful_life_years",
    "purchase_amount",
    "funding_source",
    "unit_id",
)

_MAINTENANCE_UPDATE_COLUMNS: dict[str, str] = {
    "repair_date": "`repair_date`",
    "fault_reason": "`fault_reason`",
    "repair_content": "`repair_content`",
    "repair_status": "`repair_status`",
    "completion_date": "`completion_date`",
}


def compute_expiry_info(purchase_date: date, useful_life_years: int) -> tuple[date, bool]:
    """動態計算導出屬性：屆齡日期（購入日期 + 使用年限）與是否已屆齡。"""
    target_year = purchase_date.year + useful_life_years
    last_day = calendar.monthrange(target_year, purchase_date.month)[1]
    expiry_date = date(target_year, purchase_date.month, min(purchase_date.day, last_day))
    is_expired = date.today() >= expiry_date
    return expiry_date, is_expired


def _build_equipment_out(row: dict[str, Any]) -> EquipmentOut:
    expiry_date, is_expired = compute_expiry_info(
        row["purchase_date"], row["useful_life_years"]
    )
    return EquipmentOut(
        **row,
        expiry_date=expiry_date,
        is_expired=is_expired,
    )


def _escape_like_pattern(keyword: str) -> str:
    escaped = keyword.replace("|", "||").replace("%", "|%").replace("_", "|_")
    return f"%{escaped}%"


def _serialize_log_value(value: Any) -> Any:
    if isinstance(value, date):
        return value.isoformat()
    if isinstance(value, Decimal):
        return f"{value:.2f}"
    return value


def _fetch_equipment_detail(cursor: Any, property_id: str) -> Optional[dict[str, Any]]:
    cursor.execute(f"{_EQUIPMENT_DETAIL_SELECT} WHERE e.`property_id` = %s", (property_id,))
    return cursor.fetchone()


def _verify_equipment_access(
    cursor: Any,
    property_id: str,
    current_user_id: int,
    *,
    for_update: bool = False,
) -> dict[str, Any]:
    """驗證設備存在（404）且屬於目前登入保管人（403）。"""
    lock_clause = " FOR UPDATE" if for_update else ""
    cursor.execute(
        f"""
        SELECT
            `property_id`, `equipment_name`, `spec_model`, `purchase_date`,
            `useful_life_years`, `purchase_amount`, `funding_source`, `location`,
            `status`, `custodian_id`, `unit_id`
        FROM `EQUIPMENT`
        WHERE `property_id` = %s{lock_clause}
        """,
        (property_id,),
    )
    row = cursor.fetchone()
    if row is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"查無財產編號為 {property_id} 之設備",
        )
    if row["custodian_id"] != current_user_id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="您無權存取或操作非本人保管之設備",
        )
    return row


# ==============================================================================
# 設備管理（EQUIPMENT）
# ==============================================================================


@router.post(
    "/equipment",
    response_model=EquipmentOut,
    status_code=status.HTTP_201_CREATED,
    summary="新增設備",
    description="新增一筆設備資料，custodian_id 自動綁定目前登入保管人，status 固定為「使用中」。",
)
def create_equipment(
    payload: EquipmentCreate,
    current_user: CurrentCustodian = Depends(get_current_custodian),
) -> EquipmentOut:
    with db_transaction() as conn:
        with conn.cursor() as cursor:
            cursor.execute(
                "SELECT `unit_id` FROM `UNIT` WHERE `unit_id` = %s",
                (payload.unit_id,),
            )
            if cursor.fetchone() is None:
                raise HTTPException(
                    status_code=HTTP_422,
                    detail=f"所屬單位編號 {payload.unit_id} 不存在",
                )

            try:
                cursor.execute(
                    """
                    INSERT INTO `EQUIPMENT` (
                        `property_id`, `equipment_name`, `spec_model`, `purchase_date`,
                        `useful_life_years`, `purchase_amount`, `funding_source`,
                        `location`, `status`, `custodian_id`, `unit_id`
                    ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, '使用中', %s, %s)
                    """,
                    (
                        payload.property_id,
                        payload.equipment_name,
                        payload.spec_model,
                        payload.purchase_date,
                        payload.useful_life_years,
                        payload.purchase_amount,
                        payload.funding_source,
                        payload.location,
                        current_user.user_id,
                        payload.unit_id,
                    ),
                )
            except pymysql.err.IntegrityError as exc:
                if exc.args and exc.args[0] == 1062:
                    raise HTTPException(
                        status_code=status.HTTP_409_CONFLICT,
                        detail=f"財產編號 {payload.property_id} 已存在，不可重複新增",
                    ) from exc
                raise

            created_row = _fetch_equipment_detail(cursor, payload.property_id)

    return _build_equipment_out(created_row)


@router.get(
    "/equipment",
    response_model=list[EquipmentOut],
    summary="查詢／搜尋本人保管之設備清單",
    description=(
        "僅回傳目前登入保管人名下的設備，支援依 property_id（模糊比對）、"
        "equipment_name（模糊搜尋）、unit_id、status 與 is_expired 篩選，"
        "並動態計算屆齡日期（expiry_date）與是否已屆齡（is_expired）。"
    ),
)
def list_equipment(
    property_id: Optional[str] = Query(default=None, description="財產編號（模糊比對）"),
    equipment_name: Optional[str] = Query(default=None, description="設備名稱關鍵字（模糊搜尋）"),
    unit_id: Optional[int] = Query(default=None, gt=0, description="所屬單位編號"),
    equipment_status: Optional[EquipmentStatus] = Query(
        default=None, alias="status", description="設備狀態（使用中／報廢申請中）"
    ),
    is_expired: Optional[bool] = Query(
        default=None, description="是否已屆齡（true 僅顯示已屆齡；false 僅顯示未屆齡）"
    ),
    current_user: CurrentCustodian = Depends(get_current_custodian),
) -> list[EquipmentOut]:
    conditions = ["e.`custodian_id` = %s"]
    params: list[Any] = [current_user.user_id]

    if property_id is not None and property_id.strip():
        conditions.append("e.`property_id` LIKE %s ESCAPE '|'")
        params.append(_escape_like_pattern(property_id.strip()))

    if equipment_name is not None and equipment_name.strip():
        conditions.append("e.`equipment_name` LIKE %s ESCAPE '|'")
        params.append(_escape_like_pattern(equipment_name.strip()))

    if unit_id is not None:
        conditions.append("e.`unit_id` = %s")
        params.append(unit_id)

    if equipment_status is not None:
        conditions.append("e.`status` = %s")
        params.append(equipment_status)

    where_clause = " AND ".join(conditions)
    sql = f"{_EQUIPMENT_DETAIL_SELECT} WHERE {where_clause} ORDER BY e.`property_id` ASC"

    with get_db_connection() as conn:
        with conn.cursor() as cursor:
            cursor.execute(sql, tuple(params))
            rows = cursor.fetchall()

    results = [_build_equipment_out(row) for row in rows]
    if is_expired is not None:
        results = [item for item in results if item.is_expired == is_expired]
    return results


@router.get(
    "/equipment/{property_id}",
    response_model=EquipmentOut,
    summary="查詢單一設備詳情",
    description="依財產編號取得完整設備資訊、所屬單位名稱、保管人姓名與導出之屆齡資訊（限本人保管設備）。",
)
def get_equipment_detail(
    property_id: str = Path(..., description="財產編號"),
    current_user: CurrentCustodian = Depends(get_current_custodian),
) -> EquipmentOut:
    with get_db_connection() as conn:
        with conn.cursor() as cursor:
            row = _fetch_equipment_detail(cursor, property_id)

    if row is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail=f"查無財產編號為 {property_id} 之設備",
        )
    if row["custodian_id"] != current_user.user_id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="您無權存取非本人保管之設備",
        )
    return _build_equipment_out(row)


@router.patch(
    "/equipment/{property_id}",
    response_model=EquipmentOut,
    summary="修改設備資料並自動記錄異動歷程",
    description=(
        "在同一資料庫 Transaction 內以 FOR UPDATE 鎖定設備列，更新資料並自動依異動類別"
        "（存放位置變更／保管人變更／其他資料修正）寫入遞增序號之 EQUIPMENT_CHANGE_LOG。"
        "不可傳入 status；若設備目前為「報廢申請中」則禁止修改並回傳 409。"
    ),
)
def update_equipment(
    payload: EquipmentUpdate,
    property_id: str = Path(..., description="財產編號"),
    current_user: CurrentCustodian = Depends(get_current_custodian),
) -> EquipmentOut:
    fields_to_check = payload.model_fields_set

    with db_transaction() as conn:
        with conn.cursor() as cursor:
            existing = _verify_equipment_access(
                cursor, property_id, current_user.user_id, for_update=True
            )

            if existing["status"] == "報廢申請中":
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="此設備目前為「報廢申請中」，禁止修改設備資料",
                )

            # 驗證外鍵：若異動所屬單位，確認單位存在
            if "unit_id" in fields_to_check and payload.unit_id != existing["unit_id"]:
                cursor.execute(
                    "SELECT `unit_id` FROM `UNIT` WHERE `unit_id` = %s",
                    (payload.unit_id,),
                )
                if cursor.fetchone() is None:
                    raise HTTPException(
                        status_code=HTTP_422,
                        detail=f"所屬單位編號 {payload.unit_id} 不存在",
                    )

            # 驗證外鍵：若移轉保管人，確認新保管人存在於 CUSTODIAN
            new_custodian_name: Optional[str] = None
            if (
                "custodian_id" in fields_to_check
                and payload.custodian_id != existing["custodian_id"]
            ):
                cursor.execute(
                    """
                    SELECT c.`user_id`, u.`name`
                    FROM `CUSTODIAN` AS c
                    JOIN `USER_ACCOUNT` AS u ON c.`user_id` = u.`user_id`
                    WHERE c.`user_id` = %s
                    """,
                    (payload.custodian_id,),
                )
                target_custodian = cursor.fetchone()
                if target_custodian is None:
                    raise HTTPException(
                        status_code=HTTP_422,
                        detail=f"新保管人編號 {payload.custodian_id} 不存在或不具備財產保管人資格",
                    )
                new_custodian_name = target_custodian["name"]

            # 計算實際有變動的欄位
            changed_values: dict[str, Any] = {}
            for field_name in fields_to_check:
                new_val = getattr(payload, field_name)
                if new_val != existing[field_name]:
                    changed_values[field_name] = new_val

            # 若內容完全未變動，不更新也不寫入異動紀錄
            if not changed_values:
                current_detail = _fetch_equipment_detail(cursor, property_id)
                return _build_equipment_out(current_detail)

            # 依異動類別整理待寫入之 EQUIPMENT_CHANGE_LOG（順序固定：存放位置 -> 保管人 -> 其他資料修正）
            log_entries: list[tuple[str, Optional[str], Optional[str]]] = []

            if "location" in changed_values:
                log_entries.append(
                    ("存放位置變更", existing["location"], changed_values["location"])
                )

            if "custodian_id" in changed_values:
                before_custodian = f"{existing['custodian_id']} ({current_user.name})"
                after_custodian = f"{changed_values['custodian_id']} ({new_custodian_name})"
                log_entries.append(("保管人變更", before_custodian, after_custodian))

            other_before: dict[str, Any] = {}
            other_after: dict[str, Any] = {}
            for field_name in _OTHER_CHANGE_FIELDS:
                if field_name in changed_values:
                    other_before[field_name] = _serialize_log_value(existing[field_name])
                    other_after[field_name] = _serialize_log_value(changed_values[field_name])

            if other_before:
                log_entries.append(
                    (
                        "其他資料修正",
                        json.dumps(other_before, ensure_ascii=False),
                        json.dumps(other_after, ensure_ascii=False),
                    )
                )

            # 執行 EQUIPMENT 更新
            set_clauses = [
                f"{_EQUIPMENT_UPDATE_COLUMNS[col]} = %s" for col in changed_values
            ]
            update_params = list(changed_values.values()) + [property_id]
            cursor.execute(
                f"UPDATE `EQUIPMENT` SET {', '.join(set_clauses)} WHERE `property_id` = %s",
                tuple(update_params),
            )

            # 取得目前最大異動序號並依序寫入
            cursor.execute(
                """
                SELECT COALESCE(MAX(`change_seq`), 0) AS `max_seq`
                FROM `EQUIPMENT_CHANGE_LOG`
                WHERE `property_id` = %s
                """,
                (property_id,),
            )
            next_seq = int(cursor.fetchone()["max_seq"])

            for change_type, before_val, after_val in log_entries:
                next_seq += 1
                cursor.execute(
                    """
                    INSERT INTO `EQUIPMENT_CHANGE_LOG` (
                        `property_id`, `change_seq`, `change_type`, `before_value`, `after_value`
                    ) VALUES (%s, %s, %s, %s, %s)
                    """,
                    (property_id, next_seq, change_type, before_val, after_val),
                )

            updated_detail = _fetch_equipment_detail(cursor, property_id)

    return _build_equipment_out(updated_detail)


# ==============================================================================
# 設備異動紀錄（EQUIPMENT_CHANGE_LOG）
# ==============================================================================


@router.get(
    "/equipment/{property_id}/change-logs",
    response_model=list[EquipmentChangeLogOut],
    summary="查詢單一設備異動紀錄",
    description="依 change_seq 由新到舊（DESC）回傳指定設備的完整異動紀錄（限本人保管設備）。",
)
def list_equipment_change_logs(
    property_id: str = Path(..., description="財產編號"),
    current_user: CurrentCustodian = Depends(get_current_custodian),
) -> list[EquipmentChangeLogOut]:
    with get_db_connection() as conn:
        with conn.cursor() as cursor:
            _verify_equipment_access(cursor, property_id, current_user.user_id)
            cursor.execute(
                """
                SELECT
                    `property_id`, `change_seq`, `change_date`,
                    `change_type`, `before_value`, `after_value`
                FROM `EQUIPMENT_CHANGE_LOG`
                WHERE `property_id` = %s
                ORDER BY `change_seq` DESC
                """,
                (property_id,),
            )
            rows = cursor.fetchall()
    return [EquipmentChangeLogOut(**row) for row in rows]


# ==============================================================================
# 設備維修紀錄（EQUIPMENT_MAINTENANCE）
# ==============================================================================


@router.get(
    "/equipment/{property_id}/maintenance",
    response_model=list[MaintenanceOut],
    summary="查詢單一設備維修歷史",
    description="回傳指定設備的所有維修紀錄，依報修日期與編號降冪排序（限本人保管設備；報廢申請中設備亦允許查詢）。",
)
def list_equipment_maintenance(
    property_id: str = Path(..., description="財產編號"),
    current_user: CurrentCustodian = Depends(get_current_custodian),
) -> list[MaintenanceOut]:
    with get_db_connection() as conn:
        with conn.cursor() as cursor:
            _verify_equipment_access(cursor, property_id, current_user.user_id)
            cursor.execute(
                """
                SELECT
                    `repair_id`, `property_id`, `repair_date`, `fault_reason`,
                    `repair_content`, `repair_status`, `completion_date`
                FROM `EQUIPMENT_MAINTENANCE`
                WHERE `property_id` = %s
                ORDER BY `repair_date` DESC, `repair_id` DESC
                """,
                (property_id,),
            )
            rows = cursor.fetchall()
    return [MaintenanceOut(**row) for row in rows]


@router.post(
    "/equipment/{property_id}/maintenance",
    response_model=MaintenanceOut,
    status_code=status.HTTP_201_CREATED,
    summary="新增設備報修紀錄",
    description=(
        "為本人保管之設備新增一筆維修紀錄；若設備目前為「報廢申請中」則禁止新增並回傳 409。"
        "若有完工日期不可早於報修日期，且狀態為「已完成」時必填完工日期。"
    ),
)
def create_equipment_maintenance(
    payload: MaintenanceCreate,
    property_id: str = Path(..., description="財產編號"),
    current_user: CurrentCustodian = Depends(get_current_custodian),
) -> MaintenanceOut:
    with db_transaction() as conn:
        with conn.cursor() as cursor:
            equipment = _verify_equipment_access(
                cursor, property_id, current_user.user_id, for_update=True
            )
            if equipment["status"] == "報廢申請中":
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="此設備目前為「報廢申請中」，禁止新增維修紀錄",
                )

            cursor.execute(
                """
                INSERT INTO `EQUIPMENT_MAINTENANCE` (
                    `property_id`, `repair_date`, `fault_reason`,
                    `repair_content`, `repair_status`, `completion_date`
                ) VALUES (%s, %s, %s, %s, %s, %s)
                """,
                (
                    property_id,
                    payload.repair_date,
                    payload.fault_reason,
                    payload.repair_content,
                    payload.repair_status,
                    payload.completion_date,
                ),
            )
            repair_id = cursor.lastrowid
            cursor.execute(
                """
                SELECT
                    `repair_id`, `property_id`, `repair_date`, `fault_reason`,
                    `repair_content`, `repair_status`, `completion_date`
                FROM `EQUIPMENT_MAINTENANCE`
                WHERE `repair_id` = %s
                """,
                (repair_id,),
            )
            created = cursor.fetchone()
    return MaintenanceOut(**created)


@router.patch(
    "/equipment/{property_id}/maintenance/{repair_id}",
    response_model=MaintenanceOut,
    summary="更新設備維修進度",
    description=(
        "更新本人保管設備之指定維修紀錄；若設備目前為「報廢申請中」則禁止修改並回傳 409。"
        "更新後仍強制驗證完工日期不得早於報修日期，且狀態為「已完成」時須具備完工日期。"
    ),
)
def update_equipment_maintenance(
    payload: MaintenanceUpdate,
    property_id: str = Path(..., description="財產編號"),
    repair_id: int = Path(..., gt=0, description="維修紀錄編號"),
    current_user: CurrentCustodian = Depends(get_current_custodian),
) -> MaintenanceOut:
    fields_to_update = payload.model_fields_set

    with db_transaction() as conn:
        with conn.cursor() as cursor:
            equipment = _verify_equipment_access(
                cursor, property_id, current_user.user_id, for_update=True
            )
            if equipment["status"] == "報廢申請中":
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="此設備目前為「報廢申請中」，禁止修改維修紀錄",
                )

            cursor.execute(
                """
                SELECT
                    `repair_id`, `property_id`, `repair_date`, `fault_reason`,
                    `repair_content`, `repair_status`, `completion_date`
                FROM `EQUIPMENT_MAINTENANCE`
                WHERE `repair_id` = %s AND `property_id` = %s
                FOR UPDATE
                """,
                (repair_id, property_id),
            )
            existing = cursor.fetchone()
            if existing is None:
                raise HTTPException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    detail=f"查無設備 {property_id} 對應之維修紀錄編號 {repair_id}",
                )

            effective_repair_date = (
                payload.repair_date
                if "repair_date" in fields_to_update
                else existing["repair_date"]
            )
            effective_repair_status = (
                payload.repair_status
                if "repair_status" in fields_to_update
                else existing["repair_status"]
            )
            effective_completion_date = (
                payload.completion_date
                if "completion_date" in fields_to_update
                else existing["completion_date"]
            )

            try:
                validate_maintenance_rules(
                    repair_date=effective_repair_date,
                    repair_status=effective_repair_status,
                    completion_date=effective_completion_date,
                )
            except ValueError as exc:
                raise HTTPException(
                    status_code=HTTP_422,
                    detail=str(exc),
                ) from exc

            changed_values: dict[str, Any] = {}
            for field_name in fields_to_update:
                new_val = getattr(payload, field_name)
                if new_val != existing[field_name]:
                    changed_values[field_name] = new_val

            if changed_values:
                set_clauses = [
                    f"{_MAINTENANCE_UPDATE_COLUMNS[col]} = %s" for col in changed_values
                ]
                update_params = list(changed_values.values()) + [repair_id, property_id]
                cursor.execute(
                    f"""
                    UPDATE `EQUIPMENT_MAINTENANCE`
                    SET {', '.join(set_clauses)}
                    WHERE `repair_id` = %s AND `property_id` = %s
                    """,
                    tuple(update_params),
                )

            cursor.execute(
                """
                SELECT
                    `repair_id`, `property_id`, `repair_date`, `fault_reason`,
                    `repair_content`, `repair_status`, `completion_date`
                FROM `EQUIPMENT_MAINTENANCE`
                WHERE `repair_id` = %s AND `property_id` = %s
                """,
                (repair_id, property_id),
            )
            updated = cursor.fetchone()

    return MaintenanceOut(**updated)
