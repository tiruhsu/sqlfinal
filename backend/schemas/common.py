"""共用與前端下拉選單輔助 Pydantic Schema。"""

from typing import Literal

from pydantic import BaseModel, Field

UnitType = Literal["行政單位", "教學單位", "研究單位"]
PersonType = Literal["教師", "職員"]


class HealthOut(BaseModel):
    """健康檢查回應模型。"""

    status: str = Field(..., description="服務狀態（ok）")
    database: str = Field(..., description="資料庫連線狀態（connected）")


class UnitOut(BaseModel):
    """單位下拉選單項目。"""

    unit_id: int = Field(..., description="單位編號")
    unit_name: str = Field(..., description="單位名稱")
    unit_type: UnitType = Field(..., description="單位類型")


class CustodianOut(BaseModel):
    """可移轉保管人下拉選單項目。"""

    user_id: int = Field(..., description="保管人使用者編號")
    name: str = Field(..., description="保管人姓名")
    person_type: PersonType = Field(..., description="身分別（教師／職員）")
    unit_id: int = Field(..., description="所屬單位編號")
    unit_name: str = Field(..., description="所屬單位名稱")
