"""Two concurrent PostgreSQL sessions; synthetic fixture only."""
import os
import subprocess
import time
import uuid

BASE = ["psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1"]


def query(sql):
    return subprocess.check_output(BASE + ["-c", sql], text=True).strip()


def session(name):
    return subprocess.Popen(
        BASE,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        env={**os.environ, "PGAPPNAME": name},
    )


def send(proc, sql):
    proc.stdin.write(sql + "\n")
    proc.stdin.flush()


def wait_for(name, condition):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        if query(
            "SELECT EXISTS (SELECT 1 FROM pg_stat_activity "
            f"WHERE application_name='{name}' AND {condition})"
        ) == "t":
            return
        time.sleep(0.1)
    raise RuntimeError(f"Expected session state not observed: {name}, {condition}")


def race(first_id, second_id, expected_error):
    first_id, second_id = str(uuid.UUID(first_id)), str(uuid.UUID(second_id))
    a = session("fixture_race_a")
    b = session("fixture_race_b")
    try:
        send(a, "BEGIN; SET LOCAL neroxa.fixture.role='SUPER_ADMIN';")
        send(a, f"SELECT public.activate_neroxa_contract_and_subscription('{first_id}');")
        wait_for(
            "fixture_race_a",
            "state='idle in transaction' AND query LIKE '%activate_neroxa_contract%'",
        )
        send(b, "BEGIN; SET LOCAL neroxa.fixture.role='SUPER_ADMIN';")
        send(b, "SET LOCAL statement_timeout='20s';")
        send(b, f"SELECT public.activate_neroxa_contract_and_subscription('{second_id}');")
        wait_for("fixture_race_b", "wait_event_type='Lock'")
        send(a, "COMMIT;")
        send(a, "\\q")
        out_a, err_a = a.communicate(timeout=10)
        if a.returncode != 0:
            raise RuntimeError(err_a)
        out_b, err_b = b.communicate(timeout=25)
        if b.returncode == 0 or expected_error not in err_b:
            raise RuntimeError(f"Unexpected concurrent result: {out_b} {err_b}")
        actual = query(
            "SELECT count(DISTINCT s.id),count(b.id),min(s.price),min(b.amount) "
            "FROM public.neroxa_subscriptions s "
            "JOIN public.neroxa_billing_records b ON b.subscription_id=s.id "
            f"WHERE s.contract_id IN ('{first_id}','{second_id}')"
        )
        if actual != "1|1|79.90|229.80":
            raise RuntimeError(f"Unexpected committed billing: {actual}")
    finally:
        for proc in (a, b):
            if proc.poll() is None:
                proc.kill()
                proc.communicate()


def main():
    if os.environ.get("PGHOST") != "127.0.0.1":
        raise RuntimeError("Only the local fixture is permitted")
    if query("SELECT current_database()") != "neroxa_first_payment_fixture":
        raise RuntimeError("Only the synthetic fixture database is permitted")
    first = query("SELECT public.fixture_contract(149.90,79.90)")
    race(first, first, "Somente contratos em rascunho podem ser ativados")
    print("PASS: same contract, concurrent activation, one invoice")

    first = query("SELECT public.fixture_contract(149.90,79.90)")
    second = query(
        "WITH proposal AS (INSERT INTO public.neroxa_proposals "
        "(client_id,plan_id,system_id,status,commercial_model,billing_period,setup_value,recurring_value) "
        "SELECT client_id,plan_id,system_id,'ACCEPTED','SUBSCRIPTION','MONTHLY',setup_value,recurring_value "
        f"FROM public.neroxa_contracts WHERE id='{first}' RETURNING *) "
        "INSERT INTO public.neroxa_contracts "
        "(proposal_id,client_id,plan_id,system_id,setup_value,recurring_value) "
        "SELECT id,client_id,plan_id,system_id,setup_value,recurring_value FROM proposal RETURNING id"
    )
    race(first, second, "fixture_active_plan_unique")
    if query(f"SELECT status FROM public.neroxa_contracts WHERE id='{second}'") != "DRAFT":
        raise RuntimeError("Losing contract was changed")
    print("PASS: distinct contracts for same organization/plan, one invoice")


if __name__ == "__main__":
    main()
