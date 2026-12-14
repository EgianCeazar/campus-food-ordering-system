<?php
declare(strict_types=1);

// ---------------------------------------------------------------------------
// Rate limiting, kept on the server in storage/throttle/ (outside public/).
//
// The old brake counted failed logins in the PHP session, so an attacker only
// had to drop the session cookie to reset it. These counters do not depend on
// anything the browser sends back.
//
// - Keys (an email, an IP address) are stored as SHA-256 hashes.
// - The client IP is REMOTE_ADDR only. X-Forwarded-For is ignored on purpose:
//   anyone can send that header. Behind a reverse proxy, set the proxy's real
//   client address into REMOTE_ADDR (Apache mod_remoteip, nginx real_ip).
// ---------------------------------------------------------------------------

/** Limits: [max events, window in seconds]. */
const THROTTLE_RULES = [
    'login_email' => [10, 900],    // 10 failed logins per account per 15 minutes
    'login_ip'    => [30, 900],    // 30 failed logins per IP per 15 minutes (campus Wi-Fi shares IPs)
    'register_ip' => [5, 3600],    // 5 new accounts per IP per hour
    'password'    => [5, 900],     // 5 wrong "current password" tries per user per 15 minutes
];

function client_ip(): string
{
    return (string) ($_SERVER['REMOTE_ADDR'] ?? 'unknown');
}

/** Seconds until $key may try again under $rule (0 = allowed now). */
function throttle_wait(string $rule, string $key): int
{
    [$limit, $window] = THROTTLE_RULES[$rule];
    $hits = throttle_update($rule, $key, null);
    if (count($hits) < $limit) {
        return 0;
    }
    return max(1, $hits[count($hits) - $limit] + $window - time());
}

/** Record one event (a failed login, a new account, ...). */
function throttle_hit(string $rule, string $key): void
{
    throttle_update($rule, $key, fn (array $hits) => [...$hits, time()]);
}

/** Forget the events for $key (after a successful login). */
function throttle_clear(string $rule, string $key): void
{
    throttle_update($rule, $key, fn () => []);
}

/** "Try again in 3 minutes." */
function throttle_message(int $wait): string
{
    $min = (int) ceil($wait / 60);
    return 'Too many attempts. Try again in ' . $min . ' minute' . ($min === 1 ? '' : 's') . '.';
}

/**
 * Read (and optionally change) the timestamps for one key, under a file lock
 * so parallel requests cannot race past the limit. Old entries are dropped.
 */
function throttle_update(string $rule, string $key, ?callable $change): array
{
    $window = THROTTLE_RULES[$rule][1];
    $dir = STORAGE_DIR . '/throttle';
    if (!is_dir($dir)) {
        @mkdir($dir, 0750, true);
    }
    $file = $dir . '/' . $rule . '_' . hash('sha256', strtolower(trim($key))) . '.json';
    $fh = @fopen($file, 'c+');
    if ($fh === false) {
        error_log('throttle: cannot open ' . $file);
        return [];   // fail open rather than lock everyone out
    }
    flock($fh, LOCK_EX);
    $hits = json_decode((string) stream_get_contents($fh), true);
    $since = time() - $window;
    $hits = array_values(array_filter(is_array($hits) ? $hits : [], fn ($t) => is_int($t) && $t > $since));
    if ($change !== null) {
        $hits = $change($hits);
        ftruncate($fh, 0);
        rewind($fh);
        fwrite($fh, json_encode($hits));
    }
    flock($fh, LOCK_UN);
    fclose($fh);

    // Now and then, delete counter files nobody touched for a day.
    if (random_int(1, 200) === 1) {
        foreach (glob($dir . '/*.json') ?: [] as $old) {
            if (filemtime($old) < time() - 86400) {
                @unlink($old);
            }
        }
    }
    return $hits;
}
