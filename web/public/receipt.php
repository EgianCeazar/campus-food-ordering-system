<?php
// Serves a GCash receipt screenshot. The files live in storage/ (outside the
// public folder), so they can only be seen through this permission check:
// the stall that received the order, or an administrator.
require __DIR__ . '/../app/bootstrap.php';
$me = require_role('vendor', 'admin');

$id = get_int('order') ?? 0;
$row = $me['role'] === 'admin'
    ? db_row('SELECT receipt_path FROM vw_vendor_order_queue WHERE order_id = ?', [$id])
    : db_row('SELECT receipt_path FROM vw_vendor_order_queue WHERE order_id = ? AND vendor_id = ?', [$id, $me['vendor_id']]);

$path = $row['receipt_path'] ?? '';
if (!preg_match('#^receipts/[0-9]{8}_[0-9a-f]{24}\.(jpg|png|webp)$#', $path) || !is_file(STORAGE_DIR . '/' . $path)) {
    http_response_code(404);
    exit('Receipt not found.');
}
$types = ['jpg' => 'image/jpeg', 'png' => 'image/png', 'webp' => 'image/webp'];
header('Content-Type: ' . $types[pathinfo($path, PATHINFO_EXTENSION)]);
header('Content-Length: ' . filesize(STORAGE_DIR . '/' . $path));
header('Cache-Control: private, max-age=600');
readfile(STORAGE_DIR . '/' . $path);
