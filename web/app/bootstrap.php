<?php
declare(strict_types=1);

// ---------------------------------------------------------------------------
// Campus Food Ordering System - shared bootstrap
// Every page starts with: require __DIR__ . '/../app/bootstrap.php';
// ---------------------------------------------------------------------------

define('APP_DIR', __DIR__);
define('ROOT_DIR', dirname(__DIR__));
define('PUBLIC_DIR', ROOT_DIR . DIRECTORY_SEPARATOR . 'public');
define('STORAGE_DIR', ROOT_DIR . DIRECTORY_SEPARATOR . 'storage');

$configFile = ROOT_DIR . '/config.php';
if (!is_file($configFile)) {
    http_response_code(500);
    exit('Missing config.php. Copy config.sample.php to config.php and set the database password.');
}
$CONFIG = require $configFile;

date_default_timezone_set($CONFIG['app']['timezone'] ?? 'Asia/Manila');
error_reporting(E_ALL);
ini_set('display_errors', !empty($CONFIG['app']['debug']) ? '1' : '0');

require_once APP_DIR . '/headers.php';
require APP_DIR . '/db.php';
require APP_DIR . '/helpers.php';
require APP_DIR . '/ui.php';
require APP_DIR . '/auth.php';
require APP_DIR . '/throttle.php';

send_security_headers(!empty($CONFIG['app']['https']));

// Last line of defence: anything not caught by a page becomes a plain error
// page. Details go to the server log only (shown on screen only in debug mode).
set_exception_handler(function (Throwable $e): void {
    global $CONFIG;
    error_log('Unhandled ' . get_class($e) . ': ' . $e->getMessage() . ' in ' . $e->getFile() . ':' . $e->getLine());
    if (!headers_sent()) {
        http_response_code(500);
        header('Content-Type: text/html; charset=UTF-8');
    }
    $msg = $e instanceof UserError ? $e->getMessage() : 'Something went wrong on our side. Please try again.';
    if (!empty($CONFIG['app']['debug'])) {
        $msg = get_class($e) . ': ' . $e->getMessage() . ' (' . basename($e->getFile()) . ':' . $e->getLine() . ')';
    }
    echo '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Error · Campus Food</title>'
       . '<link rel="stylesheet" href="' . htmlspecialchars(url('/assets/style.css')) . '"></head><body>'
       . '<section class="empty"><h1>Sorry, something broke</h1><p>' . htmlspecialchars($msg) . '</p>'
       . '<p><a class="btn" href="' . htmlspecialchars(url('/')) . '">Back to home</a></p></section></body></html>';
});

// Sessions: HttpOnly + SameSite cookies, strict mode.
session_name('campusfood');
session_set_cookie_params([
    'lifetime' => 0,
    'path'     => '/',
    'secure'   => !empty($CONFIG['app']['https']),
    'httponly' => true,
    'samesite' => 'Lax',
]);
ini_set('session.use_strict_mode', '1');
session_start();

// Sessions expire after 2 hours of inactivity.
if (isset($_SESSION['last_seen']) && time() - $_SESSION['last_seen'] > 7200) {
    $_SESSION = [];
    session_regenerate_id(true);
}
$_SESSION['last_seen'] = time();

// Every POST must carry the CSRF token.
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    csrf_verify();
}
