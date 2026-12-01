"""Focal concurrency proof, only the existing disposable CI PostgreSQL container."""

import json
import os
from pathlib import Path
import re
import subprocess
import time
import uuid


def require(condition, label):
    if not condition:
        raise RuntimeError(label)


container = os.environ.get("FIXTURE_CONTAINER", "")
require(os.environ.get("GITHUB_ACTIONS") == "true", "CI_ONLY")
require(re.fullmatch(r"[a-f0-9]{64}", container), "INVALID_CONTAINER")
image = subprocess.check_output(
    ["docker", "inspect", "-f", "{{.Config.Image}}", container], text=True, timeout=10
).strip()
require(image == "postgres:17", "WRONG_IMAGE")


def command(name, sql):
    return [
        "docker", "exec", "-e", "PGAPPNAME=" + name, container,
        "psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=verbose",
        "-U", "fixture_root", "-d", "postgres", "-c", sql,
    ]


def run(sql):
    result = subprocess.run(command("orders-probe", sql), capture_output=True, text=True, timeout=20)
    require(result.returncode == 0, "FIXTURE_SQL_FAILED: " + result.stderr[:600])
    return result.stdout.strip()


def literal(value):
    return "'" + value.replace("'", "''") + "'"


def core(operation, payload):
    return "SELECT private.neroxa_orders_live_core_v1(" + literal(operation) + "," + literal(json.dumps(payload)) + "::jsonb)"


def reverse(payload):
    return "SELECT private.neroxa_orders_reverse_core_v1(" + literal(json.dumps(payload)) + "::jsonb)"


def wait_until(predicate, label, seconds=5):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.08)
    raise RuntimeError(label)


def receipt(result):
    rows = [line for line in result.splitlines() if line.startswith("{")]
    require(len(rows) == 1, "EXPECTED_SINGLE_RECEIPT")
    return json.loads(rows[0])


def race(label, first, second, deny=None):
    # A holds its actual mutation locks until commit; B must demonstrably wait on A.
    # No artificial locks replace the candidate's own locking behavior.
    name_a = "orders-race-a"
    name_b = "orders-race-b"
    processes = []
    try:
        a = subprocess.Popen(
            command(name_a, "BEGIN; SET LOCAL statement_timeout='15s'; " + first + "; SELECT pg_sleep(8); COMMIT;"),
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        processes.append(a)
        wait_until(
            lambda: run("SELECT count(*) FROM pg_stat_activity WHERE application_name='orders-race-a' AND wait_event='PgSleep'") == "1",
            label + "_FIRST_NOT_HOLDING",
        )
        b = subprocess.Popen(
            command(name_b, "BEGIN; SET LOCAL statement_timeout='15s'; " + second + "; COMMIT;"),
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        processes.append(b)
        wait_until(
            lambda: run(
                "SELECT count(*) FROM pg_stat_activity b JOIN pg_stat_activity a "
                "ON a.pid=ANY(pg_blocking_pids(b.pid)) "
                "WHERE b.application_name='orders-race-b' AND a.application_name='orders-race-a' "
                "AND b.wait_event_type='Lock'"
            ) == "1",
            label + "_NO_OBSERVED_CONTENTION",
        )
        a_out, a_err = a.communicate(timeout=20)
        b_out, b_err = b.communicate(timeout=20)
        require(a.returncode == 0, label + "_FIRST_FAILED: " + a_err[:500])
        if deny is not None:
            require(b.returncode != 0 and deny in b_err, label + "_WRONG_DENIAL: " + b_err[:500])
            return receipt(a_out), None
        require(b.returncode == 0, label + "_SECOND_FAILED: " + b_err[:500])
        return receipt(a_out), receipt(b_out)
    finally:
        for proc in processes:
            if proc.poll() is None:
                proc.kill()
                proc.communicate()


require(run("SELECT current_database()||':'||current_user||':'||(current_setting('server_version_num')::int/10000)::text") == "postgres:fixture_root:17", "WRONG_TARGET")
require(run("SELECT count(*) FROM public.neroxa_billing_records") == "0", "NONEMPTY_FIXTURE")
run(Path(__file__).with_name("orders-concurrency-fixture.sql").read_text())
bill = str(uuid.UUID(run("SELECT id FROM public.neroxa_billing_records")))
period_sql = "SELECT current_period_start::text||':'||current_period_end::text FROM public.neroxa_subscriptions"
period = run(period_sql)
payload = {"billing_id": bill, "merchant_id": "456", "application_id": "789"}
a, b = race("RESERVE", core("reserve", payload), core("reserve", payload))
intent = str(uuid.UUID(a["id"]))
require(a == b and a["state"] == "RESERVED", "RESERVE_RECEIPT_MISMATCH")
require(run("SELECT count(*) FROM private.neroxa_orders_live_intents_v1") == "1", "DUPLICATE_INTENT")
require(run("SELECT count(*) FROM public.neroxa_audit_logs WHERE action='GATEWAY_INTENT_RESERVED'") == "1", "DUPLICATE_RESERVE_AUDIT")
print("ORDERS_CONCURRENT_RESERVE=PASS; BLOCKING_OBSERVED=PASS", flush=True)

claim = core("claim", {"id": intent})
a, _ = race("CLAIM", claim, claim, "22023: Order already claimed")
require(a["state"] == "CREATING", "CLAIM_RECEIPT_MISMATCH")
print("ORDERS_CONCURRENT_CLAIM=PASS; SINGLE_WINNER=PASS", flush=True)

order = "ORD01KS5AJ6HTK2HRQ3XJ3C2JCKP9"
payment = "PAY01J67CQQH5904WDBVZEM4JMEP3"
receipt(run(core("attach", {"id": intent, "order_id": order})))
proof = {
    "id": intent, "order_id": order, "payment_id": payment,
    "merchant_id": "456", "application_id": "789", "amount_cents": 9900,
}
confirm = core("confirm-observed", {**proof, "evidence": "ORDERS_PROCESSED_ACCREDITED"})
a, b = race("CONFIRM", confirm, confirm)
require(a["changed"] is True and b["changed"] is False and a["audit_id"] == b["audit_id"], "CONFIRM_RECEIPT_MISMATCH")
require(run("SELECT count(*) FROM public.neroxa_billing_records WHERE status='PAID' AND gateway_payment_id=" + literal(payment)) == "1", "DUPLICATE_PAYMENT")
require(run("SELECT count(*) FROM public.neroxa_audit_logs WHERE action='GATEWAY_PAYMENT_CONFIRMED'") == "1", "DUPLICATE_CONFIRM_AUDIT")
require(run("SELECT status::text FROM public.neroxa_subscriptions") == "ACTIVE" and run(period_sql) == period, "PERIOD_CHANGED_TWICE")
paid_at = run("SELECT paid_at::text FROM public.neroxa_billing_records")
print("ORDERS_CONCURRENT_CONFIRM=PASS; AUDIT_ONCE=PASS; FIRST_PERIOD_STABLE=PASS", flush=True)

refund = reverse({**proof, "reason": "FULL_REFUND"})
a, _ = race("REVERSAL_CONFIRM", refund, confirm, "22023: Orders financial review required")
require(a["changed"] is True and a["state"] == "REVIEW_REQUIRED", "REVERSAL_RECEIPT_MISMATCH")
require(run("SELECT status::text FROM public.neroxa_billing_records") == "REFUNDED", "REFUND_NOT_TERMINAL")
require(run("SELECT status::text FROM public.neroxa_subscriptions") == "PAUSED", "SUBSCRIPTION_NOT_PAUSED")
require(run("SELECT paid_at::text FROM public.neroxa_billing_records") == paid_at and run(period_sql) == period, "REVERSAL_REWROTE_BOOKING")
print("ORDERS_CONCURRENT_REVERSAL_CONFIRM=PASS; REACTIVATION_DENIED=PASS", flush=True)

a, b = race("REVERSAL_REPLAY", refund, refund)
require(a["changed"] is False and b["changed"] is False and a["audit_id"] == b["audit_id"], "REVERSAL_REPLAY_MISMATCH")
require(run("SELECT count(*) FROM private.neroxa_orders_finance_holds_v1") == "1", "DUPLICATE_HOLD")
require(run("SELECT count(*) FROM public.neroxa_audit_logs WHERE action='ORDERS_REVERSAL_REVIEW'") == "1", "DUPLICATE_REVERSAL_AUDIT")
print("ORDERS_CONCURRENT_REVERSAL_REPLAY=PASS; HOLD_ONCE=PASS", flush=True)
print("ORDERS_CONCURRENCY_FOCAL=PASS; COMMERCIAL_SQL_EXECUTED=NO", flush=True)
