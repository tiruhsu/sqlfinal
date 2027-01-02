<?php
declare(strict_types=1);

require_once __DIR__ . '/../src/db.php';
require_once __DIR__ . '/../src/response.php';
require_once __DIR__ . '/../src/auth.php';

// -----------------------------------------------------------------------------
// CORS 設定
// -----------------------------------------------------------------------------
$corsOriginsRaw = getenv('CORS_ORIGINS') ?: '*';
$corsOrigins = array_values(array_filter(array_map('trim', explode(',', $corsOriginsRaw))));
$allowAll = in_array('*', $corsOrigins, true);
$requestOrigin = $_SERVER['HTTP_ORIGIN'] ?? '';

if ($allowAll) {
    header('Access-Control-Allow-Origin: *');
} elseif ($requestOrigin !== '' && in_array($requestOrigin, $corsOrigins, true)) {
    header('Access-Control-Allow-Origin: ' . $requestOrigin);
    header('Access-Control-Allow-Credentials: true');
    header('Vary: Origin');
}
header('Access-Control-Allow-Methods: GET, POST, PATCH, DELETE, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, X-User-Id, Authorization');

$method = strtoupper($_SERVER['REQUEST_METHOD'] ?? 'GET');
if ($method === 'OPTIONS') {
    http_response_code(204);
    exit;
}

$path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH) ?: '/';
$path = rtrim($path, '/') ?: '/';

/**
 * @return array<string, mixed>
 */
function read_json_object(): array
{
    $raw = file_get_contents('php://input');
    if ($raw === false || trim($raw) === '') {
        json_error('請求內容不可為空，須為 JSON 物件', 422);
    }
    $decoded = json_decode($raw, true);
    if (json_last_error() !== JSON_ERROR_NONE || !is_array($decoded) || array_is_list($decoded)) {
        json_error('請求內容必須為合法 JSON 物件', 422);
    }
    return $decoded;
}

function is_valid_date(?string $value): bool
{
    if ($value === null) {
        return false;
    }
    $dt = DateTimeImmutable::createFromFormat('!Y-m-d', $value);
    return $dt !== false && $dt->format('Y-m-d') === $value;
}

// -----------------------------------------------------------------------------
// 1. 健康檢查（免驗證）
// -----------------------------------------------------------------------------
if ($method === 'GET' && $path === '/api/health') {
    try {
        $pdo = get_pdo();
        $pdo->query('SELECT 1')->fetchColumn();
        json_response(['status' => 'ok', 'database' => 'connected'], 200);
    } catch (Throwable $e) {
        json_error('資料庫連線失敗：' . $e->getMessage(), 503);
    }
}

// -----------------------------------------------------------------------------
// 2. API 路由（透過 PDO CALL MySQL Stored Procedures）
// -----------------------------------------------------------------------------
try {
    $pdo = get_pdo();

    // =========================================================================
    // Auth（Token 登入 / 登出 / 取得本人身分）
    // =========================================================================
    if ($method === 'POST' && $path === '/api/auth/login') {
        $body = read_json_object();
        $account = isset($body['account']) && is_string($body['account']) ? trim($body['account']) : '';
        $password = isset($body['password']) && is_string($body['password']) ? $body['password'] : '';
        if ($account === '' || $password === '') {
            json_error('請輸入帳號與密碼', 422);
        }

        $rows = call_sp($pdo, 'CALL sp_get_login_user(?)', [$account]);
        if (empty($rows) || !password_verify($password, (string) $rows[0]['password_hash'])) {
            json_error('帳號或密碼錯誤', 401);
        }
        if ((int) $rows[0]['is_active'] !== 1) {
            json_error('帳號已停用', 403);
        }

        $userId = (int) $rows[0]['user_id'];
        $token = bin2hex(random_bytes(32));
        $tokenHash = hash('sha256', $token);
        $expRows = call_sp($pdo, 'CALL sp_create_auth_token(?, ?, ?)', [$userId, $tokenHash, 8]);
        $profileRows = call_sp($pdo, 'CALL sp_get_user_profile(?)', [$userId]);

        json_response([
            'token' => $token,
            'expires_at' => (string) $expRows[0]['expires_at'],
            'user' => format_user_row($profileRows[0]),
        ], 200);
    }

    if ($method === 'POST' && $path === '/api/auth/logout') {
        $token = get_bearer_token();
        if ($token !== null) {
            call_sp($pdo, 'CALL sp_revoke_auth_token(?)', [hash('sha256', $token)]);
        }
        json_response(['ok' => true], 200);
    }

    if ($method === 'GET' && $path === '/api/auth/me') {
        $user = require_authenticated_user($pdo);
        json_response($user, 200);
    }

    // =========================================================================
    // Me（個人資料與修改密碼）
    // =========================================================================
    if ($method === 'PATCH' && $path === '/api/me') {
        $user = require_authenticated_user($pdo);
        $body = read_json_object();
        $phone = array_key_exists('phone', $body) ? ($body['phone'] !== null ? (string) $body['phone'] : null) : $user['phone'];
        $email = array_key_exists('email', $body) ? ($body['email'] !== null ? (string) $body['email'] : null) : $user['email'];
        $rows = call_sp($pdo, 'CALL sp_update_my_profile(?, ?, ?)', [(int) $user['user_id'], $phone, $email]);
        json_response(format_user_row($rows[0]), 200);
    }

    if ($method === 'POST' && $path === '/api/me/password') {
        $user = require_authenticated_user($pdo);
        $body = read_json_object();
        $oldPwd = isset($body['old_password']) && is_string($body['old_password']) ? $body['old_password'] : '';
        $newPwd = isset($body['new_password']) && is_string($body['new_password']) ? $body['new_password'] : '';
        if (strlen($newPwd) < 8) {
            json_error('新密碼長度至少須 8 個字元', 422);
        }
        $hashRows = call_sp($pdo, 'CALL sp_get_password_hash(?)', [(int) $user['user_id']]);
        if (empty($hashRows) || !password_verify($oldPwd, (string) $hashRows[0]['password_hash'])) {
            json_error('原密碼錯誤', 401);
        }
        $newHash = password_hash($newPwd, PASSWORD_BCRYPT);
        call_sp($pdo, 'CALL sp_change_my_password(?, ?)', [(int) $user['user_id'], $newHash]);
        json_response(['ok' => true], 200);
    }

    // =========================================================================
    // Admin（設備管理人員：人員管理與單位管理）
    // =========================================================================
    if ($method === 'GET' && $path === '/api/admin/users') {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $rows = call_sp($pdo, 'CALL sp_admin_list_users(?)', [(int) $user['user_id']]);
        json_response(array_map('format_user_row', $rows), 200);
    }

    if ($method === 'POST' && $path === '/api/admin/users') {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $body = read_json_object();

        $password = isset($body['password']) && is_string($body['password']) ? $body['password'] : '';
        if (strlen($password) < 8) {
            json_error('密碼長度至少須 8 個字元', 422);
        }
        if (!isset($body['unit_id']) || !is_int($body['unit_id'])) {
            json_error('unit_id 須為正整數', 422);
        }
        if (!isset($body['roles']) || !is_array($body['roles']) || array_is_list($body['roles'])) {
            json_error('roles 須為 JSON 物件', 422);
        }

        $passwordHash = password_hash($password, PASSWORD_BCRYPT);
        $rolesJson = json_encode($body['roles'], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);

        $rows = call_sp(
            $pdo,
            'CALL sp_admin_create_user(?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
                (int) $user['user_id'],
                isset($body['name']) ? (string) $body['name'] : '',
                array_key_exists('job_title', $body) && $body['job_title'] !== null ? (string) $body['job_title'] : null,
                array_key_exists('phone', $body) && $body['phone'] !== null ? (string) $body['phone'] : null,
                array_key_exists('email', $body) && $body['email'] !== null ? (string) $body['email'] : null,
                isset($body['account']) ? (string) $body['account'] : '',
                $passwordHash,
                $body['unit_id'],
                $rolesJson,
            ]
        );
        json_response(format_user_row($rows[0]), 201);
    }

    if ($method === 'POST' && preg_match('#^/api/admin/users/(\d+)/reset-password$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $targetId = (int) $m[1];
        $body = read_json_object();
        $newPwd = isset($body['new_password']) && is_string($body['new_password']) ? $body['new_password'] : '';
        if (strlen($newPwd) < 8) {
            json_error('新密碼長度至少須 8 個字元', 422);
        }
        $newHash = password_hash($newPwd, PASSWORD_BCRYPT);
        call_sp($pdo, 'CALL sp_admin_reset_password(?, ?, ?)', [(int) $user['user_id'], $targetId, $newHash]);
        json_response(['ok' => true], 200);
    }

    if ($method === 'PATCH' && preg_match('#^/api/admin/users/(\d+)$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $targetId = (int) $m[1];
        $body = read_json_object();
        $patchJson = json_encode($body, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        $rows = call_sp($pdo, 'CALL sp_admin_update_user(?, ?, ?)', [(int) $user['user_id'], $targetId, $patchJson]);
        json_response(format_user_row($rows[0]), 200);
    }

    if ($method === 'POST' && $path === '/api/admin/units') {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $body = read_json_object();
        $rows = call_sp($pdo, 'CALL sp_admin_create_unit(?, ?, ?)', [
            (int) $user['user_id'],
            isset($body['unit_name']) ? (string) $body['unit_name'] : '',
            isset($body['unit_type']) ? (string) $body['unit_type'] : '',
        ]);
        json_response(format_unit_row($rows[0]), 201);
    }

    if ($method === 'PATCH' && preg_match('#^/api/admin/units/(\d+)$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $unitId = (int) $m[1];
        $body = read_json_object();
        $rows = call_sp($pdo, 'CALL sp_admin_update_unit(?, ?, ?, ?)', [
            (int) $user['user_id'],
            $unitId,
            isset($body['unit_name']) ? (string) $body['unit_name'] : '',
            isset($body['unit_type']) ? (string) $body['unit_type'] : '',
        ]);
        json_response(format_unit_row($rows[0]), 200);
    }

    // =========================================================================
    // Dashboard（角色統計 + 圖表 + 最近異動）
    // =========================================================================
    if ($method === 'GET' && $path === '/api/dashboard') {
        $user = require_authenticated_user($pdo);
        $uid = (int) $user['user_id'];
        $statsRows = call_sp($pdo, 'CALL sp_get_dashboard(?)', [$uid]);
        $chartRows = call_sp($pdo, 'CALL sp_get_dashboard_charts(?)', [$uid]);
        $recentRows = call_sp($pdo, 'CALL sp_get_recent_activity(?, ?)', [$uid, 15]);

        $bar = [];
        $donut = [];
        foreach ($chartRows as $r) {
            $item = ['label' => (string) $r['label'], 'value' => (int) $r['value']];
            if ($r['chart'] === 'bar') {
                $bar[] = $item;
            } elseif ($r['chart'] === 'donut') {
                $donut[] = $item;
            }
        }

        json_response([
            'stats' => format_dashboard_stats($statsRows[0]),
            'charts' => ['bar' => $bar, 'donut' => $donut],
            'recent' => $recentRows,
        ], 200);
    }

    // =========================================================================
    // 參考清單（單位 / 保管人）
    // =========================================================================
    if ($method === 'GET' && $path === '/api/units') {
        $actor = require_authenticated_user($pdo);
        $rows = call_sp($pdo, 'CALL sp_get_units(?)', [(int) $actor['user_id']]);
        json_response(array_map('format_unit_row', $rows), 200);
    }

    if ($method === 'GET' && $path === '/api/custodians') {
        $actor = require_authenticated_user($pdo);
        $rows = call_sp($pdo, 'CALL sp_get_custodians(?)', [(int) $actor['user_id']]);
        json_response(array_map('format_custodian_row', $rows), 200);
    }

    // =========================================================================
    // 設備管理與維修（既有路由）
    // =========================================================================
    if ($method === 'GET' && $path === '/api/equipment') {
        $actor = require_authenticated_custodian($pdo);

        $propertyId = isset($_GET['property_id']) ? (string) $_GET['property_id'] : null;
        $equipmentName = isset($_GET['equipment_name']) ? (string) $_GET['equipment_name'] : null;

        $unitId = null;
        if (isset($_GET['unit_id']) && $_GET['unit_id'] !== '') {
            if (!ctype_digit((string) $_GET['unit_id']) || (int) $_GET['unit_id'] <= 0) {
                json_error('unit_id 須為正整數', 422);
            }
            $unitId = (int) $_GET['unit_id'];
        }

        $status = null;
        if (isset($_GET['status']) && $_GET['status'] !== '') {
            $status = (string) $_GET['status'];
            if (!in_array($status, ['使用中', '報廢申請中'], true)) {
                json_error('status 須為「使用中」或「報廢申請中」', 422);
            }
        }

        $isExpired = null;
        if (isset($_GET['is_expired']) && $_GET['is_expired'] !== '') {
            $lower = strtolower((string) $_GET['is_expired']);
            if (in_array($lower, ['true', '1'], true)) {
                $isExpired = 1;
            } elseif (in_array($lower, ['false', '0'], true)) {
                $isExpired = 0;
            } else {
                json_error('is_expired 須為 true 或 false', 422);
            }
        }

        $rows = call_sp(
            $pdo,
            'CALL sp_get_equipment_list(?, ?, ?, ?, ?, ?)',
            [(int) $actor['user_id'], $propertyId, $equipmentName, $unitId, $status, $isExpired]
        );
        json_response(array_map('format_equipment_row', $rows), 200);
    }

    if ($method === 'POST' && $path === '/api/equipment') {
        $actor = require_authenticated_custodian($pdo);
        $body = read_json_object();

        $allowed = [
            'property_id', 'equipment_name', 'spec_model', 'purchase_date',
            'useful_life_years', 'purchase_amount', 'funding_source', 'location', 'unit_id',
        ];
        foreach (array_keys($body) as $k) {
            if (!in_array($k, $allowed, true)) {
                json_error("不允許的欄位：{$k}", 422);
            }
        }

        $purchaseDate = isset($body['purchase_date']) && is_string($body['purchase_date']) ? $body['purchase_date'] : null;
        if (!is_valid_date($purchaseDate)) {
            json_error('purchase_date 須為合法 YYYY-MM-DD 日期', 422);
        }
        if (!isset($body['useful_life_years']) || !is_int($body['useful_life_years'])) {
            json_error('useful_life_years 須為正整數', 422);
        }
        if (!isset($body['purchase_amount']) || !is_numeric($body['purchase_amount'])) {
            json_error('purchase_amount 須為合法數值', 422);
        }
        if (!isset($body['unit_id']) || !is_int($body['unit_id'])) {
            json_error('unit_id 須為正整數', 422);
        }

        $rows = call_sp(
            $pdo,
            'CALL sp_create_equipment(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
                (int) $actor['user_id'],
                isset($body['property_id']) ? (string) $body['property_id'] : '',
                isset($body['equipment_name']) ? (string) $body['equipment_name'] : '',
                array_key_exists('spec_model', $body) && $body['spec_model'] !== null ? (string) $body['spec_model'] : null,
                $purchaseDate,
                $body['useful_life_years'],
                number_format((float) $body['purchase_amount'], 2, '.', ''),
                isset($body['funding_source']) ? (string) $body['funding_source'] : '',
                isset($body['location']) ? (string) $body['location'] : '',
                $body['unit_id'],
            ]
        );
        json_response(format_equipment_row($rows[0]), 201);
    }

    if ($method === 'GET' && preg_match('#^/api/equipment/([^/]+)/change-logs$#', $path, $m)) {
        $actor = require_authenticated_custodian($pdo);
        $propertyId = rawurldecode($m[1]);
        $rows = call_sp($pdo, 'CALL sp_get_equipment_change_logs(?, ?)', [(int) $actor['user_id'], $propertyId]);
        json_response(array_map('format_changelog_row', $rows), 200);
    }

    if ($method === 'GET' && preg_match('#^/api/equipment/([^/]+)/maintenance$#', $path, $m)) {
        $actor = require_authenticated_custodian($pdo);
        $propertyId = rawurldecode($m[1]);
        $rows = call_sp($pdo, 'CALL sp_get_equipment_maintenance(?, ?)', [(int) $actor['user_id'], $propertyId]);
        json_response(array_map('format_maintenance_row', $rows), 200);
    }

    if ($method === 'POST' && preg_match('#^/api/equipment/([^/]+)/maintenance$#', $path, $m)) {
        $actor = require_authenticated_custodian($pdo);
        $propertyId = rawurldecode($m[1]);
        $body = read_json_object();

        $allowed = ['repair_date', 'fault_reason', 'repair_content', 'repair_status', 'completion_date'];
        foreach (array_keys($body) as $k) {
            if (!in_array($k, $allowed, true)) {
                json_error("不允許的欄位：{$k}", 422);
            }
        }

        $repairDate = isset($body['repair_date']) && is_string($body['repair_date']) ? $body['repair_date'] : null;
        if (!is_valid_date($repairDate)) {
            json_error('repair_date 須為合法 YYYY-MM-DD 日期', 422);
        }
        $completionDate = null;
        if (array_key_exists('completion_date', $body) && $body['completion_date'] !== null) {
            if (!is_string($body['completion_date']) || !is_valid_date($body['completion_date'])) {
                json_error('completion_date 須為合法 YYYY-MM-DD 日期', 422);
            }
            $completionDate = $body['completion_date'];
        }

        $rows = call_sp(
            $pdo,
            'CALL sp_create_maintenance(?, ?, ?, ?, ?, ?, ?)',
            [
                (int) $actor['user_id'],
                $propertyId,
                $repairDate,
                isset($body['fault_reason']) ? (string) $body['fault_reason'] : '',
                array_key_exists('repair_content', $body) && $body['repair_content'] !== null ? (string) $body['repair_content'] : null,
                isset($body['repair_status']) ? (string) $body['repair_status'] : '待維修',
                $completionDate,
            ]
        );
        json_response(format_maintenance_row($rows[0]), 201);
    }

    if ($method === 'PATCH' && preg_match('#^/api/equipment/([^/]+)/maintenance/(\d+)$#', $path, $m)) {
        $actor = require_authenticated_custodian($pdo);
        $propertyId = rawurldecode($m[1]);
        $repairId = (int) $m[2];
        if ($repairId <= 0) {
            json_error('repair_id 須為正整數', 422);
        }
        $body = read_json_object();

        if (array_key_exists('repair_date', $body) && $body['repair_date'] !== null) {
            if (!is_string($body['repair_date']) || !is_valid_date($body['repair_date'])) {
                json_error('repair_date 須為合法 YYYY-MM-DD 日期', 422);
            }
        }
        if (array_key_exists('completion_date', $body) && $body['completion_date'] !== null) {
            if (!is_string($body['completion_date']) || !is_valid_date($body['completion_date'])) {
                json_error('completion_date 須為合法 YYYY-MM-DD 日期', 422);
            }
        }

        $patchJson = json_encode($body, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        $rows = call_sp(
            $pdo,
            'CALL sp_update_maintenance(?, ?, ?, ?)',
            [(int) $actor['user_id'], $propertyId, $repairId, $patchJson]
        );
        json_response(format_maintenance_row($rows[0]), 200);
    }

    if ($method === 'GET' && preg_match('#^/api/equipment/([^/]+)$#', $path, $m)) {
        $actor = require_authenticated_custodian($pdo);
        $propertyId = rawurldecode($m[1]);
        $rows = call_sp($pdo, 'CALL sp_get_equipment_detail(?, ?)', [(int) $actor['user_id'], $propertyId]);
        json_response(format_equipment_row($rows[0]), 200);
    }

    if ($method === 'PATCH' && preg_match('#^/api/equipment/([^/]+)$#', $path, $m)) {
        $actor = require_authenticated_custodian($pdo);
        $propertyId = rawurldecode($m[1]);
        $body = read_json_object();

        if (array_key_exists('purchase_date', $body) && $body['purchase_date'] !== null) {
            if (!is_string($body['purchase_date']) || !is_valid_date($body['purchase_date'])) {
                json_error('purchase_date 須為合法 YYYY-MM-DD 日期', 422);
            }
        }
        if (array_key_exists('useful_life_years', $body) && $body['useful_life_years'] !== null && !is_int($body['useful_life_years'])) {
            json_error('useful_life_years 須為正整數', 422);
        }
        if (array_key_exists('purchase_amount', $body) && $body['purchase_amount'] !== null && !is_numeric($body['purchase_amount'])) {
            json_error('purchase_amount 須為合法數值', 422);
        }
        if (array_key_exists('unit_id', $body) && $body['unit_id'] !== null && !is_int($body['unit_id'])) {
            json_error('unit_id 須為正整數', 422);
        }
        if (array_key_exists('custodian_id', $body) && $body['custodian_id'] !== null && !is_int($body['custodian_id'])) {
            json_error('custodian_id 須為正整數', 422);
        }

        $patchJson = json_encode($body, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        $rows = call_sp(
            $pdo,
            'CALL sp_update_equipment(?, ?, ?)',
            [(int) $actor['user_id'], $propertyId, $patchJson]
        );
        json_response(format_equipment_row($rows[0]), 200);
    }

    // =========================================================================
    // Inspection（設備抽查子系統 -> inspection_subsystem.sql）
    // =========================================================================
    if ($method === 'GET' && $path === '/api/inspection/tasks') {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $rows = call_sp($pdo, 'CALL sp_list_inspection_tasks(?)', [(int) $user['user_id']]);
        json_response(array_map('format_task_progress_row', $rows), 200);
    }

    if ($method === 'POST' && $path === '/api/inspection/tasks') {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $body = read_json_object();
        $start = isset($body['start_date']) && is_string($body['start_date']) ? $body['start_date'] : null;
        $end = isset($body['end_date']) && is_string($body['end_date']) ? $body['end_date'] : null;
        if (!is_valid_date($start) || !is_valid_date($end)) {
            json_error('start_date 與 end_date 須為合法 YYYY-MM-DD 日期', 422);
        }
        $taskId = call_sp_out(
            $pdo,
            'CALL sp_create_inspection_task(?, ?, ?, ?, ?, @out_task_id)',
            [
                (int) $user['user_id'],
                isset($body['academic_year']) ? (string) $body['academic_year'] : '',
                array_key_exists('description', $body) && $body['description'] !== null ? (string) $body['description'] : null,
                $start,
                $end,
            ],
            '@out_task_id'
        );
        json_response(['task_id' => (int) $taskId], 201);
    }

    if ($method === 'GET' && $path === '/api/inspection/equipment') {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $rows = call_sp($pdo, 'CALL sp_list_equipment_for_inspection(?)', [(int) $user['user_id']]);
        json_response(array_map('format_equipment_row', $rows), 200);
    }

    if ($method === 'POST' && preg_match('#^/api/inspection/tasks/(\d+)/targets$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $taskId = (int) $m[1];
        $body = read_json_object();
        if (!isset($body['property_ids']) || !is_array($body['property_ids']) || empty($body['property_ids'])) {
            json_error('property_ids 須為非空陣列', 422);
        }
        $idsJson = json_encode(array_values($body['property_ids']), JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        call_sp($pdo, 'CALL sp_add_audit_targets(?, ?, ?)', [(int) $user['user_id'], $taskId, $idsJson]);
        json_response(['ok' => true], 201);
    }

    if ($method === 'POST' && preg_match('#^/api/inspection/tasks/(\d+)/notify$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $taskId = (int) $m[1];
        $rows = call_sp($pdo, 'CALL sp_send_audit_notices(?, ?)', [(int) $user['user_id'], $taskId]);
        json_response($rows, 200);
    }

    if ($method === 'GET' && preg_match('#^/api/inspection/tasks/(\d+)/audits$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $taskId = (int) $m[1];
        $rows = call_sp($pdo, 'CALL sp_list_task_audits(?, ?)', [(int) $user['user_id'], $taskId]);
        json_response(array_map('format_audit_row', $rows), 200);
    }

    if ($method === 'POST' && preg_match('#^/api/inspection/audits/(\d+)/result$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $auditId = (int) $m[1];
        $body = read_json_object();
        $auditDate = isset($body['audit_date']) && is_string($body['audit_date']) ? $body['audit_date'] : null;
        if (!is_valid_date($auditDate)) {
            json_error('audit_date 須為合法 YYYY-MM-DD 日期', 422);
        }
        $defectsJson = null;
        if (array_key_exists('defects', $body) && $body['defects'] !== null) {
            if (!is_array($body['defects'])) {
                json_error('defects 須為陣列或 null', 422);
            }
            $defectsJson = json_encode($body['defects'], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        }
        $remarks = array_key_exists('remarks', $body) && $body['remarks'] !== null ? (string) $body['remarks'] : null;
        call_sp($pdo, 'CALL sp_record_audit_result(?, ?, ?, ?, ?)', [
            (int) $user['user_id'],
            $auditId,
            $auditDate,
            $defectsJson,
            $remarks,
        ]);
        json_response(['ok' => true], 200);
    }

    if ($method === 'POST' && preg_match('#^/api/inspection/audits/(\d+)/defects$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $auditId = (int) $m[1];
        $body = read_json_object();
        $deadline = isset($body['deadline']) && is_string($body['deadline']) ? $body['deadline'] : null;
        if (!is_valid_date($deadline)) {
            json_error('deadline 須為合法 YYYY-MM-DD 日期', 422);
        }
        call_sp($pdo, 'CALL sp_add_defect(?, ?, ?, ?, ?)', [
            (int) $user['user_id'],
            $auditId,
            isset($body['type']) ? (string) $body['type'] : '',
            isset($body['description']) ? (string) $body['description'] : '',
            $deadline,
        ]);
        json_response(['ok' => true], 201);
    }

    if ($method === 'POST' && preg_match('#^/api/inspection/audits/(\d+)/close$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $auditId = (int) $m[1];
        call_sp($pdo, 'CALL sp_close_audit(?, ?)', [(int) $user['user_id'], $auditId]);
        json_response(['ok' => true], 200);
    }

    if ($method === 'POST' && preg_match('#^/api/inspection/defects/(\d+)/(\d+)/report$#', $path, $m)) {
        $user = require_authenticated_custodian($pdo);
        $auditId = (int) $m[1];
        $seq = (int) $m[2];
        $body = read_json_object();
        call_sp($pdo, 'CALL sp_report_improvement(?, ?, ?, ?)', [
            (int) $user['user_id'],
            $auditId,
            $seq,
            isset($body['description']) ? (string) $body['description'] : '',
        ]);
        json_response(['ok' => true], 200);
    }

    if ($method === 'POST' && preg_match('#^/api/inspection/defects/(\d+)/(\d+)/recheck$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager');
        $auditId = (int) $m[1];
        $seq = (int) $m[2];
        $body = read_json_object();
        if (!array_key_exists('passed', $body) || !is_bool($body['passed'])) {
            json_error('passed 須為布林值', 422);
        }
        $comment = array_key_exists('comment', $body) && $body['comment'] !== null ? (string) $body['comment'] : null;
        call_sp($pdo, 'CALL sp_recheck_defect(?, ?, ?, ?, ?)', [
            (int) $user['user_id'],
            $auditId,
            $seq,
            $body['passed'] ? 1 : 0,
            $comment,
        ]);
        json_response(['ok' => true], 200);
    }

    if ($method === 'GET' && $path === '/api/inspection/results') {
        $user = require_authenticated_user($pdo);
        $uid = (int) $user['user_id'];
        $mineOnly = (($_GET['scope'] ?? '') === 'mine');
        $sets = call_sp_all($pdo, 'CALL sp_get_audit_results(?)', [$uid]);
        $audits = isset($sets[0]) ? array_map('format_audit_row', $sets[0]) : [];
        $defects = isset($sets[1]) ? array_map('format_defect_row', $sets[1]) : [];
        if ($mineOnly) {
            $audits = array_values(array_filter($audits, static fn(array $r): bool => $r['custodian_id'] === $uid));
            $defects = array_values(array_filter($defects, static fn(array $r): bool => $r['custodian_id'] === $uid));
        }
        json_response(['audits' => $audits, 'defects' => $defects], 200);
    }

    // =========================================================================
    // Scrap（設備報廢子系統 -> scrap_subsystem.sql.sql）
    // =========================================================================
    if ($method === 'GET' && $path === '/api/scrap') {
        $user = require_authenticated_user($pdo);
        $uid = (int) $user['user_id'];
        $mineOnly = (($_GET['scope'] ?? '') === 'mine');
        $rows = call_sp($pdo, 'CALL sp_get_scrap_applications(?)', [$uid]);
        $formatted = array_map('format_scrap_row', $rows);
        if ($mineOnly) {
            $formatted = array_values(array_filter($formatted, static fn(array $r): bool => $r['applicant_id'] === $uid));
        }
        json_response($formatted, 200);
    }

    if ($method === 'POST' && $path === '/api/scrap') {
        $user = require_authenticated_custodian($pdo);
        $body = read_json_object();
        $appId = call_sp_out(
            $pdo,
            'CALL sp_apply_scrap(?, ?, ?, @out_app_id)',
            [
                (int) $user['user_id'],
                isset($body['property_id']) ? (string) $body['property_id'] : '',
                isset($body['reason']) ? (string) $body['reason'] : '',
            ],
            '@out_app_id'
        );
        json_response(['application_id' => (int) $appId], 201);
    }

    if ($method === 'POST' && preg_match('#^/api/scrap/(\d+)/review$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'handler');
        $appId = (int) $m[1];
        $body = read_json_object();
        if (!array_key_exists('approved', $body) || !is_bool($body['approved'])) {
            json_error('approved 須為布林值', 422);
        }
        call_sp($pdo, 'CALL sp_review_scrap(?, ?, ?, ?)', [
            (int) $user['user_id'],
            $appId,
            $body['approved'] ? 1 : 0,
            isset($body['comment']) ? (string) $body['comment'] : '',
        ]);
        json_response(['ok' => true], 200);
    }

    if ($method === 'POST' && preg_match('#^/api/scrap/(\d+)/notify$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'handler');
        $appId = (int) $m[1];
        $rows = call_sp($pdo, 'CALL sp_send_scrap_notice(?, ?)', [(int) $user['user_id'], $appId]);
        json_response($rows[0] ?? [], 200);
    }

    if ($method === 'POST' && preg_match('#^/api/scrap/(\d+)/complete$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'handler');
        $appId = (int) $m[1];
        call_sp($pdo, 'CALL sp_complete_scrap(?, ?)', [(int) $user['user_id'], $appId]);
        json_response(['ok' => true], 200);
    }

    // =========================================================================
    // Announcements（公告子系統 -> announcement_subsystem.sql）
    // =========================================================================
    if ($method === 'GET' && $path === '/api/announcements') {
        $user = require_authenticated_user($pdo);
        $includeAll = (isset($_GET['all']) && ($_GET['all'] === '1' || strtolower((string) $_GET['all']) === 'true')) ? 1 : 0;
        $rows = call_sp($pdo, 'CALL sp_list_announcements(?, ?)', [(int) $user['user_id'], $includeAll]);
        json_response(array_map('format_announcement_row', $rows), 200);
    }

    if ($method === 'POST' && $path === '/api/announcements') {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager', 'handler');
        $body = read_json_object();
        $eff = isset($body['effective_date']) && is_string($body['effective_date']) ? $body['effective_date'] : null;
        $exp = isset($body['expiry_date']) && is_string($body['expiry_date']) ? $body['expiry_date'] : null;
        if (!is_valid_date($eff) || !is_valid_date($exp)) {
            json_error('effective_date 與 expiry_date 須為合法 YYYY-MM-DD 日期', 422);
        }
        $rows = call_sp($pdo, 'CALL sp_create_announcement(?, ?, ?, ?, ?, ?)', [
            (int) $user['user_id'],
            isset($body['announcement_type']) ? (string) $body['announcement_type'] : '',
            isset($body['title']) ? (string) $body['title'] : '',
            isset($body['content']) ? (string) $body['content'] : '',
            $eff,
            $exp,
        ]);
        json_response(format_announcement_row($rows[0]), 201);
    }

    if ($method === 'PATCH' && preg_match('#^/api/announcements/(\d+)$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager', 'handler');
        $id = (int) $m[1];
        $body = read_json_object();
        $patchJson = json_encode($body, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        $rows = call_sp($pdo, 'CALL sp_update_announcement(?, ?, ?)', [(int) $user['user_id'], $id, $patchJson]);
        json_response(format_announcement_row($rows[0]), 200);
    }

    if ($method === 'DELETE' && preg_match('#^/api/announcements/(\d+)$#', $path, $m)) {
        $user = require_authenticated_user($pdo);
        require_role($user, 'manager', 'handler');
        $id = (int) $m[1];
        call_sp($pdo, 'CALL sp_delete_announcement(?, ?)', [(int) $user['user_id'], $id]);
        json_response(['ok' => true], 200);
    }

    json_error('查無此 API 端點', 404);
} catch (PDOException $e) {
    handle_pdo_exception($e);
}
