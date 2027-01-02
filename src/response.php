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
        if (str_starts_with($message, '查無')) {
            json_error($message, 404);
        }
        json_error($message, 422);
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

/** @param array<string, mixed> $row @return array<string, mixed> */
function format_user_row(array $row): array
{
    return [
        'user_id' => (int) $row['user_id'],
        'name' => (string) $row['name'],
        'job_title' => $row['job_title'] !== null ? (string) $row['job_title'] : null,
        'phone' => $row['phone'] !== null ? (string) $row['phone'] : null,
        'email' => $row['email'] !== null ? (string) $row['email'] : null,
        'account' => (string) $row['account'],
        'unit_id' => (int) $row['unit_id'],
        'unit_name' => (string) $row['unit_name'],
        'is_active' => (bool) $row['is_active'],
        'is_custodian' => (bool) $row['is_custodian'],
        'person_type' => $row['person_type'] !== null ? (string) $row['person_type'] : null,
        'is_manager' => (bool) $row['is_manager'],
        'manager_office_ext' => $row['manager_office_ext'] !== null ? (string) $row['manager_office_ext'] : null,
        'is_handler' => (bool) $row['is_handler'],
        'handler_office_ext' => $row['handler_office_ext'] !== null ? (string) $row['handler_office_ext'] : null,
    ];
}

/** @param array<string, mixed> $row @return array<string, mixed> */
function format_unit_row(array $row): array
{
    return [
        'unit_id' => (int) $row['unit_id'],
        'unit_name' => (string) $row['unit_name'],
        'unit_type' => (string) $row['unit_type'],
    ];
}

/** @param array<string, mixed> $row @return array<string, mixed> */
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

/** @param array<string, mixed> $row @return array<string, mixed> */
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

/** @param array<string, mixed> $row @return array<string, mixed> */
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

/** @param array<string, mixed> $row @return array<string, mixed> */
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

/** @param array<string, mixed> $row @return array<string, mixed> */
function format_announcement_row(array $row): array
{
    return [
        'announcement_id' => (int) $row['announcement_id'],
        'announcement_type' => (string) $row['announcement_type'],
        'title' => (string) $row['title'],
        'content' => (string) $row['content'],
        'publish_date' => (string) $row['publish_date'],
        'effective_date' => (string) $row['effective_date'],
        'expiry_date' => (string) $row['expiry_date'],
        'publisher_id' => (int) $row['publisher_id'],
        'publisher_name' => (string) $row['publisher_name'],
        'is_effective' => (bool) $row['is_effective'],
    ];
}

/** @param array<string, mixed> $row @return array<string, mixed> */
function format_scrap_row(array $row): array
{
    return [
        'application_id' => (int) $row['application_id'],
        'snapshot_property_id' => (string) $row['snapshot_property_id'],
        'snapshot_equipment_name' => (string) $row['snapshot_equipment_name'],
        'applicant_id' => (int) $row['applicant_id'],
        'applicant_name' => (string) $row['applicant_name'],
        'application_date' => (string) $row['application_date'],
        'scrap_reason' => (string) $row['scrap_reason'],
        'review_result' => (string) $row['review_result'],
        'reviewer_id' => $row['reviewer_id'] !== null ? (int) $row['reviewer_id'] : null,
        'reviewer_name' => $row['reviewer_name'] !== null ? (string) $row['reviewer_name'] : null,
        'review_date' => $row['review_date'] !== null ? (string) $row['review_date'] : null,
        'review_comment' => $row['review_comment'] !== null ? (string) $row['review_comment'] : null,
        'approval_notice_date' => $row['approval_notice_date'] !== null ? (string) $row['approval_notice_date'] : null,
        'scrap_completion_date' => $row['scrap_completion_date'] !== null ? (string) $row['scrap_completion_date'] : null,
        'progress' => (string) $row['progress'],
    ];
}

/** @param array<string, mixed> $row @return array<string, mixed> */
function format_audit_row(array $row): array
{
    return [
        'audit_id' => (int) $row['audit_id'],
        'task_id' => (int) $row['task_id'],
        'academic_year' => (string) $row['academic_year'],
        'property_id' => (string) $row['property_id'],
        'equipment_name' => (string) $row['equipment_name'],
        'custodian_id' => (int) $row['custodian_id'],
        'custodian_name' => (string) $row['custodian_name'],
        'notify_date' => $row['notify_date'] !== null ? (string) $row['notify_date'] : null,
        'audit_date' => $row['audit_date'] !== null ? (string) $row['audit_date'] : null,
        'audit_status' => (string) $row['audit_status'],
        'remarks' => $row['remarks'] !== null ? (string) $row['remarks'] : null,
        'inspector_id' => $row['inspector_id'] !== null ? (int) $row['inspector_id'] : null,
        'inspector_name' => $row['inspector_name'] !== null ? (string) $row['inspector_name'] : null,
        'defect_count' => (int) $row['defect_count'],
        'unfinished_defect_count' => (int) $row['unfinished_defect_count'],
        'audit_result' => $row['audit_result'] !== null ? (string) $row['audit_result'] : null,
    ];
}

/** @param array<string, mixed> $row @return array<string, mixed> */
function format_defect_row(array $row): array
{
    return [
        'audit_id' => (int) $row['audit_id'],
        'defect_seq' => (int) $row['defect_seq'],
        'task_id' => (int) $row['task_id'],
        'property_id' => (string) $row['property_id'],
        'equipment_name' => (string) $row['equipment_name'],
        'custodian_id' => (int) $row['custodian_id'],
        'custodian_name' => (string) $row['custodian_name'],
        'defect_type' => (string) $row['defect_type'],
        'defect_description' => (string) $row['defect_description'],
        'improvement_deadline' => (string) $row['improvement_deadline'],
        'improvement_status' => (string) $row['improvement_status'],
        'improvement_description' => $row['improvement_description'] !== null ? (string) $row['improvement_description'] : null,
        'improvement_date' => $row['improvement_date'] !== null ? (string) $row['improvement_date'] : null,
        'recheck_date' => $row['recheck_date'] !== null ? (string) $row['recheck_date'] : null,
        'recheck_comment' => $row['recheck_comment'] !== null ? (string) $row['recheck_comment'] : null,
        'overdue_days' => (int) $row['overdue_days'],
    ];
}

/** @param array<string, mixed> $row @return array<string, mixed> */
function format_task_progress_row(array $row): array
{
    return [
        'task_id' => (int) $row['task_id'],
        'academic_year' => (string) $row['academic_year'],
        'start_date' => (string) $row['start_date'],
        'end_date' => (string) $row['end_date'],
        'total_count' => (int) $row['total_count'],
        'notified_count' => (int) $row['notified_count'],
        'audited_count' => (int) $row['audited_count'],
        'improving_count' => (int) $row['improving_count'],
        'closed_count' => (int) $row['closed_count'],
    ];
}

/** @param array<string, mixed> $row @return array<string, mixed> */
function format_dashboard_stats(array $row): array
{
    $out = [];
    foreach ($row as $k => $v) {
        $out[$k] = $v === null ? null : (int) $v;
    }
    return $out;
}
