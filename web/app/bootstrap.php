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

require APP_DIR . '/db.php';
require APP_DIR . '/helpers.php';
require APP_DIR . '/ui.php';
require APP_DIR . '/auth.php';

// Security headers (no inline scripts are used, so the CSP can be strict).
header('X-Content-Type-Options: nosniff');
header('X-Frame-Options: DENY');
header('Referrer-Policy: same-origin');
header("Content-Security-Policy: default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; form-action 'self'; frame-ancestors 'none'");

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
