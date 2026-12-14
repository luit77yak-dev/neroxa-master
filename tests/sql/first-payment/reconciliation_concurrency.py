"""Concurrent webhook settlement using synthetic provider responses only."""
from concurrency import query, session, send, wait_for
import os
import uuid


def main():
    if os.environ.get("PGHOST") != "127.0.0.1":
        raise RuntimeError("Only the local fixture is permitted")
    if query("SELECT current_database()") != "neroxa_first_payment_fixture":
        raise RuntimeError("Only the synthetic fixture database is permitted")
    intent = str(uuid.UUID(query(
        "SET neroxa.fixture.role='SUPER_ADMIN'; SELECT fixture_reconciliation.make_intent()"
    ).splitlines()[-1]))
    a = session("fixture_settle_a")
    b = session("fixture_settle_b")
    try:
        send(a, "BEGIN; SET LOCAL neroxa.fixture.role='SUPER_ADMIN';")
        send(a, f"SELECT fixture_reconciliation.pay('{intent}','race-payment');")
        wait_for("fixture_settle_a", "state='idle in transaction' AND query LIKE '%fixture_reconciliation.pay%'")
        send(b, "BEGIN; SET LOCAL neroxa.fixture.role='SUPER_ADMIN';")
        send(b, "SET LOCAL statement_timeout='20s';")
        send(b, f"SELECT fixture_reconciliation.pay('{intent}','race-payment');")
        wait_for("fixture_settle_b", "wait_event_type='Lock'")
        send(a, "COMMIT;")
        send(a, "\\q")
        out_a, err_a = a.communicate(timeout=10)
        if a.returncode != 0 or out_a.strip() != "RECORDED":
            raise RuntimeError(f"Unexpected first settlement: {out_a} {err_a}")
        send(b, "COMMIT;")
        send(b, "\\q")
        out_b, err_b = b.communicate(timeout=25)
        if b.returncode != 0 or out_b.strip() != "ALREADY_RECORDED":
            raise RuntimeError(f"Unexpected second settlement: {out_b} {err_b}")
        actual = query(
            "SELECT count(r.invoice_id),min(b.amount),min(s.price),min(b.status),min(s.status) "
            "FROM fixture_reconciliation.intents t "
            "JOIN fixture_reconciliation.receipts r ON r.intent_id=t.id "
            "JOIN public.neroxa_billing_records b ON b.id=t.invoice_id "
            "JOIN public.neroxa_subscriptions s ON s.id=t.subscription_id "
            f"WHERE t.id='{intent}'"
        )
        if actual != "1|399.80|149.90|PAID|ACTIVE":
            raise RuntimeError(f"Unexpected financial state: {actual}")
        print("PASS: simultaneous duplicate settlement, exactly one receipt")
    finally:
        for proc in (a, b):
            if proc.poll() is None:
                proc.kill()
                proc.communicate()


if __name__ == "__main__":
    main()
