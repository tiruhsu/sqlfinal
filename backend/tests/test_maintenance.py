"""設備維修紀錄（EQUIPMENT_MAINTENANCE）CRUD、權限隔離、報廢鎖定與日期驗證測試。"""

from backend.tests.conftest import USER1_HEADERS


def test_list_maintenance_ownership_404_and_scrapping_allowed(client):
    # 本人一般設備
    resp = client.get("/api/equipment/NUK-112-0001/maintenance", headers=USER1_HEADERS)
    assert resp.status_code == 200
    assert len(resp.json()) == 1
    assert resp.json()[0]["repair_status"] == "已完成"

    # 本人「報廢申請中」設備允許查詢維修歷史（GET 200）
    scrap_hist = client.get("/api/equipment/NUK-107-0003/maintenance", headers=USER1_HEADERS)
    assert scrap_hist.status_code == 200
    assert len(scrap_hist.json()) == 1
    assert scrap_hist.json()[0]["repair_id"] == 4

    # 他人設備 -> 403；無設備 -> 404
    assert (
        client.get("/api/equipment/NUK-113-0004/maintenance", headers=USER1_HEADERS).status_code
        == 403
    )
    assert (
        client.get("/api/equipment/NUK-NOT-EXIST/maintenance", headers=USER1_HEADERS).status_code
        == 404
    )


def test_create_maintenance_success_and_business_validation(client):
    # 正常新增待維修紀錄
    ok = client.post(
        "/api/equipment/NUK-112-0001/maintenance",
        json={
            "repair_date": "2026-12-20",
            "fault_reason": "電源供應器異常跳電",
            "repair_status": "待維修",
        },
        headers=USER1_HEADERS,
    )
    assert ok.status_code == 201
    created = ok.json()
    assert created["property_id"] == "NUK-112-0001"
    assert created["repair_status"] == "待維修"
    assert created["completion_date"] is None

    # 完工日期早於報修日期 -> 422
    bad_date = client.post(
        "/api/equipment/NUK-112-0001/maintenance",
        json={
            "repair_date": "2026-12-20",
            "fault_reason": "硬碟壞軌",
            "repair_status": "已完成",
            "completion_date": "2026-12-19",
        },
        headers=USER1_HEADERS,
    )
    assert bad_date.status_code == 422

    # 狀態為「已完成」但缺少 completion_date -> 422
    missing_completion = client.post(
        "/api/equipment/NUK-112-0001/maintenance",
        json={
            "repair_date": "2026-12-20",
            "fault_reason": "記憶體故障",
            "repair_status": "已完成",
        },
        headers=USER1_HEADERS,
    )
    assert missing_completion.status_code == 422

    # 傳入未定義欄位 -> 422
    extra_field = client.post(
        "/api/equipment/NUK-112-0001/maintenance",
        json={
            "repair_date": "2026-12-20",
            "fault_reason": "測試",
            "unexpected": 123,
        },
        headers=USER1_HEADERS,
    )
    assert extra_field.status_code == 422

    # 他人設備 -> 403；不存在設備 -> 404
    assert (
        client.post(
            "/api/equipment/NUK-113-0004/maintenance",
            json={"repair_date": "2026-12-20", "fault_reason": "他人設備測試"},
            headers=USER1_HEADERS,
        ).status_code
        == 403
    )
    assert (
        client.post(
            "/api/equipment/NUK-NOT-EXIST/maintenance",
            json={"repair_date": "2026-12-20", "fault_reason": "不存在測試"},
            headers=USER1_HEADERS,
        ).status_code
        == 404
    )


def test_scrapping_equipment_forbids_post_and_patch_maintenance_with_409(client):
    # 報廢申請中設備（NUK-107-0003）禁止新增維修紀錄 -> 409
    post_resp = client.post(
        "/api/equipment/NUK-107-0003/maintenance",
        json={
            "repair_date": "2026-12-25",
            "fault_reason": "嘗試對報廢申請中設備報修",
        },
        headers=USER1_HEADERS,
    )
    assert post_resp.status_code == 409

    # 報廢申請中設備（NUK-107-0003）禁止修改維修紀錄 -> 409
    patch_resp = client.patch(
        "/api/equipment/NUK-107-0003/maintenance/4",
        json={"repair_content": "嘗試修改報廢申請中設備之維修紀錄"},
        headers=USER1_HEADERS,
    )
    assert patch_resp.status_code == 409


def test_update_maintenance_progress_and_date_rules(client):
    # NUK-108-0002 的 repair_id = 2（repair_date = 2026-11-20，狀態為「維修中」）
    # 1. 設為「已完成」但未提供 completion_date -> 422
    no_date = client.patch(
        "/api/equipment/NUK-108-0002/maintenance/2",
        json={"repair_status": "已完成"},
        headers=USER1_HEADERS,
    )
    assert no_date.status_code == 422

    # 2. completion_date 早於既有 repair_date（2026-11-20）-> 422
    early_date = client.patch(
        "/api/equipment/NUK-108-0002/maintenance/2",
        json={"repair_status": "已完成", "completion_date": "2026-11-19"},
        headers=USER1_HEADERS,
    )
    assert early_date.status_code == 422

    # 3. 傳入未定義欄位 -> 422（extra="forbid"）
    extra = client.patch(
        "/api/equipment/NUK-108-0002/maintenance/2",
        json={"status": "已完成"},
        headers=USER1_HEADERS,
    )
    assert extra.status_code == 422

    # 4. 正常更新為「已完成」並填入合法完工日 -> 200
    ok = client.patch(
        "/api/equipment/NUK-108-0002/maintenance/2",
        json={
            "repair_status": "已完成",
            "completion_date": "2026-11-28",
            "repair_content": "原廠已更換光機模組並測試正常",
        },
        headers=USER1_HEADERS,
    )
    assert ok.status_code == 200
    updated = ok.json()
    assert updated["repair_status"] == "已完成"
    assert updated["completion_date"] == "2026-11-28"
    assert updated["repair_content"] == "原廠已更換光機模組並測試正常"


def test_update_maintenance_cross_equipment_and_ownership_errors(client):
    # repair_id=2 屬於 NUK-108-0002，透過 NUK-112-0001 路徑存取應回傳 404
    mismatch = client.patch(
        "/api/equipment/NUK-112-0001/maintenance/2",
        json={"repair_content": "跨設備竄改測試"},
        headers=USER1_HEADERS,
    )
    assert mismatch.status_code == 404

    # 他人設備 -> 403
    forbidden = client.patch(
        "/api/equipment/NUK-113-0004/maintenance/3",
        json={"repair_status": "維修中"},
        headers=USER1_HEADERS,
    )
    assert forbidden.status_code == 403
