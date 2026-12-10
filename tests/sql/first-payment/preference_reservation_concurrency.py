"""Concurrent checkout reservations; no gateway or external calls."""
import json
import os
import uuid
from concurrency import query, session, send, wait_for


def main():
    if os.environ.get("PGHOST") != "127.0.0.1":
        raise RuntimeError("Only the local fixture is permitted")
    if query("SELECT current_database()") != "neroxa_first_payment_fixture":
        raise RuntimeError("Only the synthetic fixture database is permitted")
    bill = str(uuid.UUID(query(
        "SET neroxa.fixture.role='SUPER_ADMIN'; "
        "SELECT fixture_reconciliation.make_invoice(249.90,149.90)"
    ).splitlines()[-1]))
    org = str(uuid.UUID(query(
        f"SELECT organization_id FROM public.neroxa_billing_records WHERE id='{bill}'"
    )))
    sql = (
        f"SELECT fixture_reconciliation.reserve_preference('{bill}','{org}',"
        "'2026-12-10 12:00:00+00');"
    )
    a = session("fixture_preference_a")
    b = session("fixture_preference_b")
    try:
        send(a, "BEGIN; SET LOCAL neroxa.fixture.role='SUPER_ADMIN';")
        send(a, sql)
        wait_for("fixture_preference_a", "state='idle in transaction' AND query LIKE '%reserve_preference%'")
        send(b, "BEGIN; SET LOCAL neroxa.fixture.role='SUPER_ADMIN';")
        send(b, "SET LOCAL statement_timeout='20s';")
        send(b, sql)
        wait_for("fixture_preference_b", "wait_event_type='Lock'")
        send(a, "COMMIT;")
        send(a, "\\q")
        out_a, err_a = a.communicate(timeout=10)
        if a.returncode != 0 or json.loads(out_a)["state"] != "CLAIMED":
            raise RuntimeError(f"Unexpected first reservation: {out_a} {err_a}")
        send(b, "COMMIT;")
        send(b, "\\q")
        out_b, err_b = b.communicate(timeout=25)
        if b.returncode != 0 or json.loads(out_b)["state"] != "BLOCKED":
            raise RuntimeError(f"Unexpected second reservation: {out_b} {err_b}")
        actual = query(
            "SELECT count(*),min(p.state) FROM fixture_reconciliation.preferences p "
            "JOIN fixture_reconciliation.intents t ON t.id=p.intent_id "
            f"WHERE t.invoice_id='{bill}'"
        )
        if actual != "1|CLAIMED":
            raise RuntimeError(f"Unexpected reservation state: {actual}")
        print("PASS: simultaneous preference reservation grants only one creation claim")
    finally:
        for proc in (a, b):
            if proc.poll() is None:
                proc.kill()
                proc.communicate()


if __name__ == "__main__":
    main()
