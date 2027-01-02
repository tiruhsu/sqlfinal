<?php
declare(strict_types=1);

function json_response(mixed $data, int $status = 200): never
{
    http_response_code($status);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode($data, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

function json_error(string $detail, int $status): never
{
    json_response(['detail' => $detail], $status);
}

/**
 * 將 Stored Procedure / Trigger 拋出的 SQLSTATE '45000' 對應回精準 HTTP 狀態碼。
 */
function handle_pdo_exception(PDOException $e): never
{
    $sqlState = $e->errorInfo[0] ?? $e->getCode();
    $message = (string) ($e->errorInfo[2] ?? $e->getMessage());

    if ($sqlState === '45000') {
        if (preg_match('/^\[(\d{3})\]\s*(.+)$/us', $message, $m)) {
            json_error($m[2], (int) $m[1]);
        }
        if (str_contains($message, '權限不足')) {
            json_error($message, 403);
        }
        json_error($message, 400);
    }

    // MySQL 資料格式 / 日期 / 數值轉換錯誤
    if (in_array((string) $sqlState, ['22007', '22003', '22001', 'HY000'], true)) {
        $driverCode = (int) ($e->errorInfo[1] ?? 0);
        if (in_array($driverCode, [1292, 1366, 1264, 1406], true)) {
            json_error('欄位格式或數值無效：' . $message, 422);
        }
    }

    // Duplicate entry
    if ((int) ($e->errorInfo[1] ?? 0) === 1062) {
        json_error('資料重複：' . $message, 409);
    }

    json_error('伺服器內部錯誤', 500);
}

/**
 * @param array<string, mixed> $row
 * @return array<string, mixed>
 */
function format_unit_row(array $row): array
{
    return [
        'unit_id' => (int) $row['unit_id'],
        'unit_name' => (string) $row['unit_name'],
        'unit_type' => (string) $row['unit_type'],
    ];
}

/**
 * @param array<string, mixed> $row
 * @return array<string, mixed>
 */
function format_custodian_row(array $row): array
{
    return [
        'user_id' => (int) $row['user_id'],
        'name' => (string) $row['name'],
        'person_type' => (string) $row['person_type'],
        'unit_id' => (int) $row['unit_id'],
        'unit_name' => (string) $row['unit_name'],
    ];
}

/**
 * @param array<string, mixed> $row
 * @return array<string, mixed>
 */
function format_equipment_row(array $row): array
{
    return [
        'property_id' => (string) $row['property_id'],
        'equipment_name' => (string) $row['equipment_name'],
        'spec_model' => $row['spec_model'] !== null ? (string) $row['spec_model'] : null,
        'purchase_date' => (string) $row['purchase_date'],
        'useful_life_years' => (int) $row['useful_life_years'],
        'purchase_amount' => number_format((float) $row['purchase_amount'], 2, '.', ''),
        'funding_source' => (string) $row['funding_source'],
        'location' => (string) $row['location'],
        'status' => (string) $row['status'],
        'custodian_id' => (int) $row['custodian_id'],
        'custodian_name' => (string) $row['custodian_name'],
        'unit_id' => (int) $row['unit_id'],
        'unit_name' => (string) $row['unit_name'],
        'expiry_date' => (string) $row['expiry_date'],
        'is_expired' => (bool) $row['is_expired'],
    ];
}

/**
 * @param array<string, mixed> $row
 * @return array<string, mixed>
 */
function format_changelog_row(array $row): array
{
    return [
        'property_id' => (string) $row['property_id'],
        'change_seq' => (int) $row['change_seq'],
        'change_date' => (string) $row['change_date'],
        'change_type' => (string) $row['change_type'],
        'before_value' => $row['before_value'] !== null ? (string) $row['before_value'] : null,
        'after_value' => $row['after_value'] !== null ? (string) $row['after_value'] : null,
    ];
}

/**
 * @param array<string, mixed> $row
 * @return array<string, mixed>
 */
function format_maintenance_row(array $row): array
{
    return [
        'repair_id' => (int) $row['repair_id'],
        'property_id' => (string) $row['property_id'],
        'repair_date' => (string) $row['repair_date'],
        'fault_reason' => (string) $row['fault_reason'],
        'repair_content' => $row['repair_content'] !== null ? (string) $row['repair_content'] : null,
        'repair_status' => (string) $row['repair_status'],
        'completion_date' => $row['completion_date'] !== null ? (string) $row['completion_date'] : null,
    ];
}
