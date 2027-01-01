"""設備維修紀錄 Pydantic Schema。"""

from datetime import date
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

RepairStatus = Literal["待維修", "維修中", "已完成"]


def validate_maintenance_rules(
    repair_date: date,
    repair_status: RepairStatus,
    completion_date: Optional[date],
) -> None:
    """驗證維修日期與狀態商業邏輯（資料庫未設 CHECK，由後端強制把關）。"""
    if completion_date is not None and completion_date < repair_date:
        raise ValueError("完工日期（completion_date）不得早於報修日期（repair_date）")
    if repair_status == "已完成" and completion_date is None:
        raise ValueError("維修狀態為「已完成」時，必須填寫完工日期（completion_date）")


class MaintenanceCreate(BaseModel):
    """新增設備報修紀錄請求模型。"""

    model_config = ConfigDict(extra="forbid")

    repair_date: date = Field(..., description="報修日期（YYYY-MM-DD）")
    fault_reason: str = Field(..., min_length=1, description="故障原因說明")
    repair_content: Optional[str] = Field(default=None, description="維修處理內容（可選）")
    repair_status: RepairStatus = Field(
        default="待維修", description="維修狀態（待維修／維修中／已完成）"
    )
    completion_date: Optional[date] = Field(
        default=None, description="完工日期（YYYY-MM-DD；狀態為「已完成」時必填且不得早於報修日期）"
    )

    @field_validator("fault_reason")
    @classmethod
    def validate_fault_reason(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("故障原因不可為空白")
        return cleaned

    @field_validator("repair_content")
    @classmethod
    def validate_repair_content(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        cleaned = value.strip()
        return cleaned if cleaned else None

    @model_validator(mode="after")
    def validate_dates_and_status(self) -> "MaintenanceCreate":
        validate_maintenance_rules(
            repair_date=self.repair_date,
            repair_status=self.repair_status,
            completion_date=self.completion_date,
        )
        return self


class MaintenanceUpdate(BaseModel):
    """更新設備維修進度請求模型（禁止未定義欄位）。"""

    model_config = ConfigDict(extra="forbid")

    repair_date: Optional[date] = Field(default=None, description="報修日期（YYYY-MM-DD）")
    fault_reason: Optional[str] = Field(default=None, min_length=1, description="故障原因說明")
    repair_content: Optional[str] = Field(
        default=None, description="維修處理內容（傳入 null 可清空）"
    )
    repair_status: Optional[RepairStatus] = Field(
        default=None, description="維修狀態（待維修／維修中／已完成）"
    )
    completion_date: Optional[date] = Field(
        default=None, description="完工日期（YYYY-MM-DD；傳入 null 可清空）"
    )

    @field_validator("fault_reason")
    @classmethod
    def validate_fault_reason(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("故障原因不可為空白")
        return cleaned

    @field_validator("repair_content")
    @classmethod
    def validate_repair_content(cls, value: Optional[str]) -> Optional[str]:
        if value is None:
            return None
        cleaned = value.strip()
        return cleaned if cleaned else None

    @model_validator(mode="after")
    def validate_non_nullable_fields(self) -> "MaintenanceUpdate":
        for field_name in ("repair_date", "fault_reason", "repair_status"):
            if field_name in self.model_fields_set and getattr(self, field_name) is None:
                raise ValueError(f"欄位 {field_name} 不可設為 null")
        return self


class MaintenanceOut(BaseModel):
    """設備維修紀錄回應模型。"""

    repair_id: int = Field(..., description="維修紀錄編號")
    property_id: str = Field(..., description="所屬設備財產編號")
    repair_date: date = Field(..., description="報修日期")
    fault_reason: str = Field(..., description="故障原因")
    repair_content: Optional[str] = Field(default=None, description="維修處理內容")
    repair_status: RepairStatus = Field(..., description="維修狀態")
    completion_date: Optional[date] = Field(default=None, description="完工日期")
