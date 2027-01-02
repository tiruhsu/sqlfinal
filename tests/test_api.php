<?php
declare(strict_types=1);

/**
 * 高雄大學設備管理系統 — PHP PDO API 與 MySQL Stored Procedure 自動化測試腳本
 * 執行方式：docker exec php-web php /var/www/html/tests/test_api.php
 */

require_once __DIR__ . '/../src/db.php';

$BASE_URL = getenv('TEST_BASE_URL') ?: 'http://127.0.0.1:80';
$passed = 0;
$failed = 0;

function reset_db(): void
{
    $pdo = get_pdo();
    $pdo->exec("DELETE FROM `EQUIPMENT_MAINTENANCE` WHERE `property_id` LIKE 'TEST-%'");
    $pdo->exec("DELETE FROM `EQUIPMENT_CHANGE_LOG` WHERE `property_id` LIKE 'TEST-%'");
    $pdo->exec("DELETE FROM `EQUIPMENT` WHERE `property_id` LIKE 'TEST-%'");
    $seedSql = file_get_contents(__DIR__ . '/../seed_dev.sql');
    if ($seedSql === false) {
        throw new RuntimeException('無法讀取 seed_dev.sql');
    }
    // 使用獨立連線（啟用多語句）重灌 seed_dev.sql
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

    $r2 = http_req('POST', '/api/equipment', $U1, $payload);
    assert_true($r2['status'] === 409, "duplicate should be 409, got {$r2['status']}");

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

    // No-op should not add change logs
    $beforeLogs = http_req('GET', '/api/equipment/NUK-112-0001/change-logs', $U1)['json'];
    $noop = http_req('PATCH', '/api/equipment/NUK-112-0001', $U1, ['location' => '工學院 402 實驗室']);
    assert_true($noop['status'] === 200, 'noop patch should be 200');
    $afterNoopLogs = http_req('GET', '/api/equipment/NUK-112-0001/change-logs', $U1)['json'];
    assert_true(count($beforeLogs) === count($afterNoopLogs), 'noop must not insert change log');

    // Invalid custodian should rollback atomically
    $badTransfer = http_req('PATCH', '/api/equipment/NUK-112-0001', $U1, ['location' => '不應生效', 'custodian_id' => 3]);
    assert_true($badTransfer['status'] === 422, "invalid custodian should be 422, got {$badTransfer['status']}");
    $check = http_req('GET', '/api/equipment/NUK-112-0001', $U1)['json'];
    assert_true($check['location'] === '工學院 402 實驗室', 'location should have rolled back');

    // Multi-category patch + custodian transfer to user 2
    $ok = http_req('PATCH', '/api/equipment/NUK-112-0001', $U1, [
        'location' => '工學院 501 新實驗室',
        'custodian_id' => 2,
        'equipment_name' => '高效能運算工作站 Pro',
    ]);
    assert_true($ok['status'] === 200 && $ok['json']['custodian_id'] === 2, "multi patch failed: {$ok['raw']}");

    // Old owner loses access (403); new owner sees all 3 new logs
    assert_true(http_req('GET', '/api/equipment/NUK-112-0001', $U1)['status'] === 403, 'old owner should get 403');
    $logs = http_req('GET', '/api/equipment/NUK-112-0001/change-logs', $U2)['json'];
    assert_true(count($logs) === count($beforeLogs) + 3, 'should have 3 new change log rows');
    assert_true($logs[0]['change_type'] === '其他資料修正', 'latest log should be 其他資料修正');
    assert_true($logs[1]['change_type'] === '保管人變更', 'second latest should be 保管人變更');
    assert_true($logs[2]['change_type'] === '存放位置變更', 'third latest should be 存放位置變更');
});

run_test('Maintenance GET/POST/PATCH rules (409 scrapping, 422 dates, 404 cross-equipment)', function () use ($U1): void {
    // Scrapping equipment allows GET (200) but forbids POST/PATCH (409)
    assert_true(http_req('GET', '/api/equipment/NUK-107-0003/maintenance', $U1)['status'] === 200, 'scrapping GET maintenance should be 200');
    assert_true(http_req('POST', '/api/equipment/NUK-107-0003/maintenance', $U1, [
        'repair_date' => '2026-12-01',
        'fault_reason' => '測試',
    ])['status'] === 409, 'scrapping POST maintenance should be 409');
    assert_true(http_req('PATCH', '/api/equipment/NUK-107-0003/maintenance/4', $U1, [
        'repair_content' => '測試',
    ])['status'] === 409, 'scrapping PATCH maintenance should be 409');

    // Invalid date / status rules -> 422
    assert_true(http_req('POST', '/api/equipment/NUK-112-0001/maintenance', $U1, [
        'repair_date' => '2026-12-10',
        'fault_reason' => '電源異常',
        'repair_status' => '已完成',
    ])['status'] === 422, 'completed without completion_date should be 422');
    assert_true(http_req('POST', '/api/equipment/NUK-112-0001/maintenance', $U1, [
        'repair_date' => '2026-12-10',
        'fault_reason' => '電源異常',
        'repair_status' => '已完成',
        'completion_date' => '2026-12-01',
    ])['status'] === 422, 'completion_date < repair_date should be 422');

    // Valid POST -> 201 and PATCH -> 200
    $created = http_req('POST', '/api/equipment/NUK-112-0001/maintenance', $U1, [
        'repair_date' => '2026-12-10',
        'fault_reason' => '記憶體故障',
    ]);
    assert_true($created['status'] === 201 && $created['json']['repair_status'] === '待維修', "create maint failed: {$created['raw']}");
    $rid = $created['json']['repair_id'];

    $updated = http_req('PATCH', "/api/equipment/NUK-112-0001/maintenance/{$rid}", $U1, [
        'repair_status' => '已完成',
        'completion_date' => '2026-12-12',
        'repair_content' => '已更換 ECC 記憶體',
    ]);
    assert_true($updated['status'] === 200 && $updated['json']['repair_status'] === '已完成', "patch maint failed: {$updated['raw']}");

    // Cross-equipment repair_id -> 404
    assert_true(http_req('PATCH', "/api/equipment/NUK-108-0002/maintenance/{$rid}", $U1, [
        'repair_content' => '跨設備',
    ])['status'] === 404, 'cross-equipment repair_id should be 404');
});

run_test('Compatibility: trg_equipment_bu allows sp_review_scrap(FALSE) to restore status', function () use ($U1): void {
    // Create a temp equipment, apply scrap via PR #4 SP, then reject -> must restore to 使用中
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

// Restore clean seed state
reset_db();

echo "\n========================================\n";
echo "RESULT: {$passed} passed, {$failed} failed\n";
echo "========================================\n";
exit($failed > 0 ? 1 : 0);
