"""設備與設備異動紀錄 Pydantic Schema。"""

from datetime import date, datetime
from decimal import Decimal
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

EquipmentStatus = Literal["使用中", "報廢申請中"]
ChangeType = Literal["存放位置變更", "保管人變更", "其他資料修正"]


def _strip_non_empty(value: str, field_label: str) -> str:
    cleaned = value.strip()
    if not cleaned:
        raise ValueError(f"{field_label}不可為空白")
    return cleaned


class EquipmentCreate(BaseModel):
    """新增設備請求模型（custodian_id 自動綁定目前登入保管人，status 固定為「使用中」）。"""

    model_config = ConfigDict(extra="forbid")

    property_id: str = Field(..., min_length=1, max_length=30, description="財產編號（唯一主鍵）")
    equipment_name: str = Field(..., min_length=1, max_length=100, description="設備名稱")
    spec_model: Optional[str] = Field(default=None, max_length=100, description="規格／型號（可選）")
    purchase_date: date = Field(..., description="購入日期（YYYY-MM-DD）")
    useful_life_years: int = Field(..., gt=0, description="使用年限（年，須大於 0）")
    purchase_amount: Decimal = Field(
        ...,
        ge=Decimal("0"),
        max_digits=12,
        decimal_places=2,
        description="購入金額（須大於等於 0，最多兩位小數）",
    )
    funding_source: str = Field(..., min_length=1, max_length=50, description="經費來源")
    location: str = Field(..., min_length=1, max_length=100, description="存放位置")
    unit_id: int = Field(..., gt=0, description="所屬單位編號")

    @field_validator("property_id")
    @classmethod
    def validate_property_id(cls, value: str) -> str:
        return _strip_non_empty(value, "財產編號")

    @field_validator("equipment_name")
    @classmethod
    def validate_equipment_name(cls, value: str) -> str:
        return _strip_non_empty(value, "設備名稱")

    @field_validator("funding_source")
    @classmethod
    def validate_funding_source(cls, value: str) -> str:
        return _strip_non_empty(value, "經費來源")

    @field_validator("location")
    @classmethod
    def validate_location(cls, value: str) -> str:
        return _strip_non_empty(value, "存放位置")

    @field_validator("spec_model")
    @classmethod
    def validate_spec_model(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        cleaned = value.strip()
        return cleaned if cleaned else None


class EquipmentUpdate(BaseModel):
    """修改設備請求模型（嚴禁傳入 status 或未定義欄位）。"""

    model_config = ConfigDict(extra="forbid")

    equipment_name: Optional[str] = Field(
        default=None, min_length=1, max_length=100, description="設備名稱"
    )
    spec_model: Optional[str] = Field(
        default=None, max_length=100, description="規格／型號（傳入 null 可清空）"
    )
    purchase_date: Optional[date] = Field(default=None, description="購入日期（YYYY-MM-DD）")
    useful_life_years: Optional[int] = Field(
        default=None, gt=0, description="使用年限（年，須大於 0）"
    )
    purchase_amount: Optional[Decimal] = Field(
        default=None,
        ge=Decimal("0"),
        max_digits=12,
        decimal_places=2,
        description="購入金額（須大於等於 0，最多兩位小數）",
    )
    funding_source: Optional[str] = Field(
        default=None, min_length=1, max_length=50, description="經費來源"
    )
    location: Optional[str] = Field(
        default=None, min_length=1, max_length=100, description="存放位置"
    )
    custodian_id: Optional[int] = Field(
        default=None, gt=0, description="移轉後之新保管人編號（須存在於 CUSTODIAN）"
    )
    unit_id: Optional[int] = Field(
        default=None, gt=0, description="所屬單位編號（須存在於 UNIT）"
    )

    @field_validator("equipment_name")
    @classmethod
    def validate_equipment_name(cls, value: Optional[str]) -> Optional[str]:
        return _strip_non_empty(value, "設備名稱") if value is not None else None

    @field_validator("funding_source")
    @classmethod
    def validate_funding_source(cls, value: Optional[str]) -> Optional[str]:
        return _strip_non_empty(value, "經費來源") if value is not None else None

    @field_validator("location")
    @classmethod
    def validate_location(cls, value: Optional[str]) -> Optional[str]:
        return _strip_non_empty(value, "存放位置") if value is not None else None

    @field_validator("spec_model")
    @classmethod
    def validate_spec_model(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        cleaned = value.strip()
        return cleaned if cleaned else None

    @model_validator(mode="after")
    def validate_non_nullable_fields(self) -> "EquipmentUpdate":
        non_nullable = (
            "equipment_name",
            "purchase_date",
            "useful_life_years",
            "purchase_amount",
            "funding_source",
            "location",
            "custodian_id",
            "unit_id",
        )
        for field_name in non_nullable:
            if field_name in self.model_fields_set and getattr(self, field_name) is None:
                raise ValueError(f"欄位 {field_name} 不可設為 null")
        return self


class EquipmentOut(BaseModel):
    """設備完整詳情回應模型（含所屬單位名稱、保管人姓名與導出屆齡資訊）。"""

    property_id: str = Field(..., description="財產編號")
    equipment_name: str = Field(..., description="設備名稱")
    spec_model: Optional[str] = Field(default=None, description="規格／型號")
    purchase_date: date = Field(..., description="購入日期")
    useful_life_years: int = Field(..., description="使用年限（年）")
    purchase_amount: Decimal = Field(..., description="購入金額")
    funding_source: str = Field(..., description="經費來源")
    location: str = Field(..., description="存放位置")
    status: EquipmentStatus = Field(..., description="設備狀態（使用中／報廢申請中）")
    custodian_id: int = Field(..., description="保管人編號")
    custodian_name: str = Field(..., description="保管人姓名")
    unit_id: int = Field(..., description="所屬單位編號")
    unit_name: str = Field(..., description="所屬單位名稱")
    expiry_date: date = Field(..., description="導出屬性：屆齡日期（購入日期 + 使用年限）")
    is_expired: bool = Field(..., description="導出屬性：是否已屆齡（可申請報廢）")


class EquipmentChangeLogOut(BaseModel):
    """設備異動紀錄回應模型。"""

    property_id: str = Field(..., description="財產編號")
    change_seq: int = Field(..., description="同一設備內遞增之異動序號")
    change_date: datetime = Field(..., description="異動時間")
    change_type: ChangeType = Field(..., description="異動類別")
    before_value: Optional[str] = Field(default=None, description="異動前內容")
    after_value: Optional[str] = Field(default=None, description="異動後內容")
