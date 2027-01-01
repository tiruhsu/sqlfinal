"""身分驗證（401／403）、健康檢查、CORS 與輔助下拉選單 API 測試。"""

from fastapi.middleware.cors import CORSMiddleware
import pytest

from backend.main import app
from backend.tests.conftest import NON_CUSTODIAN_HEADERS, USER1_HEADERS, USER2_HEADERS


def test_health_check(client):
    resp = client.get("/api/health")
    assert resp.status_code == 200
    assert resp.json() == {"status": "ok", "database": "connected"}


@pytest.mark.parametrize(
    "headers",
    [
        {},
        {"X-User-Id": ""},
        {"X-User-Id": "   "},
        {"X-User-Id": "abc"},
        {"X-User-Id": "0"},
        {"X-User-Id": "-3"},
        {"X-User-Id": "99999"},
    ],
)
def test_invalid_or_missing_auth_header_returns_401(client, headers):
    resp = client.get("/api/equipment", headers=headers)
    assert resp.status_code == 401


@pytest.mark.parametrize("path", ["/api/equipment", "/api/units", "/api/custodians"])
def test_non_custodian_user_returns_403(client, path):
    resp = client.get(path, headers=NON_CUSTODIAN_HEADERS)
    assert resp.status_code == 403


def test_dual_role_custodian_and_manager_can_access(client):
    resp = client.get("/api/equipment", headers=USER2_HEADERS)
    assert resp.status_code == 200
    ids = [item["property_id"] for item in resp.json()]
    assert ids == ["NUK-109-0005", "NUK-113-0004"]


def test_list_units(client):
    resp = client.get("/api/units", headers=USER1_HEADERS)
    assert resp.status_code == 200
    data = resp.json()
    assert len(data) == 3
    assert data[0] == {
        "unit_id": 1,
        "unit_name": "資訊工程學系",
        "unit_type": "教學單位",
    }
    assert {item["unit_type"] for item in data} == {"教學單位", "行政單位", "研究單位"}


def test_list_custodians_excludes_non_custodians(client):
    resp = client.get("/api/custodians", headers=USER1_HEADERS)
    assert resp.status_code == 200
    data = resp.json()
    user_ids = [item["user_id"] for item in data]
    assert user_ids == [1, 2]
    assert 3 not in user_ids
    assert data[0]["name"] == "王大明"
    assert data[0]["person_type"] == "教師"
    assert data[0]["unit_name"] == "資訊工程學系"
    assert data[1]["name"] == "林小美"
    assert data[1]["person_type"] == "職員"
    assert data[1]["unit_name"] == "總務處保管組"


def test_cors_wildcard_disables_allow_credentials():
    cors_mw = next(m for m in app.user_middleware if m.cls is CORSMiddleware)
    assert cors_mw.kwargs["allow_origins"] == ["*"]
    assert cors_mw.kwargs["allow_credentials"] is False
