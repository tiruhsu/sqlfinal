"""設備管理 CRUD、權限隔離、屆齡導出屬性與異動紀錄 Transaction 測試。"""

import json

from backend.tests.conftest import USER1_HEADERS, USER2_HEADERS


def test_create_equipment_success_and_duplicate_409(client):
    payload = {
        "property_id": "TEST-115-0001",
        "equipment_name": "光譜分析儀",
        "spec_model": "Ocean HDX",
        "purchase_date": "2026-05-01",
        "useful_life_years": 6,
        "purchase_amount": "125000.50",
        "funding_source": "國科會計畫",
        "location": "理學院 305 實驗室",
        "unit_id": 3,
    }
    resp = client.post("/api/equipment", json=payload, headers=USER1_HEADERS)
    assert resp.status_code == 201
    body = resp.json()
    assert body["property_id"] == "TEST-115-0001"
    assert body["custodian_id"] == 1
    assert body["custodian_name"] == "王大明"
    assert body["unit_name"] == "人工智慧研究中心"
    assert body["status"] == "使用中"
    assert body["expiry_date"] == "2032-05-01"
    assert body["is_expired"] is False

    # 重複 property_id 回傳 409 Conflict
    dup = client.post("/api/equipment", json=payload, headers=USER1_HEADERS)
    assert dup.status_code == 409


def test_create_equipment_validation_errors(client):
    base = {
        "property_id": "TEST-115-0002",
        "equipment_name": "測試設備",
        "purchase_date": "2026-01-01",
        "useful_life_years": 5,
        "purchase_amount": "1000.00",
        "funding_source": "校務基金",
        "location": "工學院 101",
        "unit_id": 1,
    }

    # unit_id 不存在 -> 422
    bad_unit = {**base, "unit_id": 999}
    assert client.post("/api/equipment", json=bad_unit, headers=USER1_HEADERS).status_code == 422

    # useful_life_years <= 0 -> 422
    bad_life = {**base, "useful_life_years": 0}
    assert client.post("/api/equipment", json=bad_life, headers=USER1_HEADERS).status_code == 422

    # purchase_amount < 0 -> 422
    bad_amount = {**base, "purchase_amount": "-1.00"}
    assert client.post("/api/equipment", json=bad_amount, headers=USER1_HEADERS).status_code == 422

    # 傳入未定義／不允許欄位（例如 status）-> 422
    extra_status = {**base, "status": "報廢申請中"}
    assert client.post("/api/equipment", json=extra_status, headers=USER1_HEADERS).status_code == 422


def test_list_equipment_isolation_filters_and_derived_expiry(client):
    # 王大明只看到自己名下 3 筆設備
    resp = client.get("/api/equipment", headers=USER1_HEADERS)
    assert resp.status_code == 200
    items = {item["property_id"]: item for item in resp.json()}
    assert set(items.keys()) == {"NUK-107-0003", "NUK-108-0002", "NUK-112-0001"}
    assert items["NUK-112-0001"]["expiry_date"] == "2029-03-15"
    assert items["NUK-112-0001"]["is_expired"] is False
    assert items["NUK-108-0002"]["expiry_date"] == "2024-09-01"
    assert items["NUK-108-0002"]["is_expired"] is True

    # 林小美的閏日購入設備（2020-02-29 + 5 年 = 2025-02-28）
    resp_u2 = client.get("/api/equipment", headers=USER2_HEADERS)
    assert resp_u2.status_code == 200
    items_u2 = {item["property_id"]: item for item in resp_u2.json()}
    assert items_u2["NUK-109-0005"]["expiry_date"] == "2025-02-28"
    assert items_u2["NUK-109-0005"]["is_expired"] is True

    # property_id 模糊比對
    by_pid = client.get("/api/equipment", params={"property_id": "NUK-112"}, headers=USER1_HEADERS)
    assert [i["property_id"] for i in by_pid.json()] == ["NUK-112-0001"]

    # equipment_name 模糊搜尋
    by_name = client.get("/api/equipment", params={"equipment_name": "投影"}, headers=USER1_HEADERS)
    assert [i["property_id"] for i in by_name.json()] == ["NUK-108-0002"]

    # unit_id 篩選
    by_unit = client.get("/api/equipment", params={"unit_id": 3}, headers=USER1_HEADERS)
    assert [i["property_id"] for i in by_unit.json()] == ["NUK-107-0003"]

    # status 篩選
    by_status = client.get("/api/equipment", params={"status": "報廢申請中"}, headers=USER1_HEADERS)
    assert [i["property_id"] for i in by_status.json()] == ["NUK-107-0003"]

    # is_expired 篩選
    expired_only = client.get("/api/equipment", params={"is_expired": "true"}, headers=USER1_HEADERS)
    assert [i["property_id"] for i in expired_only.json()] == ["NUK-107-0003", "NUK-108-0002"]

    active_only = client.get("/api/equipment", params={"is_expired": "false"}, headers=USER1_HEADERS)
    assert [i["property_id"] for i in active_only.json()] == ["NUK-112-0001"]


def test_get_equipment_detail_ownership_and_404(client):
    ok = client.get("/api/equipment/NUK-112-0001", headers=USER1_HEADERS)
    assert ok.status_code == 200
    assert ok.json()["unit_name"] == "資訊工程學系"
    assert ok.json()["custodian_name"] == "王大明"

    # 存取他人設備 -> 403
    forbidden = client.get("/api/equipment/NUK-113-0004", headers=USER1_HEADERS)
    assert forbidden.status_code == 403

    # 查無設備 -> 404
    missing = client.get("/api/equipment/NUK-NOT-EXIST", headers=USER1_HEADERS)
    assert missing.status_code == 404


def test_patch_equipment_forbids_status_extra_fields_and_scrapping(client):
    # 傳入 status -> 422（由 extra="forbid" 擋下）
    resp_status = client.patch(
        "/api/equipment/NUK-112-0001",
        json={"status": "報廢申請中"},
        headers=USER1_HEADERS,
    )
    assert resp_status.status_code == 422

    # 傳入未定義欄位 -> 422
    resp_extra = client.patch(
        "/api/equipment/NUK-112-0001",
        json={"unknown_field": "x"},
        headers=USER1_HEADERS,
    )
    assert resp_extra.status_code == 422

    # 報廢申請中設備禁止修改 -> 409
    resp_scrap = client.patch(
        "/api/equipment/NUK-107-0003",
        json={"location": "新倉庫"},
        headers=USER1_HEADERS,
    )
    assert resp_scrap.status_code == 409

    # 修改他人設備 -> 403；查無設備 -> 404
    assert (
        client.patch(
            "/api/equipment/NUK-113-0004",
            json={"location": "入侵測試"},
            headers=USER1_HEADERS,
        ).status_code
        == 403
    )
    assert (
        client.patch(
            "/api/equipment/NUK-NOT-EXIST",
            json={"location": "不存在"},
            headers=USER1_HEADERS,
        ).status_code
        == 404
    )


def test_patch_equipment_noop_does_not_insert_change_log(client):
    before_logs = client.get("/api/equipment/NUK-112-0001/change-logs", headers=USER1_HEADERS).json()
    assert len(before_logs) == 2

    resp = client.patch(
        "/api/equipment/NUK-112-0001",
        json={"location": "工學院 402 實驗室", "purchase_amount": "185000"},
        headers=USER1_HEADERS,
    )
    assert resp.status_code == 200

    after_logs = client.get("/api/equipment/NUK-112-0001/change-logs", headers=USER1_HEADERS).json()
    assert len(after_logs) == 2


def test_patch_equipment_multi_category_change_logs_and_utf8_json(client):
    resp = client.patch(
        "/api/equipment/NUK-112-0001",
        json={
            "location": "工學院 508 人工智慧實驗室",
            "equipment_name": "高效能 GPU 工作站",
            "purchase_amount": "190000.00",
        },
        headers=USER1_HEADERS,
    )
    assert resp.status_code == 200
    body = resp.json()
    assert body["location"] == "工學院 508 人工智慧實驗室"
    assert body["equipment_name"] == "高效能 GPU 工作站"

    logs_resp = client.get("/api/equipment/NUK-112-0001/change-logs", headers=USER1_HEADERS)
    assert logs_resp.status_code == 200
    logs = logs_resp.json()

    # 依 change_seq DESC 排序：[4, 3, 2, 1]
    assert [log["change_seq"] for log in logs] == [4, 3, 2, 1]

    # seq 3：存放位置變更
    assert logs[1]["change_type"] == "存放位置變更"
    assert logs[1]["before_value"] == "工學院 402 實驗室"
    assert logs[1]["after_value"] == "工學院 508 人工智慧實驗室"

    # seq 4：其他資料修正，確保 ensure_ascii=False 直接儲存可讀中文 JSON
    assert logs[0]["change_type"] == "其他資料修正"
    assert "\\u" not in logs[0]["before_value"]
    assert "\\u" not in logs[0]["after_value"]
    assert "高效能運算工作站" in logs[0]["before_value"]
    assert "高效能 GPU 工作站" in logs[0]["after_value"]
    assert json.loads(logs[0]["before_value"]) == {
        "equipment_name": "高效能運算工作站",
        "purchase_amount": "185000.00",
    }
    assert json.loads(logs[0]["after_value"]) == {
        "equipment_name": "高效能 GPU 工作站",
        "purchase_amount": "190000.00",
    }


def test_patch_equipment_custodian_transfer_and_permission_handover(client):
    resp = client.patch(
        "/api/equipment/NUK-112-0001",
        json={"custodian_id": 2},
        headers=USER1_HEADERS,
    )
    assert resp.status_code == 200
    assert resp.json()["custodian_id"] == 2
    assert resp.json()["custodian_name"] == "林小美"

    # 原保管人王大明喪失存取權（403）
    assert client.get("/api/equipment/NUK-112-0001", headers=USER1_HEADERS).status_code == 403
    assert (
        client.get("/api/equipment/NUK-112-0001/change-logs", headers=USER1_HEADERS).status_code
        == 403
    )

    # 新保管人林小美可正常查詢並看到保管人變更紀錄
    new_logs = client.get("/api/equipment/NUK-112-0001/change-logs", headers=USER2_HEADERS)
    assert new_logs.status_code == 200
    latest = new_logs.json()[0]
    assert latest["change_seq"] == 3
    assert latest["change_type"] == "保管人變更"
    assert latest["before_value"] == "1 (王大明)"
    assert latest["after_value"] == "2 (林小美)"


def test_patch_equipment_invalid_custodian_rolls_back_atomically(client):
    # user_id = 3 非 CUSTODIAN，整個 Transaction 應回滾，location 不可被寫入
    resp = client.patch(
        "/api/equipment/NUK-112-0001",
        json={"location": "不應被寫入的位置", "custodian_id": 3},
        headers=USER1_HEADERS,
    )
    assert resp.status_code == 422

    detail = client.get("/api/equipment/NUK-112-0001", headers=USER1_HEADERS).json()
    assert detail["location"] == "工學院 402 實驗室"
    assert detail["custodian_id"] == 1

    logs = client.get("/api/equipment/NUK-112-0001/change-logs", headers=USER1_HEADERS).json()
    assert len(logs) == 2


def test_change_logs_ownership_and_404(client):
    assert (
        client.get("/api/equipment/NUK-113-0004/change-logs", headers=USER1_HEADERS).status_code
        == 403
    )
    assert (
        client.get("/api/equipment/NUK-NOT-EXIST/change-logs", headers=USER1_HEADERS).status_code
        == 404
    )
