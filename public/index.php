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

// -----------------------------------------------------------------------------
// 工具函式：讀取 JSON Body 與驗證日期
// -----------------------------------------------------------------------------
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
// 2. 受保護 API 路由（透過 PDO CALL MySQL Stored Procedures）
// -----------------------------------------------------------------------------
try {
    $pdo = get_pdo();

    // GET /api/units
    if ($method === 'GET' && $path === '/api/units') {
        $actor = require_authenticated_custodian($pdo);
        $rows = call_sp($pdo, 'CALL sp_get_units(?)', [(int) $actor['user_id']]);
        json_response(array_map('format_unit_row', $rows), 200);
    }

    // GET /api/custodians
    if ($method === 'GET' && $path === '/api/custodians') {
        $actor = require_authenticated_custodian($pdo);
        $rows = call_sp($pdo, 'CALL sp_get_custodians(?)', [(int) $actor['user_id']]);
        json_response(array_map('format_custodian_row', $rows), 200);
    }

    // GET /api/equipment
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

    // POST /api/equipment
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

    // GET /api/equipment/{property_id}/change-logs
    if ($method === 'GET' && preg_match('#^/api/equipment/([^/]+)/change-logs$#', $path, $m)) {
        $actor = require_authenticated_custodian($pdo);
        $propertyId = rawurldecode($m[1]);
        $rows = call_sp($pdo, 'CALL sp_get_equipment_change_logs(?, ?)', [(int) $actor['user_id'], $propertyId]);
        json_response(array_map('format_changelog_row', $rows), 200);
    }

    // GET /api/equipment/{property_id}/maintenance
    if ($method === 'GET' && preg_match('#^/api/equipment/([^/]+)/maintenance$#', $path, $m)) {
        $actor = require_authenticated_custodian($pdo);
        $propertyId = rawurldecode($m[1]);
        $rows = call_sp($pdo, 'CALL sp_get_equipment_maintenance(?, ?)', [(int) $actor['user_id'], $propertyId]);
        json_response(array_map('format_maintenance_row', $rows), 200);
    }

    // POST /api/equipment/{property_id}/maintenance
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

    // PATCH /api/equipment/{property_id}/maintenance/{repair_id}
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

    // GET /api/equipment/{property_id}
    if ($method === 'GET' && preg_match('#^/api/equipment/([^/]+)$#', $path, $m)) {
        $actor = require_authenticated_custodian($pdo);
        $propertyId = rawurldecode($m[1]);
        $rows = call_sp($pdo, 'CALL sp_get_equipment_detail(?, ?)', [(int) $actor['user_id'], $propertyId]);
        json_response(format_equipment_row($rows[0]), 200);
    }

    // PATCH /api/equipment/{property_id}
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

    // -------------------------------------------------------------------------
    // 預留其他子系統掛載點（直接透過 PDO CALL 呼叫既有 Stored Procedures）：
    //   - /api/inspection/... -> CALL sp_create_inspection_task / sp_add_audit_targets / ...
    //   - /api/scrap/...      -> CALL sp_apply_scrap / sp_review_scrap / ...
    //   - /api/auth/...       -> 登入後寫入 $_SESSION['user_id']
    //   - /api/announcements/ -> 公告子系統
    // -------------------------------------------------------------------------

    json_error('查無此 API 端點', 404);
} catch (PDOException $e) {
    handle_pdo_exception($e);
}
