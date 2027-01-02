<?php
declare(strict_types=1);

/**
 * 取得 MySQL PDO 連線實例（utf8mb4、關閉模擬預處理、拋出例外）。
 */
function get_pdo(): PDO
{
    static $pdo = null;
    if ($pdo instanceof PDO) {
        return $pdo;
    }

    $host = getenv('DB_HOST') ?: '127.0.0.1';
    $port = getenv('DB_PORT') ?: '3306';
    $name = getenv('DB_NAME') ?: 'app_db';
    $user = getenv('DB_USER') ?: 'app_user';
    $pass = getenv('DB_PASSWORD') !== false ? getenv('DB_PASSWORD') : 'mysql';

    $dsn = sprintf('mysql:host=%s;port=%s;dbname=%s;charset=utf8mb4', $host, $port, $name);
    $pdo = new PDO($dsn, $user, $pass, [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        PDO::ATTR_EMULATE_PREPARES => false,
    ]);
    $pdo->exec("SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci");

    return $pdo;
}

/**
 * 執行 Stored Procedure 並取回第一個結果集，確保關閉游標避免 unbuffered 衝突。
 *
 * @param array<int, mixed> $params
 * @return array<int, array<string, mixed>>
 */
function call_sp(PDO $pdo, string $sql, array $params = []): array
{
    $stmt = $pdo->prepare($sql);
    $stmt->execute($params);
    $rows = $stmt->fetchAll();
    while ($stmt->nextRowset()) {
        // 釋放後續空結果集
    }
    $stmt->closeCursor();
    return $rows;
}
