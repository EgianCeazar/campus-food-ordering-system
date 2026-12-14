<?php
declare(strict_types=1);

// ---------------------------------------------------------------------------
// Database access. The web app connects as app_web, which may only CALL the
// API stored procedures and SELECT the views (see campus_food.sql, section 7).
// All business rules are enforced inside MySQL; PHP only shows the messages.
// ---------------------------------------------------------------------------

/** Raised for a business-rule message from MySQL (SIGNAL SQLSTATE '45000'). */
final class UserError extends RuntimeException {}

function db(): PDO
{
    static $pdo = null;
    if ($pdo instanceof PDO) {
        return $pdo;
    }
    global $CONFIG;
    $c = $CONFIG['db'];
    $dsn = sprintf('mysql:host=%s;port=%d;dbname=%s;charset=utf8mb4', $c['host'], $c['port'], $c['name']);
    try {
        $pdo = new PDO($dsn, $c['user'], $c['password'], [
            PDO::ATTR_ERRMODE            => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::ATTR_EMULATE_PREPARES   => false,
        ]);
        // Same-day ordering, the 15-minute GCash window and the 5 AM reset all
        // depend on the clock: always use Philippine time for this connection.
        $pdo->exec("SET time_zone = '+08:00', NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci");
    } catch (PDOException $e) {
        error_log('DB connect failed: ' . $e->getMessage());
        http_response_code(503);
        exit(!empty($CONFIG['app']['debug'])
            ? 'Database connection failed: ' . htmlspecialchars($e->getMessage())
            : 'The ordering system is temporarily unavailable. Please try again in a minute.');
    }
    return $pdo;
}

/**
 * Turn a PDOException into something safe to show.
 * SQLSTATE 45000 = a message written for the user by SIGNAL in a procedure.
 */
function db_error(PDOException $e): never
{
    global $CONFIG;
    $info = $e->errorInfo ?? [];
    if (($info[0] ?? '') === '45000' && isset($info[2])) {
        throw new UserError($info[2], 0, $e);
    }
    error_log('DB error: ' . $e->getMessage());
    if (!empty($CONFIG['app']['debug'])) {
        throw new UserError('Database error: ' . $e->getMessage(), 0, $e);
    }
    throw new UserError('Something went wrong on our side. Please try again.', 0, $e);
}

/** SELECT many rows from a view. */
function db_rows(string $sql, array $params = []): array
{
    try {
        $st = db()->prepare($sql);
        $st->execute($params);
        return $st->fetchAll();
    } catch (PDOException $e) {
        db_error($e);
    }
}

/** SELECT one row (or null). */
function db_row(string $sql, array $params = []): ?array
{
    $rows = db_rows($sql, $params);
    return $rows[0] ?? null;
}

/** SELECT one value (or null). */
function db_value(string $sql, array $params = []): mixed
{
    $row = db_row($sql, $params);
    return $row === null ? null : array_values($row)[0];
}

/**
 * CALL a stored procedure.
 *   $in   : IN parameters, in order
 *   $outs : names of OUT parameters (returned as an associative array)
 * Returns ['rows' => first result set (if any), 'out' => [name => value]].
 * A deadlock (1213) is retried once, as described in the project report.
 */
function db_call(string $proc, array $in = [], array $outs = []): array
{
    if (!preg_match('/^sp_[a-z_]+$/', $proc)) {
        throw new InvalidArgumentException('Bad procedure name');
    }
    $placeholders = array_fill(0, count($in), '?');
    foreach ($outs as $i => $name) {
        $placeholders[] = '@out' . $i;
    }
    $sql = 'CALL ' . $proc . '(' . implode(', ', $placeholders) . ')';

    for ($attempt = 1; ; $attempt++) {
        try {
            $st = db()->prepare($sql);
            $st->execute(array_values($in));
            $rows = [];
            if ($st->columnCount() > 0) {
                $rows = $st->fetchAll();
            }
            while ($st->nextRowset()) {
                // drain the extra status result every CALL returns
            }
            $st->closeCursor();

            $out = [];
            if ($outs) {
                $sel = [];
                foreach ($outs as $i => $name) {
                    $sel[] = '@out' . $i . ' AS `' . $name . '`';
                }
                $out = db()->query('SELECT ' . implode(', ', $sel))->fetch() ?: [];
            }
            return ['rows' => $rows, 'out' => $out];
        } catch (PDOException $e) {
            $code = $e->errorInfo[1] ?? 0;
            if ($code === 1213 && $attempt === 1) {
                usleep(100000);
                continue;
            }
            db_error($e);
        }
    }
}
