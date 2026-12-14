-- =====================================================================
--  CAMPUS FOOD ORDERING SYSTEM  -  Demonstration Queries
--  Run AFTER campus_food.sql. Several statements below are SUPPOSED to
--  fail (they demonstrate error handling), so either run them one at a
--  time in MySQL Workbench, or run the whole file with:
--      mysql -u root -p --force --table campus_food < demo_queries.sql
--  Demos use the 24/7 kiosk (stall 6) so they work at any hour.
-- =====================================================================
USE campus_food;
SET NAMES utf8mb4 COLLATE utf8mb4_0900_ai_ci;
SET time_zone = '+08:00';

-- =====================================================================
-- IV-A. MULTI-TABLE QUERIES
-- =====================================================================

-- A1. INNER JOIN (5 tables): itemized receipt of the latest completed order
SELECT o.order_id, o.created_at, u.full_name AS customer, v.stall_name,
       m.item_name, oi.quantity, oi.unit_price, oi.line_total,
       o.total_amount, p.method, p.payment_status
  FROM orders o
 INNER JOIN users       u  ON u.user_id   = o.user_id
 INNER JOIN vendors     v  ON v.vendor_id = o.vendor_id
 INNER JOIN order_items oi ON oi.order_id = o.order_id
 INNER JOIN menu_items  m  ON m.item_id   = oi.item_id
 INNER JOIN payments    p  ON p.order_id  = o.order_id
 WHERE o.order_id = (SELECT MAX(order_id) FROM orders WHERE order_status = 'Completed');

-- A2. LEFT JOIN: every menu item with servings sold in the last 7 days,
--     INCLUDING items that sold nothing (they show 0)
SELECT v.stall_name, m.item_name,
       COALESCE(SUM(oi.quantity), 0) AS sold_last_7_days
  FROM menu_items m
  JOIN vendors v ON v.vendor_id = m.vendor_id
  LEFT JOIN (order_items oi
             INNER JOIN orders o ON o.order_id = oi.order_id
                                AND o.order_status = 'Completed'
                                AND o.created_at >= CURDATE() - INTERVAL 7 DAY)
         ON oi.item_id = m.item_id
 GROUP BY v.stall_name, m.item_name
 ORDER BY sold_last_7_days ASC, v.stall_name
 LIMIT 10;
-- (the date/status filter sits inside the joined group, so a menu item
--  with no qualifying sales still appears, with 0)

-- A3. RIGHT JOIN: every customer and their number of orders this week,
--     including customers who did not order at all
SELECT u.user_id, u.full_name, COUNT(o.order_id) AS orders_this_week
  FROM orders o
 RIGHT JOIN users u ON u.user_id = o.user_id
                   AND o.created_at >= CURDATE() - INTERVAL 7 DAY
 WHERE u.role = 'customer'
 GROUP BY u.user_id, u.full_name
 ORDER BY orders_this_week ASC
 LIMIT 10;

-- =====================================================================
-- IV-B. SUBQUERIES
-- =====================================================================

-- B1. Single-row subquery: completed orders larger than the average order
SELECT order_id, total_amount
  FROM orders
 WHERE order_status = 'Completed'
   AND total_amount > (SELECT AVG(total_amount) FROM orders WHERE order_status = 'Completed')
 ORDER BY total_amount DESC
 LIMIT 5;

-- B2. Correlated subquery: items priced above their own stall's average
SELECT v.stall_name, m.item_name, m.price
  FROM menu_items m
  JOIN vendors v ON v.vendor_id = m.vendor_id
 WHERE m.price > (SELECT AVG(m2.price) FROM menu_items m2 WHERE m2.vendor_id = m.vendor_id)
 ORDER BY v.stall_name, m.price DESC;

-- B3. Multi-row subquery (IN): "watch list" for the admin - customers with
--     at least one unclaimed cash order in the last 30 days
SELECT u.user_id, u.full_name, fn_unclaimed_cash_count(u.user_id) AS unclaimed_30d
  FROM users u
 WHERE u.user_id IN (SELECT o.user_id
                       FROM orders o
                       JOIN payments p ON p.order_id = o.order_id
                      WHERE o.order_status = 'Unclaimed'
                        AND p.method = 'cash'
                        AND o.updated_at >= NOW() - INTERVAL 30 DAY)
 ORDER BY unclaimed_30d DESC, u.full_name;

-- B3b. Multi-row subquery (> ALL): items priced higher than EVERY item at
--      the Sip & Snack Kiosk
SELECT v.stall_name, m.item_name, m.price
  FROM menu_items m
  JOIN vendors v ON v.vendor_id = m.vendor_id
 WHERE m.price > ALL (SELECT price FROM menu_items WHERE vendor_id = 4)
 ORDER BY m.price DESC
 LIMIT 8;

-- B4. Multi-row subquery in FROM (derived table): top spender per stall
SELECT t.stall_name, t.full_name, t.total_spent
  FROM (SELECT v.stall_name, u.full_name, SUM(o.total_amount) AS total_spent,
               RANK() OVER (PARTITION BY v.vendor_id ORDER BY SUM(o.total_amount) DESC) AS rnk
          FROM orders o
          JOIN users u   ON u.user_id   = o.user_id
          JOIN vendors v ON v.vendor_id = o.vendor_id
         WHERE o.order_status = 'Completed'
         GROUP BY v.vendor_id, v.stall_name, u.user_id, u.full_name) t
 WHERE t.rnk = 1;

-- B5. Money check: payments that do not match their order total (should be empty)
SELECT p.order_id, p.amount, o.total_amount
  FROM payments p JOIN orders o ON o.order_id = p.order_id
 WHERE p.amount <> (SELECT SUM(oi.line_total) FROM order_items oi WHERE oi.order_id = p.order_id);

-- =====================================================================
-- IV-C. TRANSACTIONS
-- =====================================================================

-- C1. Manual transaction ending in ROLLBACK: nothing is kept.
SELECT item_id, item_name, stock_qty FROM menu_items WHERE item_id = 29;   -- before
START TRANSACTION;
    UPDATE menu_items SET stock_qty = stock_qty - 2 WHERE item_id = 29;
    INSERT INTO orders (user_id, vendor_id, total_amount, pickup_time)
    VALUES (11, 6, 70.00, NOW() + INTERVAL 30 MINUTE);
    SELECT item_id, stock_qty FROM menu_items WHERE item_id = 29;          -- reduced inside the transaction
ROLLBACK;
SELECT item_id, item_name, stock_qty FROM menu_items WHERE item_id = 29;   -- back to the original value

-- C2. The real checkout transaction (sp_checkout): order + order lines +
--     stock deduction + payment record + cart cleanup, all or nothing.
--     Ana Reyes (user 8) orders from the 24/7 kiosk and pays with GCash.
CALL sp_add_to_cart(8, 29, 2);      -- 2x Pork Siopao
CALL sp_add_to_cart(8, 32, 1);      -- 1x Canned Coffee
SELECT * FROM vw_customer_cart WHERE user_id = 8;
SET @pickup = NOW() + INTERVAL 20 MINUTE;
CALL sp_checkout(8, 6, 'gcash', @pickup, @ana_order);
SELECT @ana_order AS new_order_id;
SELECT * FROM vw_order_receipt WHERE order_id = @ana_order;
SELECT item_id, item_name, stock_qty FROM menu_items WHERE item_id IN (29, 32);

-- C3. A failing checkout rolls back completely: Ana's cart is empty now.
CALL sp_checkout(8, 6, 'gcash', @pickup, @fail_order);
-- ERROR 1644 (45000): Your cart has no items from this stall.

-- =====================================================================
-- IV-D. VIEWS AND STORED PROCEDURES
-- =====================================================================

-- D1. Security view: profile without the password hash
SELECT * FROM vw_user_profile WHERE user_id IN (8, 9, 10, 13);

-- D2. Reporting views
SELECT * FROM vw_report_best_sellers WHERE rank_in_stall <= 3 ORDER BY vendor_id, rank_in_stall;
SELECT * FROM vw_report_peak_hours ORDER BY total_orders DESC LIMIT 5;
SELECT * FROM vw_report_stall_revenue WHERE sales_date = CURDATE() - INTERVAL 1 DAY;
SELECT * FROM vw_report_no_show_rate;

-- D3. GCash payment flow (parameterized procedures, defined with DELIMITER)
CALL sp_submit_gcash(@ana_order, 8, '1029384756123', '09181000008', 'uploads/receipts/ana_1.jpg');
SELECT * FROM vw_vendor_order_queue WHERE vendor_id = 6;
CALL sp_confirm_gcash(@ana_order, 7);                   -- Marco (vendor of stall 6) confirms
CALL sp_update_order_status(@ana_order, 7, 'Preparing');
CALL sp_update_order_status(@ana_order, 7, 'Ready');
CALL sp_update_order_status(@ana_order, 7, 'Completed');
SELECT order_id, order_status, method, payment_status, gcash_ref_no FROM vw_customer_orders WHERE order_id = @ana_order;

-- D4. Cash flow: Ben Santos (9) pays cash at pickup and gets change
CALL sp_add_to_cart(9, 31, 1);      -- Ham & Cheese Sandwich, PHP 45
SET @pickup = NOW() + INTERVAL 15 MINUTE;
CALL sp_checkout(9, 6, 'cash', @pickup, @ben_order);
CALL sp_update_order_status(@ben_order, 7, 'Preparing');   -- cash orders can be cooked right away
CALL sp_update_order_status(@ben_order, 7, 'Ready');
CALL sp_collect_cash(@ben_order, 7, 100.00, @change);
SELECT @ben_order AS order_id, @change AS change_due;

-- =====================================================================
-- IV-E. TRIGGERS AND ERROR HANDLING  (every CALL below is meant to FAIL)
-- =====================================================================

-- E1. Life-cycle trigger: a completed order cannot go back to Preparing
CALL sp_update_order_status(@ana_order, 7, 'Preparing');
-- ERROR 1644 (45000): Invalid status change: Completed to Preparing.

-- E2. Pay-first rule: an unpaid GCash order cannot be prepared
CALL sp_add_to_cart(11, 33, 1);
SET @pickup = NOW() + INTERVAL 20 MINUTE;
CALL sp_checkout(11, 6, 'gcash', @pickup, @unpaid_order);
CALL sp_update_order_status(@unpaid_order, 7, 'Preparing');
-- ERROR 1644 (45000): GCash orders must be paid before preparation can start.

-- E3. A GCash reference number can only be used once (UNIQUE + handler)
CALL sp_submit_gcash(@unpaid_order, 11, '1029384756123', '09181000011', NULL);
-- ERROR 1644 (45000): This GCash reference number has already been used.

-- E4. No-show penalty: Juan (10) has 3 unclaimed cash orders in 30 days
SELECT user_id, full_name, unclaimed_cash_30d, cash_allowed FROM vw_user_profile WHERE user_id = 10;
CALL sp_add_to_cart(10, 30, 1);
SET @pickup = NOW() + INTERVAL 20 MINUTE;
CALL sp_checkout(10, 6, 'cash', @pickup, @juan_order);
-- ERROR 1644 (45000): Cash ordering suspended: 3 unclaimed orders in 30 days. Please pay via GCash.
CALL sp_checkout(10, 6, 'gcash', @pickup, @juan_order);    -- GCash still works
SELECT @juan_order AS juan_gcash_order;

-- E5. Admin lifts Juan's penalty (audited)
CALL sp_lift_penalty(10, 1);
SELECT user_id, unclaimed_cash_30d, cash_allowed FROM vw_user_profile WHERE user_id = 10;

-- E6. Anti-hoarding limits
CALL sp_add_to_cart(12, 30, 11);
-- ERROR 1644 (45000): You can order at most 10 of the same item.

-- E7. Same-day ordering only
CALL sp_add_to_cart(12, 30, 1);
SET @tomorrow = NOW() + INTERVAL 1 DAY;
CALL sp_checkout(12, 6, 'cash', @tomorrow, @x);
-- ERROR 1644 (45000): Pickup must be today (same-day ordering only).

-- E8. CHECK constraint: price must be positive (handler turns error 3819 into a message)
CALL sp_update_menu_item(29, 7, -5.00, NULL);
-- ERROR 1644 (45000): Price must be greater than zero.

-- E9. Customer cancels a Pending order: stock is returned, payment voided
SELECT stock_qty FROM menu_items WHERE item_id = 33;
CALL sp_cancel_order(@unpaid_order, 11, 'Wrong order');
SELECT stock_qty FROM menu_items WHERE item_id = 33;
CALL sp_cancel_order(@ana_order, 8, 'Too late');
-- ERROR 1644 (45000): Only Pending orders can be cancelled (preparation has already started).

-- E10. The audit log is append-only
UPDATE audit_log SET new_value = 'tampered' WHERE log_id = 1;
-- ERROR 1644 (45000): The audit log is append-only and cannot be modified.

-- E11. AFTER triggers wrote the history of everything above
CALL sp_update_menu_item(29, 7, 38.00, NULL);              -- price change -> audited
SELECT changed_at, table_name, record_id, action, old_value, new_value, changed_by_name
  FROM vw_audit_trail ORDER BY log_id;

-- =====================================================================
-- V-A. BACKUP AND RECOVERY  (run in a terminal, not inside mysql)
-- =====================================================================
-- Full backup: tables + data + procedures/functions + triggers + events,
-- consistent snapshot without locking the tables (InnoDB):
--   mysqldump -u dba_backup -p --single-transaction --routines --triggers --events
--             --no-tablespaces --databases campus_food > campus_food_backup_2026-12-14.sql
--
-- Restore (the dump contains CREATE DATABASE / USE because of --databases):
--   mysql -u root -p < campus_food_backup_2026-12-14.sql
--
-- Note: database accounts live in the mysql system schema, not in
-- campus_food; re-create them by running section 7 of campus_food.sql.

-- =====================================================================
-- V-B. CONCURRENCY CONTROL  ->  see concurrency_demo.sql (two sessions)
-- =====================================================================

-- =====================================================================
-- V-C. DATA IMPORT / EXPORT
-- secure_file_priv decides which folder MySQL may read/write:
SHOW VARIABLES LIKE 'secure_file_priv';
-- Default on Windows: C:\ProgramData\MySQL\MySQL Server 8.0\Uploads\
-- Copy new_menu_items.csv there before running C1.
-- =====================================================================

-- C1. IMPORT: a stall sends its new menu as a CSV at the start of term.
--     Load into a staging table first, check it, then insert valid rows.
DROP TEMPORARY TABLE IF EXISTS stg_menu_import;
CREATE TEMPORARY TABLE stg_menu_import (
    stall_name      VARCHAR(80),
    category_name   VARCHAR(50),
    item_name       VARCHAR(80),
    description     VARCHAR(255),
    price           DECIMAL(8,2),
    daily_servings  INT
);

LOAD DATA INFILE 'C:/ProgramData/MySQL/MySQL Server 8.0/Uploads/new_menu_items.csv'
INTO TABLE stg_menu_import
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\r\n'
IGNORE 1 LINES
(stall_name, category_name, item_name, description, price, daily_servings);

-- Rows that would be rejected (unknown stall/category, bad price, duplicate)
SELECT s.*,
       CASE WHEN v.vendor_id IS NULL   THEN 'Unknown stall'
            WHEN c.category_id IS NULL THEN 'Unknown category'
            WHEN s.price IS NULL OR s.price <= 0 THEN 'Invalid price'
            ELSE 'Item already on the menu' END AS problem
  FROM stg_menu_import s
  LEFT JOIN vendors    v ON v.stall_name    = s.stall_name
  LEFT JOIN categories c ON c.category_name = s.category_name
 WHERE v.vendor_id IS NULL OR c.category_id IS NULL OR s.price IS NULL OR s.price <= 0
    OR EXISTS (SELECT 1 FROM menu_items m WHERE m.vendor_id = v.vendor_id AND m.item_name = s.item_name);

-- Insert the valid rows
INSERT INTO menu_items (vendor_id, category_id, item_name, description, price, daily_servings, stock_qty)
SELECT v.vendor_id, c.category_id, s.item_name, s.description, s.price, s.daily_servings, s.daily_servings
  FROM stg_menu_import s
  JOIN vendors    v ON v.stall_name    = s.stall_name
  JOIN categories c ON c.category_name = s.category_name
 WHERE s.price > 0
   AND NOT EXISTS (SELECT 1 FROM menu_items m WHERE m.vendor_id = v.vendor_id AND m.item_name = s.item_name);
SELECT ROW_COUNT() AS items_imported;

-- C2. EXPORT: yesterday's sales per stall for the cafeteria office
--     (header row first; the target file must not exist yet)
SELECT 'sales_date', 'stall_name', 'completed_orders', 'gcash_sales', 'cash_sales', 'total_sales'
UNION ALL
SELECT sales_date, stall_name, completed_orders, gcash_sales, cash_sales, total_sales
  FROM vw_report_stall_revenue
 WHERE sales_date = CURDATE() - INTERVAL 1 DAY
INTO OUTFILE 'C:/ProgramData/MySQL/MySQL Server 8.0/Uploads/stall_sales_report.csv'
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\r\n';

-- =====================================================================
-- V-D. EXTRA DBA FEATURES
-- =====================================================================

-- D1. Indexes: one stall's completed orders this week, without and with indexes
--     ("before": the hint makes MySQL ignore both secondary indexes)
EXPLAIN SELECT order_id, order_status, created_at
  FROM orders IGNORE INDEX (idx_orders_vendor_queue, idx_orders_status_created)
 WHERE vendor_id = 2 AND order_status = 'Completed' AND created_at >= CURDATE() - INTERVAL 7 DAY;
-- type = ALL, rows = ~4,000 -> full table scan of every order

EXPLAIN SELECT order_id, order_status, created_at
  FROM orders
 WHERE vendor_id = 2 AND order_status = 'Completed' AND created_at >= CURDATE() - INTERVAL 7 DAY;
-- type = range, key = idx_orders_vendor_queue, rows = ~150, "Using index"
-- -> reads only the matching rows, straight from the index

SHOW INDEX FROM orders;

-- D2. Scheduled events
SHOW EVENTS FROM campus_food;
CALL sp_auto_cancel_unpaid(@n);   SELECT @n AS orders_auto_cancelled_now;

-- D3. Accounts and privileges
SHOW GRANTS FOR 'app_web'@'localhost';
SHOW GRANTS FOR 'app_report'@'localhost';
-- Logged in as app_web, this is refused (no direct table access):
--   SELECT * FROM campus_food.users;
--   ERROR 1142 (42000): SELECT command denied to user 'app_web'@'localhost' for table 'users'
