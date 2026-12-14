# File Uploads Security Report

## Status: LOW

## Findings

One upload: the optional GCash receipt screenshot (`order.php` → `save_receipt_upload()`).

- Size limit enforced on the server (3 MB from `config.php`), plus PHP's `upload_max_filesize`.
- Type checked by **content** with `getimagesize()` (JPEG, PNG or WebP only), not by the extension or the browser's MIME type. Live: a PHP file named `shell.php.jpg` with `Content-Type: image/jpeg` → refused.
- Renamed on the server to `receipts/YYYYMMDD_<24 random hex>.<ext>`; the original name is never used.
- Stored in `web/storage/receipts/`, **outside** the document root, so it can never be executed or fetched directly.
- Served only by `receipt.php` after a role + ownership check, with a fixed `Content-Type` from the extension, `nosniff`, and a path regex.

Remaining (LOW): the image is stored as uploaded, not re-encoded, so a crafted "polyglot" file that is both a valid image and something else would be kept. Because it is never executed, never served from the public folder, and always sent with a fixed image type and nosniff, there is no known way to use it here. The checklist's "separate domain/bucket" item does not apply to a single-server school project.

## What's at risk

Low: storage use (each receipt up to 3 MB) and the polyglot case above.

## What's already secure

- Magic-byte type check, random names, outside docroot, permission-checked download, size limit.

## Recommendations

Optional: re-encode receipts with GD (`imagecreatefromstring` → `imagejpeg`) to strip metadata and anything hidden. Left out because it needs the GD extension, which the setup guide doesn't require.

## Verification results

Disguised-PHP upload refused in the probe; receipt URL for another stall's order returns 404.
