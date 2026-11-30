-- Reviewed, sandbox-only correction. Never run on the commercial database.
-- Original main application 441409778419861; verified test application 768717810156371.
-- Operator supplied GET HTTP 200 for ORDTST01M8PMGRPVWB7PJ1M3MMCDXSXF,
-- external_reference 9346fc3f-64a8-4e6f-bc17-59f311699b10, merchant 3889434290,
-- amount 99.00 BRL, status created, no transactions. No order or payment write here.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '5s';
DO $repair$
DECLARE n integer;
BEGIN
  IF current_database() <> 'postgres'
     OR private.neroxa_orders_test_identity_v1() IS DISTINCT FROM 'ectpwklbhgxysccjhbhe' THEN
    RAISE EXCEPTION 'Sandbox identity mismatch';
  END IF;
  UPDATE private.neroxa_orders_test_intents_v1
  SET application_id = '768717810156371'
  WHERE id = '9346fc3f-64a8-4e6f-bc17-59f311699b10'::uuid
    AND billing_id = '4bc7c033-9d09-4627-aff7-f7feed2dcc61'::uuid
    AND merchant_id = '3889434290'
    AND application_id = '441409778419861'
    AND amount_cents = 9900
    AND state = 'CREATING'
    AND order_id IS NULL AND payment_id IS NULL AND observed_at IS NULL;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n <> 1 THEN
    RAISE EXCEPTION 'Expected exactly one unlinked intent; no retry';
  END IF;
END
$repair$;
COMMIT;
