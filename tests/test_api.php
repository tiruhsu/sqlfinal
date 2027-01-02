<?php
declare(strict_types=1);

/**
 * 高雄大學設備管理系統 — PHP PDO API 與 MySQL Stored Procedure 完整自動化測試腳本
 * 執行方式：docker exec php-web php /var/www/html/tests/test_api.php
 */

require_once __DIR__ . '/../src/db.php';

$BASE_URL = getenv('TEST_BASE_URL') ?: 'http://127.0.0.1:80';
$passed = 0;
$failed = 0;

function reset_db(): void
{
    $pdo = get_pdo();
    $pdo->exec("DELETE FROM `AUTH_TOKEN`");
    $pdo->exec("DELETE FROM `ANNOUNCEMENT` WHERE `title` LIKE 'TEST-%'");
    $pdo->exec("DELETE FROM `INSPECTION_TASK` WHERE `academic_year` LIKE 'TEST%'");
    $pdo->exec("DELETE FROM `EQUIPMENT_MAINTENANCE` WHERE `property_id` LIKE 'TEST-%'");
    $pdo->exec("DELETE FROM `EQUIPMENT_CHANGE_LOG` WHERE `property_id` LIKE 'TEST-%'");
    $pdo->exec("DELETE FROM `EQUIPMENT` WHERE `property_id` LIKE 'TEST-%'");

    // 清除測試建立的使用者（先刪角色與 Token，再刪 USER_ACCOUNT）
    $testUserIds = $pdo->query("SELECT `user_id` FROM `USER_ACCOUNT` WHERE `account` LIKE 'test\\_%'")->fetchAll(PDO::FETCH_COLUMN);
    if (!empty($testUserIds)) {
        $in = implode(',', array_map('intval', $testUserIds));
        $pdo->exec("DELETE FROM `AUTH_TOKEN` WHERE `user_id` IN ({$in})");
        $pdo->exec("DELETE FROM `CUSTODIAN` WHERE `user_id` IN ({$in})");
        $pdo->exec("DELETE FROM `EQUIPMENT_MANAGER` WHERE `user_id` IN ({$in})");
        $pdo->exec("DELETE FROM `SCRAP_HANDLER` WHERE `user_id` IN ({$in})");
        $pdo->exec("DELETE FROM `USER_ACCOUNT` WHERE `user_id` IN ({$in})");
    }
    $pdo->exec("DELETE FROM `UNIT` WHERE `unit_name` LIKE 'TEST-%'");

    $seedSql = file_get_contents(__DIR__ . '/../seed_dev.sql');
    if ($seedSql === false) {
        throw new RuntimeException('無法讀取 seed_dev.sql');
    }
    $host = getenv('DB_HOST') ?: 'db';
    $port = getenv('DB_PORT') ?: '3306';
    $name = getenv('DB_NAME') ?: 'app_db';
    $user = getenv('DB_USER') ?: 'app_user';
    $pass = getenv('DB_PASSWORD') !== false ? getenv('DB_PASSWORD') : 'mysql';
    $seedPdo = new PDO("mysql:host={$host};port={$port};dbname={$name};charset=utf8mb4", $user, $pass, [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_EMULATE_PREPARES => true,
    ]);
    $seedPdo->exec($seedSql);
}

/**
 * @param array<string, string> $headers
 * @param array<string, mixed>|null $body
 * @return array{status: int, json: mixed, raw: string}
 */
function http_req(string $method, string $path, array $headers = [], ?array $body = null): array
{
    global $BASE_URL;
    $url = $BASE_URL . $path;
    $headerLines = [];
    foreach ($headers as $k => $v) {
        $headerLines[] = "{$k}: {$v}";
    }
    $content = null;
    if ($body !== null) {
        $content = json_encode($body, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        $headerLines[] = 'Content-Type: application/json';
    }

    $ctx = stream_context_create([
        'http' => [
            'method' => $method,
            'header' => implode("\r\n", $headerLines),
            'content' => $content ?? '',
            'ignore_errors' => true,
            'timeout' => 10,
        ],
    ]);

    $raw = file_get_contents($url, false, $ctx);
    $statusLine = $http_response_header[0] ?? 'HTTP/1.1 500';
    preg_match('/\s(\d{3})\s/', $statusLine, $m);
    $status = isset($m[1]) ? (int) $m[1] : 500;
    $json = $raw !== false ? json_decode($raw, true) : null;

    return ['status' => $status, 'json' => $json, 'raw' => (string) $raw];
}

function assert_true(bool $cond, string $msg): void
{
    if (!$cond) {
        throw new RuntimeException($msg);
    }
}

function run_test(string $name, callable $fn): void
{
    global $passed, $failed;
    try {
        reset_db();
        $fn();
        $passed++;
        echo "[PASS] {$name}\n";
    } catch (Throwable $e) {
        $failed++;
        echo "[FAIL] {$name}: {$e->getMessage()}\n";
    }
}

$U1 = ['X-User-Id' => '1']; // 王大明 (CUSTODIAN)
$U2 = ['X-User-Id' => '2']; // 林小美 (CUSTODIAN + EQUIPMENT_MANAGER)
$U3 = ['X-User-Id' => '3']; // 陳管理 (僅 SCRAP_HANDLER)

// ============================================================================
// 既有 9 項核心測試
// ============================================================================
run_test('GET /api/health -> 200', function (): void {
    $r = http_req('GET', '/api/health');
    assert_true($r['status'] === 200 && ($r['json']['status'] ?? '') === 'ok', "unexpected: {$r['raw']}");
});

run_test('Auth 401 (missing/invalid/nonexistent) & 403 (non-custodian)', function () use ($U2, $U3): void {
    assert_true(http_req('GET', '/api/equipment')['status'] === 401, 'missing header should be 401');
    assert_true(http_req('GET', '/api/equipment', ['X-User-Id' => 'abc'])['status'] === 401, 'non-int should be 401');
    assert_true(http_req('GET', '/api/equipment', ['X-User-Id' => '9999'])['status'] === 401, 'unknown user should be 401');
    assert_true(http_req('GET', '/api/equipment', $U3)['status'] === 403, 'non-custodian should be 403');
    assert_true(http_req('GET', '/api/units', $U3)['status'] === 403, 'non-custodian /units should be 403');
    assert_true(http_req('GET', '/api/custodians', $U3)['status'] === 403, 'non-custodian /custodians should be 403');
    assert_true(http_req('GET', '/api/equipment', $U2)['status'] === 200, 'dual-role user 2 should be 200');
});

run_test('GET /api/units & GET /api/custodians (excludes user 3)', function () use ($U1): void {
    $u = http_req('GET', '/api/units', $U1);
    assert_true($u['status'] === 200 && count($u['json']) >= 3, "units failed: {$u['raw']}");
    $c = http_req('GET', '/api/custodians', $U1);
    assert_true($c['status'] === 200, "custodians failed: {$c['raw']}");
    $ids = array_column($c['json'], 'user_id');
    assert_true(in_array(1, $ids, true) && in_array(2, $ids, true) && !in_array(3, $ids, true), 'user 3 must be excluded');
});

run_test('POST /api/equipment -> 201, duplicate 409, invalid 422', function () use ($U1): void {
    $payload = [
        'property_id' => 'TEST-EQ-001',
        'equipment_name' => '測試示波器',
        'spec_model' => 'Tektronix TBS1052C',
        'purchase_date' => '2025-05-01',
        'useful_life_years' => 5,
        'purchase_amount' => 35000,
        'funding_source' => '校務基金',
        'location' => '工學院 405 實驗室',
        'unit_id' => 1,
    ];
    $r1 = http_req('POST', '/api/equipment', $U1, $payload);
    assert_true($r1['status'] === 201, "create failed: {$r1['status']} {$r1['raw']}");
    assert_true($r1['json']['status'] === '使用中' && $r1['json']['custodian_id'] === 1, 'status/custodian mismatch');
    assert_true($r1['json']['expiry_date'] === '2030-05-01', 'expiry_date mismatch');

    assert_true(http_req('POST', '/api/equipment', $U1, $payload)['status'] === 409, 'duplicate should be 409');

    $bad = $payload;
    $bad['property_id'] = 'TEST-EQ-BAD';
    $bad['useful_life_years'] = 0;
    assert_true(http_req('POST', '/api/equipment', $U1, $bad)['status'] === 422, 'life=0 should be 422');
});

run_test('GET /api/equipment isolation, filters & leap-year expiry', function () use ($U1, $U2): void {
    $r1 = http_req('GET', '/api/equipment', $U1);
    assert_true($r1['status'] === 200 && count($r1['json']) === 3, "user 1 should see 3 items: {$r1['raw']}");

    $r2 = http_req('GET', '/api/equipment?property_id=NUK-109-0005', $U2);
    assert_true($r2['status'] === 200 && count($r2['json']) === 1, "user 2 leap item missing: {$r2['raw']}");
    assert_true($r2['json'][0]['expiry_date'] === '2025-02-28' && $r2['json'][0]['is_expired'] === true, 'leap year expiry mismatch');

    $r3 = http_req('GET', '/api/equipment?is_expired=false', $U1);
    assert_true($r3['status'] === 200 && count($r3['json']) === 1 && $r3['json'][0]['property_id'] === 'NUK-112-0001', 'is_expired=false filter failed');
});

run_test('GET /api/equipment/{id} ownership 403 & not found 404', function () use ($U1): void {
    assert_true(http_req('GET', '/api/equipment/NUK-112-0001', $U1)['status'] === 200, 'own item should be 200');
    assert_true(http_req('GET', '/api/equipment/NUK-113-0004', $U1)['status'] === 403, 'other custodian item should be 403');
    assert_true(http_req('GET', '/api/equipment/NO-SUCH-ID', $U1)['status'] === 404, 'missing item should be 404');
});

run_test('PATCH /api/equipment/{id}: forbid status(422), scrapping(409), noop, multi-log & rollback', function () use ($U1, $U2): void {
    assert_true(http_req('PATCH', '/api/equipment/NUK-112-0001', $U1, ['status' => '報廢申請中'])['status'] === 422, 'status patch must be 422');
    assert_true(http_req('PATCH', '/api/equipment/NUK-107-0003', $U1, ['location' => '新位置'])['status'] === 409, 'scrapping item patch must be 409');

    $beforeLogs = http_req('GET', '/api/equipment/NUK-112-0001/change-logs', $U1)['json'];
    assert_true(http_req('PATCH', '/api/equipment/NUK-112-0001', $U1, ['location' => '工學院 402 實驗室'])['status'] === 200, 'noop patch should be 200');
    $afterNoopLogs = http_req('GET', '/api/equipment/NUK-112-0001/change-logs', $U1)['json'];
    assert_true(count($beforeLogs) === count($afterNoopLogs), 'noop must not insert change log');

    assert_true(http_req('PATCH', '/api/equipment/NUK-112-0001', $U1, ['location' => '不應生效', 'custodian_id' => 3])['status'] === 422, 'invalid custodian should be 422');
    assert_true(http_req('GET', '/api/equipment/NUK-112-0001', $U1)['json']['location'] === '工學院 402 實驗室', 'location should have rolled back');

    $ok = http_req('PATCH', '/api/equipment/NUK-112-0001', $U1, [
        'location' => '工學院 501 新實驗室',
        'custodian_id' => 2,
        'equipment_name' => '高效能運算工作站 Pro',
    ]);
    assert_true($ok['status'] === 200 && $ok['json']['custodian_id'] === 2, "multi patch failed: {$ok['raw']}");
    assert_true(http_req('GET', '/api/equipment/NUK-112-0001', $U1)['status'] === 403, 'old owner should get 403');
    $logs = http_req('GET', '/api/equipment/NUK-112-0001/change-logs', $U2)['json'];
    assert_true(count($logs) === count($beforeLogs) + 3, 'should have 3 new change log rows');
});

run_test('Maintenance GET/POST/PATCH rules (409 scrapping, 422 dates, 404 cross-equipment)', function () use ($U1): void {
    assert_true(http_req('GET', '/api/equipment/NUK-107-0003/maintenance', $U1)['status'] === 200, 'scrapping GET maintenance should be 200');
    assert_true(http_req('POST', '/api/equipment/NUK-107-0003/maintenance', $U1, ['repair_date' => '2026-12-01', 'fault_reason' => '測試'])['status'] === 409, 'scrapping POST should be 409');
    assert_true(http_req('PATCH', '/api/equipment/NUK-107-0003/maintenance/4', $U1, ['repair_content' => '測試'])['status'] === 409, 'scrapping PATCH should be 409');

    assert_true(http_req('POST', '/api/equipment/NUK-112-0001/maintenance', $U1, ['repair_date' => '2026-12-10', 'fault_reason' => '電源異常', 'repair_status' => '已完成'])['status'] === 422, 'completed without completion_date should be 422');
    assert_true(http_req('POST', '/api/equipment/NUK-112-0001/maintenance', $U1, ['repair_date' => '2026-12-10', 'fault_reason' => '電源異常', 'repair_status' => '已完成', 'completion_date' => '2026-12-01'])['status'] === 422, 'completion_date < repair_date should be 422');

    $created = http_req('POST', '/api/equipment/NUK-112-0001/maintenance', $U1, ['repair_date' => '2026-12-10', 'fault_reason' => '記憶體故障']);
    assert_true($created['status'] === 201 && $created['json']['repair_status'] === '待維修', "create maint failed: {$created['raw']}");
    $rid = $created['json']['repair_id'];

    $updated = http_req('PATCH', "/api/equipment/NUK-112-0001/maintenance/{$rid}", $U1, ['repair_status' => '已完成', 'completion_date' => '2026-12-12', 'repair_content' => '已更換 ECC 記憶體']);
    assert_true($updated['status'] === 200 && $updated['json']['repair_status'] === '已完成', "patch maint failed: {$updated['raw']}");
    assert_true(http_req('PATCH', "/api/equipment/NUK-108-0002/maintenance/{$rid}", $U1, ['repair_content' => '跨設備'])['status'] === 404, 'cross-equipment repair_id should be 404');
});

run_test('Compatibility: trg_equipment_bu allows sp_review_scrap(FALSE) to restore status', function () use ($U1): void {
    $created = http_req('POST', '/api/equipment', $U1, [
        'property_id' => 'TEST-SCRAP-COMPAT',
        'equipment_name' => '相容性測試設備',
        'purchase_date' => '2024-01-01',
        'useful_life_years' => 5,
        'purchase_amount' => 10000,
        'funding_source' => '校務基金',
        'location' => '測試室',
        'unit_id' => 1,
    ]);
    assert_true($created['status'] === 201, 'setup equipment failed');

    $pdo = get_pdo();
    $pdo->exec("CALL sp_apply_scrap(1, 'TEST-SCRAP-COMPAT', '測試相容性', @app_id)");
    $appId = (int) $pdo->query("SELECT @app_id")->fetchColumn();
    assert_true($appId > 0, 'sp_apply_scrap failed');
    $pdo->exec("CALL sp_review_scrap(3, {$appId}, FALSE, '退回恢復使用中')");
    $detail = http_req('GET', '/api/equipment/TEST-SCRAP-COMPAT', $U1);
    assert_true($detail['status'] === 200 && $detail['json']['status'] === '使用中', 'status should be restored to 使用中');
});

// ============================================================================
// 新增測試：Token 登入、人員/單位管理、個人資料、Dashboard、抽查、報廢、公告、前端首頁
// ============================================================================
run_test('Auth Login (200/401), Bearer /api/auth/me (200) & Logout revokes token (401)', function (): void {
    assert_true(http_req('POST', '/api/auth/login', [], ['account' => 'manager_lin', 'password' => 'WrongPwd!'])['status'] === 401, 'wrong pwd should be 401');

    $login = http_req('POST', '/api/auth/login', [], ['account' => 'manager_lin', 'password' => 'Passw0rd!']);
    assert_true($login['status'] === 200 && !empty($login['json']['token']), "login failed: {$login['raw']}");
    $bearer = ['Authorization' => 'Bearer ' . $login['json']['token']];

    $me = http_req('GET', '/api/auth/me', $bearer);
    assert_true($me['status'] === 200 && $me['json']['account'] === 'manager_lin' && $me['json']['is_manager'] === true, "Bearer /me failed: {$me['raw']}");

    assert_true(http_req('POST', '/api/auth/logout', $bearer)['status'] === 200, 'logout should be 200');
    assert_true(http_req('GET', '/api/auth/me', $bearer)['status'] === 401, 'revoked token should be 401');
});

run_test('Admin user CRUD, deactivate, reset password & self-deactivate 422', function () use ($U1, $U2): void {
    assert_true(http_req('GET', '/api/admin/users', $U1)['status'] === 403, 'non-manager should get 403');
    assert_true(http_req('PATCH', '/api/admin/users/2', $U2, ['is_active' => false])['status'] === 422, 'self-deactivate must be 422');

    $created = http_req('POST', '/api/admin/users', $U2, [
        'name' => '測試新人',
        'job_title' => '助理',
        'phone' => '07-1234567',
        'email' => 'newbie@nuk.edu.tw',
        'account' => 'test_newbie',
        'password' => 'Newbie123!',
        'unit_id' => 1,
        'roles' => ['custodian' => ['person_type' => '職員']],
    ]);
    assert_true($created['status'] === 201 && $created['json']['is_custodian'] === true, "create user failed: {$created['raw']}");
    $uid = $created['json']['user_id'];

    $login = http_req('POST', '/api/auth/login', [], ['account' => 'test_newbie', 'password' => 'Newbie123!']);
    assert_true($login['status'] === 200, 'new user login failed');
    $bearer = ['Authorization' => 'Bearer ' . $login['json']['token']];
    assert_true(http_req('GET', '/api/equipment', $bearer)['status'] === 200, 'new custodian should access /api/equipment');

    // 停用帳號 -> 舊 Token 401、再登入 403
    assert_true(http_req('PATCH', "/api/admin/users/{$uid}", $U2, ['is_active' => false])['status'] === 200, 'deactivate failed');
    assert_true(http_req('GET', '/api/auth/me', $bearer)['status'] === 401, 'deactivated token must be 401');
    assert_true(http_req('POST', '/api/auth/login', [], ['account' => 'test_newbie', 'password' => 'Newbie123!'])['status'] === 403, 'deactivated login must be 403');

    // 重新啟用並重設密碼
    assert_true(http_req('PATCH', "/api/admin/users/{$uid}", $U2, ['is_active' => true])['status'] === 200, 'reactivate failed');
    assert_true(http_req('POST', "/api/admin/users/{$uid}/reset-password", $U2, ['new_password' => 'ResetPwd99!'])['status'] === 200, 'reset pwd failed');
    assert_true(http_req('POST', '/api/auth/login', [], ['account' => 'test_newbie', 'password' => 'ResetPwd99!'])['status'] === 200, 'login with reset pwd failed');
});

run_test('Profile PATCH /api/me & POST /api/me/password', function () use ($U2): void {
    $created = http_req('POST', '/api/admin/users', $U2, [
        'name' => '測試改密碼',
        'account' => 'test_profile_u',
        'password' => 'OldPass123!',
        'unit_id' => 1,
        'roles' => ['custodian' => ['person_type' => '教師']],
    ]);
    assert_true($created['status'] === 201, 'create profile test user failed');
    $login = http_req('POST', '/api/auth/login', [], ['account' => 'test_profile_u', 'password' => 'OldPass123!']);
    $bearer = ['Authorization' => 'Bearer ' . $login['json']['token']];

    $upd = http_req('PATCH', '/api/me', $bearer, ['phone' => '0912345678', 'email' => 'me@nuk.edu.tw']);
    assert_true($upd['status'] === 200 && $upd['json']['phone'] === '0912345678', 'patch /api/me failed');

    assert_true(http_req('POST', '/api/me/password', $bearer, ['old_password' => 'WrongOld!', 'new_password' => 'NewPass123!'])['status'] === 401, 'wrong old pwd should be 401');
    assert_true(http_req('POST', '/api/me/password', $bearer, ['old_password' => 'OldPass123!', 'new_password' => 'NewPass123!'])['status'] === 200, 'change pwd failed');
    assert_true(http_req('POST', '/api/auth/login', [], ['account' => 'test_profile_u', 'password' => 'NewPass123!'])['status'] === 200, 'login new pwd failed');
});

run_test('Admin Units POST & PATCH', function () use ($U2): void {
    $c = http_req('POST', '/api/admin/units', $U2, ['unit_name' => 'TEST-電機系', 'unit_type' => '教學單位']);
    assert_true($c['status'] === 201 && $c['json']['unit_id'] > 0, "create unit failed: {$c['raw']}");
    $id = $c['json']['unit_id'];
    $u = http_req('PATCH', "/api/admin/units/{$id}", $U2, ['unit_name' => 'TEST-電機工程學系', 'unit_type' => '研究單位']);
    assert_true($u['status'] === 200 && $u['json']['unit_type'] === '研究單位', "update unit failed: {$u['raw']}");
});

run_test('Dashboard role-scoped stats (user 3 handler only)', function () use ($U2, $U3): void {
    $d3 = http_req('GET', '/api/dashboard', $U3);
    assert_true($d3['status'] === 200, "dashboard u3 failed: {$d3['raw']}");
    assert_true($d3['json']['stats']['my_equipment_count'] === null, 'u3 custodian stats must be null');
    assert_true($d3['json']['stats']['scrap_pending_review'] !== null, 'u3 handler stats must be non-null');

    $d2 = http_req('GET', '/api/dashboard', $U2);
    assert_true($d2['status'] === 200 && $d2['json']['stats']['total_users'] >= 3, 'u2 manager stats missing');
});

run_test('Inspection full flow via API on TEST equipment', function () use ($U1, $U2): void {
    $today = date('Y-m-d');
    $nextMonth = date('Y-m-d', strtotime('+30 days'));
    assert_true(http_req('POST', '/api/equipment', $U1, [
        'property_id' => 'TEST-INSP-EQ',
        'equipment_name' => '抽查測試儀器',
        'purchase_date' => '2024-01-01',
        'useful_life_years' => 5,
        'purchase_amount' => 20000,
        'funding_source' => '校務基金',
        'location' => '實驗室 A',
        'unit_id' => 1,
    ])['status'] === 201, 'setup insp eq failed');

    $t = http_req('POST', '/api/inspection/tasks', $U2, [
        'academic_year' => 'TEST-115',
        'description' => '自動化抽查測試',
        'start_date' => $today,
        'end_date' => $nextMonth,
    ]);
    assert_true($t['status'] === 201 && $t['json']['task_id'] > 0, "create task failed: {$t['raw']}");
    $tid = $t['json']['task_id'];

    assert_true(http_req('POST', "/api/inspection/tasks/{$tid}/targets", $U2, ['property_ids' => ['TEST-INSP-EQ']])['status'] === 201, 'add targets failed');
    $notified = http_req('POST', "/api/inspection/tasks/{$tid}/notify", $U2);
    assert_true($notified['status'] === 200 && count($notified['json']) === 1, 'notify failed');
    $aid = $notified['json'][0]['audit_id'];

    assert_true(http_req('POST', "/api/inspection/audits/{$aid}/result", $U2, [
        'audit_date' => $today,
        'defects' => [['type' => '標籤缺漏', 'description' => '標籤脫落', 'deadline' => $nextMonth]],
        'remarks' => '測試有缺失',
    ])['status'] === 200, 'record result failed');

    assert_true(http_req('POST', "/api/inspection/defects/{$aid}/1/report", $U1, ['description' => '已補貼標籤'])['status'] === 200, 'report improvement failed');
    assert_true(http_req('POST', "/api/inspection/defects/{$aid}/1/recheck", $U2, ['passed' => true, 'comment' => '合格'])['status'] === 200, 'recheck failed');
    assert_true(http_req('POST', "/api/inspection/audits/{$aid}/close", $U2)['status'] === 200, 'close audit failed');

    $res = http_req('GET', '/api/inspection/results?scope=mine', $U1);
    assert_true($res['status'] === 200 && count($res['json']['audits']) >= 1 && count($res['json']['defects']) >= 1, 'U1 should see own inspection results');
    // U2 (manager_lin, 雙重身分) 帶 scope=mine 時不可看到 U1 的 TEST-INSP-EQ
    $resU2Mine = http_req('GET', '/api/inspection/results?scope=mine', $U2);
    $u2Pids = array_column($resU2Mine['json']['audits'], 'property_id');
    assert_true(!in_array('TEST-INSP-EQ', $u2Pids, true), 'U2 scope=mine must not see U1 equipment');
    $resU2All = http_req('GET', '/api/inspection/results', $U2);
    $u2AllPids = array_column($resU2All['json']['audits'], 'property_id');
    assert_true(in_array('TEST-INSP-EQ', $u2AllPids, true), 'U2 manager overview should still see all');
});

run_test('Scrap full flow via API on TEST equipment (reject + approve/notify/complete)', function () use ($U1, $U3): void {
    assert_true(http_req('POST', '/api/equipment', $U1, [
        'property_id' => 'TEST-SCRAP-API',
        'equipment_name' => '報廢測試主機',
        'purchase_date' => '2018-01-01',
        'useful_life_years' => 5,
        'purchase_amount' => 30000,
        'funding_source' => '校務基金',
        'location' => '機房',
        'unit_id' => 1,
    ])['status'] === 201, 'setup scrap eq failed');

    // 先申請再不核可
    $a1 = http_req('POST', '/api/scrap', $U1, ['property_id' => 'TEST-SCRAP-API', 'reason' => '第一次申請']);
    assert_true($a1['status'] === 201, 'apply scrap 1 failed');
    assert_true(http_req('POST', "/api/scrap/{$a1['json']['application_id']}/review", $U3, ['approved' => false, 'comment' => '退回'])['status'] === 200, 'reject failed');

    // 再次申請 -> 核可 -> 通知 -> 完成報廢
    $a2 = http_req('POST', '/api/scrap', $U1, ['property_id' => 'TEST-SCRAP-API', 'reason' => '第二次申請']);
    assert_true($a2['status'] === 201, 'apply scrap 2 failed');
    $id2 = $a2['json']['application_id'];
    assert_true(http_req('POST', "/api/scrap/{$id2}/review", $U3, ['approved' => true, 'comment' => '同意'])['status'] === 200, 'approve failed');
    $not = http_req('POST', "/api/scrap/{$id2}/notify", $U3);
    assert_true($not['status'] === 200 && ($not['json']['email'] ?? '') === 'wang@nuk.edu.tw', "scrap notify failed: {$not['raw']}");
    assert_true(http_req('POST', "/api/scrap/{$id2}/complete", $U3)['status'] === 200, 'complete scrap failed');
    assert_true(http_req('GET', '/api/equipment/TEST-SCRAP-API', $U1)['status'] === 404, 'completed scrap equipment should be deleted');
});

run_test('Announcements create (user 2), list effective (user 1), edit by user 3 -> 403', function () use ($U1, $U2, $U3): void {
    $today = date('Y-m-d');
    $nextWeek = date('Y-m-d', strtotime('+7 days'));
    $c = http_req('POST', '/api/announcements', $U2, [
        'announcement_type' => '抽查時程',
        'title' => 'TEST-年度抽查公告',
        'content' => '請各單位配合抽查',
        'effective_date' => $today,
        'expiry_date' => $nextWeek,
    ]);
    assert_true($c['status'] === 201, "create announcement failed: {$c['raw']}");
    $aid = $c['json']['announcement_id'];

    $list = http_req('GET', '/api/announcements', $U1);
    assert_true($list['status'] === 200 && count($list['json']) >= 1, 'user 1 should see effective announcement');
    assert_true(http_req('PATCH', "/api/announcements/{$aid}", $U3, ['title' => 'TEST-竄改'])['status'] === 403, 'non-publisher edit must be 403');
    assert_true(http_req('DELETE', "/api/announcements/{$aid}", $U2)['status'] === 200, 'publisher delete failed');
});

run_test('GET / returns 200 HTML shell', function (): void {
    $r = http_req('GET', '/');
    assert_true($r['status'] === 200 && str_contains($r['raw'], '<!DOCTYPE html'), "root HTML failed: status={$r['status']}");
});

reset_db();

echo "\n========================================\n";
echo "RESULT: {$passed} passed, {$failed} failed\n";
echo "========================================\n";
exit($failed > 0 ? 1 : 0);
