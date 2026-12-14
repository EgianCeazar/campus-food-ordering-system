<?php
// Copy this file to config.php and fill in your own values.
// config.php is private: never commit it or put it inside public/.
return [
    'db' => [
        'host'     => '127.0.0.1',
        'port'     => 3306,
        'name'     => 'campus_food',
        // The restricted account created by section 7 of campus_food.sql.
        // It can only CALL the API procedures and SELECT the views.
        'user'     => 'app_web',
        'password' => 'CHANGE_ME',
    ],
    'app' => [
        'name'          => 'Campus Food',
        'timezone'      => 'Asia/Manila',
        // Set to true when the site is served over HTTPS (secure session cookie).
        'https'         => false,
        // GCash receipts: max upload size in bytes.
        'max_upload'    => 3 * 1024 * 1024,
        // Show full database errors on screen (development only!).
        'debug'         => false,
        // Public demo: shows a banner and the sample logins, turns off password
        // changes and receipt uploads. Pair it with scripts/reset-demo.sh (nightly).
        'demo'          => false,
        'demo_reset_at' => '3:00 AM',
    ],
];
