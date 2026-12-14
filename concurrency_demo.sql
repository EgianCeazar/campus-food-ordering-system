-- =====================================================================
--  CAMPUS FOOD ORDERING SYSTEM  -  Concurrency Control Demonstration
--  Open TWO (scenario 3: three) query tabs in MySQL Workbench, each is a
--  separate connection = a separate "customer". Run the blocks in the
--  order shown by the step numbers. All demos use the 24/7 kiosk.
-- =====================================================================


-- #####################################################################
-- SCENARIO 1: Two students race for the LAST serving   (FOR UPDATE)
-- Ana and Ben both have the last Ham & Cheese Sandwich in their cart and
-- press Checkout at the same moment.
-- #####################################################################

-- STEP 1 - any tab: setup
USE campus_food;
SET time_zone = '+08:00';
DELETE FROM cart_items WHERE user_id IN (8, 9);
UPDATE menu_items SET stock_qty = 1, is_available = 1 WHERE item_id = 31;  -- 1 sandwich left
CALL sp_add_to_cart(8, 31, 1);     -- Ana
CALL sp_add_to_cart(9, 31, 1);     -- Ben

-- STEP 2 - TAB A (Ana). The demo hook keeps her locks for 10 seconds so
--          the race is visible; in production @demo_delay_seconds is NULL.
USE campus_food;
SET time_zone = '+08:00';
SET @demo_delay_seconds = 10;
SET @pickup = NOW() + INTERVAL 20 MINUTE;
CALL sp_checkout(8, 6, 'gcash', @pickup, @ana_order);
SELECT @ana_order AS ana_order;                -- succeeds after ~10 s

-- STEP 3 - TAB B (Ben), start within 10 seconds of step 2
USE campus_food;
SET time_zone = '+08:00';
SET @pickup = NOW() + INTERVAL 20 MINUTE;
CALL sp_checkout(9, 6, 'gcash', @pickup, @ben_order);
-- Ben's call WAITS (spinning) until Ana's transaction commits, then reads
-- the new stock (0) and fails cleanly:
-- ERROR 1644 (45000): Sorry, an item in your cart is sold out or unavailable.

-- STEP 4 - any tab: only one order was created, stock never went negative
SELECT item_id, item_name, stock_qty FROM menu_items WHERE item_id = 31;
SELECT order_id, user_id, order_status, total_amount
  FROM orders WHERE vendor_id = 6 AND created_at >= NOW() - INTERVAL 5 MINUTE;

-- OPTIONAL - TAB C while Ben is waiting: see who waits for whom
SELECT waiting_pid, waiting_query, blocking_pid, wait_age
  FROM sys.innodb_lock_waits;

-- Why it works: sp_checkout reads the stock with
--     SELECT ... FROM cart_items c JOIN menu_items m ... FOR UPDATE OF m
-- An exclusive row lock means the second reader must wait, and a locking
-- read always sees the latest committed value (0), never an old snapshot.


-- #####################################################################
-- SCENARIO 2: The 15-minute auto-cancel fires just as the vendor confirms
--             the GCash payment                      (FOR UPDATE on orders)
-- #####################################################################

-- STEP 1 - any tab: setup. Ana orders, submits her reference number,
--          and we pretend 16 minutes have passed.
DELETE FROM cart_items WHERE user_id = 8;
CALL sp_add_to_cart(8, 29, 1);
SET @pickup = NOW() + INTERVAL 30 MINUTE;
CALL sp_checkout(8, 6, 'gcash', @pickup, @race_order);
CALL sp_submit_gcash(@race_order, 8, '5550001112223', '09181000008', NULL);
UPDATE orders SET created_at = NOW() - INTERVAL 16 MINUTE WHERE order_id = @race_order;
SELECT @race_order AS race_order;              -- note the number for step 2

-- STEP 2 - TAB A (vendor Marco, user 7) opens the order to confirm it.
--          These are the same statements sp_confirm_gcash runs, typed one
--          by one so the transaction stays open while he checks his phone.
SET @o = 0;          -- <-- put the race_order number here
START TRANSACTION;
SELECT o.order_status, p.payment_status, p.gcash_ref_no
  FROM orders o JOIN payments p ON p.order_id = o.order_id
 WHERE o.order_id = @o
   FOR UPDATE OF o, p;                         -- Pending / Pending: lock taken

-- STEP 3 - TAB B: the scheduled job runs now (normally the event does this)
CALL sp_auto_cancel_unpaid(@cancelled);
-- ...WAITS, because the order row is locked by the vendor

-- STEP 4 - TAB A: Marco confirms and commits
UPDATE payments SET payment_status = 'Paid', paid_at = NOW(), verified_by = 7
 WHERE order_id = @o;
COMMIT;

-- STEP 5 - TAB B: the job continues, re-reads the order under lock, sees it
--          is now PAID and skips it instead of cancelling a paid order
SELECT @cancelled AS orders_auto_cancelled;    -- 0
SELECT order_id, order_status, payment_status FROM vw_customer_orders WHERE order_id = @race_order;

-- (Reverse the order of steps 2 and 3 and the job wins instead: the order
--  is cancelled, and sp_confirm_gcash then refuses with "Order was already
--  cancelled. If money was received, refund the customer.")


-- #####################################################################
-- SCENARIO 3: Admin closes a stall while checkouts are running
--             (FOR SHARE vs exclusive lock)
-- #####################################################################

-- STEP 1 - TAB A and TAB B: two checkouts hold a SHARED lock on the stall.
--          Shared locks do not block each other: both succeed at once.
START TRANSACTION;
SELECT stall_name, is_open FROM vendors WHERE vendor_id = 6 FOR SHARE;

-- STEP 2 - TAB C (admin Elena, user 1): close the stall
CALL sp_set_stall_open(6, 1, 0);
-- ...WAITS: closing needs an EXCLUSIVE lock, which conflicts with the
-- shared locks still held by the running checkouts

-- STEP 3 - TAB A, then TAB B: the checkouts finish
COMMIT;
-- after the last COMMIT, Tab C's update goes through immediately

-- STEP 4 - any tab: new checkouts are now refused; then reopen the stall
CALL sp_add_to_cart(11, 30, 1);
SET @pickup = NOW() + INTERVAL 20 MINUTE;
CALL sp_checkout(11, 6, 'cash', @pickup, @x);
-- ERROR 1644 (45000): This stall is closed right now.
CALL sp_set_stall_open(6, 1, 1);
DELETE FROM cart_items WHERE user_id = 11;


-- #####################################################################
-- DEADLOCK PREVENTION (explanation, nothing to run)
-- Every procedure locks tables in one fixed order:
--     users -> vendors -> orders -> payments -> menu_items
-- Two transactions that lock in the same order can make each other WAIT,
-- but can never wait for each other in a circle, which is what a
-- deadlock is. If InnoDB ever does report one (error 1213), the PHP code
-- simply retries the call once.
-- #####################################################################
