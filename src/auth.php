<?php
declare(strict_types=1);

/**
 * 驗證目前請求者為有效使用者且具備財產保管人（CUSTODIAN）角色。
 *
 * TODO(auth-integration):
 *   未來整合「使用者管理子系統」登入後，只要於登入成功時寫入 $_SESSION['user_id']，
 *   並移除下方開發期 X-User-Id fallback，其餘所有 API 路由皆不需修改。
 *
 * @return array<string, mixed>
 */
function require_authenticated_custodian(PDO $pdo): array
{
    $rawUserId = null;

    if (session_status() === PHP_SESSION_NONE && !headers_sent()) {
        @session_start();
    }
    if (isset($_SESSION['user_id'])) {
        $rawUserId = (string) $_SESSION['user_id'];
    } elseif (isset($_SERVER['HTTP_X_USER_ID'])) {
        $rawUserId = trim((string) $_SERVER['HTTP_X_USER_ID']);
    }

    if ($rawUserId === null || $rawUserId === '') {
        json_error('缺少身分驗證標頭 X-User-Id', 401);
    }

    if (!ctype_digit($rawUserId) || (int) $rawUserId <= 0) {
        json_error('無效的使用者編號格式，X-User-Id 須為正整數', 401);
    }

    $userId = (int) $rawUserId;
    $rows = call_sp($pdo, 'CALL sp_authenticate_custodian(?)', [$userId]);
    return $rows[0];
}
