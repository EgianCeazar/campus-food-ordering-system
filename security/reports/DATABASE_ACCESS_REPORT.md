# Database Access Security Report

## Status: PASS

## Findings

The checklist asks about Supabase/Firebase row-level security. This project uses MySQL, so the equivalent question is: **what can the web app's database account do?**

`SHOW GRANTS FOR 'app_web'@'localhost'`: only `USAGE` globally, plus 28 grants that are each `EXECUTE ON PROCEDURE …` or `SELECT ON campus_food.vw_…`. No table grants at all.

Live test, connected with the real `app_web` credentials from `config.php`:

| Statement | Result |
|---|---|
| `SELECT password_hash FROM users` | refused: SELECT command denied for table 'users' |
| `UPDATE orders SET total_amount = 1` | refused: UPDATE command denied |
| `DELETE FROM audit_log` | refused: DELETE command denied |
| `CREATE TABLE x (a int)` | refused: CREATE command denied |
| `SELECT LOAD_FILE('C:/Windows/win.ini')` | NULL (no FILE privilege) |
| `CALL sp_update_order_status(4001, 8, 'Completed')` with a customer id | refused by the procedure: "Order not found for your stall." |

Ownership is enforced **inside** the stored procedures (each takes the acting user id and checks it), so even a bug in PHP could not let one user change another's order.

## What's at risk

Low. Even full code execution in PHP would only reach what the procedures allow; the password hashes are readable only through `sp_get_login` by email.

## What's already secure

- Least-privilege account split: `app_web` (procedures + views), `app_report` (4 report views), `dba_backup` (read-only + LOCK TABLES), `dba_admin`.
- Triggers write `audit_log`; `app_web` cannot delete from it.
- Business rules (stock, status order, GCash window) live in the database, not only in PHP.

## Recommendations

None required. Optional: `dba_admin` has the global FILE privilege; if the course demos don't need `LOAD DATA INFILE`/`SELECT … INTO OUTFILE`, revoke it.

## Verification results

Verified live with the probe in the table above.
