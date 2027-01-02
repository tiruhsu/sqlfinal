<?php
declare(strict_types=1);

/**
 * 從 HTTP Header 取出 Bearer Token（相容 Apache 多種轉發環境變數）。
 */
function get_bearer_token(): ?string
{
    $authHeader = $_SERVER['HTTP_AUTHORIZATION']
        ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION']
        ?? null;

    if ($authHeader === null && function_exists('getallheaders')) {
        $headers = getallheaders();
        if (is_array($headers)) {
            foreach ($headers as $k => $v) {
                if (strtolower((string) $k) === 'authorization') {
                    $authHeader = (string) $v;
                    break;
                }
            }
        }
    }

    if ($authHeader === null) {
        return null;
    }
    if (preg_match('/^\s*Bearer\s+(\S+)\s*$/i', (string) $authHeader, $m)) {
        return $m[1];
    }
    return null;
}

/**
 * 驗證目前請求者為有效且啟用中的使用者（Bearer Token 為主；測試模式可啟用 ALLOW_X_USER_ID=1）。
 *
 * @return array<string, mixed>
 */
function require_authenticated_user(PDO $pdo): array
{
    $token = get_bearer_token();
    if ($token !== null) {
        $hash = hash('sha256', $token);
        $rows = call_sp($pdo, 'CALL sp_resolve_auth_token(?)', [$hash]);
        return format_user_row($rows[0]);
    }

    if (getenv('ALLOW_X_USER_ID') === '1' && isset($_SERVER['HTTP_X_USER_ID'])) {
        $rawUserId = trim((string) $_SERVER['HTTP_X_USER_ID']);
        if ($rawUserId === '' || !ctype_digit($rawUserId) || (int) $rawUserId <= 0) {
            json_error('無效的使用者編號格式，X-User-Id 須為正整數', 401);
        }
        $rows = call_sp($pdo, 'CALL sp_get_user_profile(?)', [(int) $rawUserId]);
        return format_user_row($rows[0]);
    }

    json_error('請先登入', 401);
}

/**
 * 檢查使用者是否具備任一指定角色（'custodian' | 'manager' | 'handler'）。
 *
 * @param array<string, mixed> $user
 */
function require_role(array $user, string ...$roles): void
{
    $map = [
        'custodian' => (bool) ($user['is_custodian'] ?? false),
        'manager' => (bool) ($user['is_manager'] ?? false),
        'handler' => (bool) ($user['is_handler'] ?? false),
    ];
    foreach ($roles as $role) {
        if (!empty($map[$role])) {
            return;
        }
    }
    json_error('權限不足', 403);
}

/**
 * 驗證目前請求者具備財產保管人（CUSTODIAN）角色（供設備與維修路由使用）。
 *
 * @return array<string, mixed>
 */
function require_authenticated_custodian(PDO $pdo): array
{
    $user = require_authenticated_user($pdo);
    if (empty($user['is_custodian'])) {
        json_error('此帳號不具備財產保管人（CUSTODIAN）角色權限', 403);
    }
    return $user;
}
