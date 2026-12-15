"""Actual React components + private TS adapter + reviewed SQL; synthetic HTTP/auth."""
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright, expect

bundle = Path(sys.argv[1])
container = os.environ["PG_CONTAINER"]
assert re.fullmatch("[a-f0-9]{12,64}", container)
cid = "70000000-0000-4000-8000-000000000099"
org = "30000000-0000-4000-8000-000000000001"
master = "https://master.neroxa.ia.br"
portal = "https://propostas.neroxa.ia.br"
sqltest = Path("reviews/promissao-signature-pg/signature.test.sql").read_text()
def literal(s):
    return "'" + str(s).replace("'", "''") + "'"
def psql(statement):
    r = subprocess.run(["docker", "exec", "-i", container, "psql", "-X", "-qAt", "-U", "postgres", "-v", "ON_ERROR_STOP=1"], input=statement, text=True, capture_output=True, timeout=20)
    if r.returncode:
        raise RuntimeError(r.stderr[:1500])
    return r.stdout.strip()
def scalar(statement):
    return json.loads(psql(statement))
# Stop the approved test immediately before synthetic issuance. Retain instrument and lease.
anchor = "SET SESSION AUTHORIZATION neroxa_promissao_runtime;\nSELECT public.lab_denied('SELECT neroxa_promissao_transport.issue_reviewed_contract(public.fixture_claims()||"
assert sqltest.count(anchor) == 1
psql(sqltest.split(anchor, 1)[0])
assert scalar("SELECT to_jsonb(signature_status) FROM public.neroxa_contracts") == "NOT_SENT"
approval_start = "INSERT INTO neroxa_preacceptance.signature_authorizations\n"
approval_end = " v(stage,actor_id,session_id);"
assert sqltest.count(approval_start) == sqltest.count(approval_end) == 1
approvals = approval_start + sqltest.split(approval_start, 1)[1].split(approval_end, 1)[0] + approval_end
assert "INSERT INTO neroxa_preacceptance.signature_stage_authorizations" in approvals
assert "SET SESSION AUTHORIZATION" not in approvals
ops = {
    "issue_reviewed_contract":1,
    "review_customer_signature":2,
    "sign_customer_contract":2,
    "review_provider_signature":1,
    "sign_provider_contract":1,
}
files = {"/" + p.relative_to(bundle).as_posix():p for p in bundle.rglob("*") if p.is_file()}
index = [p for p in files.values() if p.name == "index.html"]
assert len(index) == 1
for path in ("/", "/issue", "/assinar-contrato"):
    files[path] = index[0]
calls = []
blocked = []
errors = []
lost = [False]
def handler(route, actor):
    req = route.request
    u = urlparse(req.url)
    expected_host = "master.neroxa.ia.br" if actor == 1 else "propostas.neroxa.ia.br"
    if u.scheme != "https" or u.netloc != expected_host:
        blocked.append(req.url)
        route.abort()
        return
    if req.method == "GET" and u.path in files:
        p = files[u.path]
        route.fulfill(status=200, content_type={".html":"text/html", ".js":"text/javascript", ".css":"text/css"}.get(p.suffix,"application/octet-stream"), body=p.read_bytes())
        return
    if req.method == "GET" and u.path == "/favicon.ico":
        route.fulfill(status=204, body="")
        return
    if u.path != "/__signature_lab" or req.method != "POST":
        blocked.append(req.url)
        route.abort()
        return
    assert req.headers.get("origin") == "https://" + expected_host
    assert req.headers.get("authorization") == "Bearer synthetic-signature-" + str(actor)
    packet = req.post_data_json
    m = re.fullmatch(r"select neroxa_promissao_transport\.([a-z_]+)\(\$1::jsonb,\$2::uuid,\$3::uuid,\$4::jsonb\) as receipt",packet["sql"])
    assert m and ops.get(m[1]) == actor
    op = m[1]
    claims, contract, client, payload = packet["values"]
    identity = json.loads(claims)
    assert identity["sub"] == f"10000000-0000-4000-8000-00000000000{actor}"
    assert identity["session_id"] == f"20000000-0000-4000-8000-00000000000{actor}"
    assert identity["aal"] == "aal2" and identity["exp"] > time.time()
    assert contract == cid and client == org
    role = "neroxa_promissao_runtime" if actor == 1 else "neroxa_promissao_owner_runtime"
    args = ",".join(literal(v) + "::" + t for v,t in zip((claims, contract, client, payload), ("jsonb","uuid","uuid","jsonb")))
    calls.append(op)
    try:
        result = scalar(f"SET SESSION AUTHORIZATION {role}; SELECT neroxa_promissao_transport.{op}({args});")
    except RuntimeError as error:
        print("SYNTHETIC_SQL_DENIED",op,str(error)[:1000],flush=True)
        route.fulfill(status=403,body="Denied")
        return
    if op == "sign_customer_contract" and not lost[0]:
        lost[0] = True
        route.abort()
        return
    route.fulfill(status=200,content_type="application/json",body=json.dumps({"rows":[{"receipt":result}]}))

def mfa(page):
    expect(page.get_by_role("heading", name="Confirme seu acesso ao contrato")).to_be_visible(timeout=15000)
    page.get_by_label("Código de 6 dígitos").fill("123456")
    page.get_by_role("button", name="Confirmar acesso").click()

with sync_playwright() as pw:
    chrome = shutil.which("google-chrome") or shutil.which("chromium") or shutil.which("chromium-browser")
    assert chrome
    b = pw.chromium.launch(executable_path=chrome,headless=True,args=["--no-sandbox","--disable-background-networking"])
    contexts = []
    def page(actor, width, height, path):
        ctx = b.new_context(viewport={"width":width,"height":height},service_workers="block")
        contexts.append(ctx)
        ctx.route("**/*",lambda route:handler(route,actor))
        p = ctx.new_page()
        p.on("pageerror",lambda e:errors.append(str(e)))
        p.on("console",lambda msg:print(msg.text,flush=True) if msg.text.startswith("SYNTHETIC_SIGNATURE_ADAPTER_DENIED") else None)
        p.on("dialog",lambda d:d.accept())
        p.goto((master if actor == 1 else portal)+path)
        return p
    issue = page(1,1366,768,"/issue")
    issue.get_by_role("button",name="Emitir contrato autorizado").click()
    mfa(issue)
    expect(issue.get_by_text("Acesso confirmado. Confira a emissão e clique novamente.")).to_be_visible(timeout=15000)
    issue.get_by_role("button",name="Emitir contrato autorizado").click()
    try:
        expect(issue.get_by_text("Emissão confirmada. Nenhuma assinatura ou cobrança foi realizada.")).to_be_visible(timeout=15000)
    except AssertionError:
        print("SYNTHETIC_ISSUE_DIAGNOSTIC",issue.locator("body").inner_text()[:1000],calls,blocked,errors,flush=True)
        raise
    assert scalar("SELECT to_jsonb(signature_status) FROM public.neroxa_contracts") == "PENDING_CUSTOMER"
    assert scalar("SELECT to_jsonb(count(*)) FROM public.neroxa_contract_signatures") == 0
    psql(approvals)
    customer = page(2,390,844,"/assinar-contrato?customId="+cid)
    def consult(p):
        p.get_by_role("button",name="Consultar com minha sessão").click()
        mfa(p)
        expect(p.get_by_role("heading",name="Instrumento contratual integral")).to_be_visible(timeout=15000)
    consult(customer)
    expect(customer.get_by_text("R$ 149,90",exact=True)).to_be_visible()
    expect(customer.get_by_text("R$ 99,90",exact=True)).to_be_visible()
    # Do not accept an unstyled harness or suppress genuine horizontal overflow.
    assert customer.evaluate("getComputedStyle(document.querySelector('main')).paddingLeft") == "16px"
    layout = customer.evaluate("""() => ({
        viewport: innerWidth,
        scrollWidth: document.documentElement.scrollWidth,
        overflowing: [...document.querySelectorAll('main *')]
            .filter(e => e.getBoundingClientRect().right > innerWidth + 1)
            .slice(0, 12).map(e => ({tag:e.tagName, classes:typeof e.className === 'string' ? e.className : '', width:e.getBoundingClientRect().width}))
    })""")
    print("SYNTHETIC_MOBILE_LAYOUT",json.dumps(layout),flush=True)
    assert layout["scrollWidth"] <= layout["viewport"] + 1, layout
    sign = customer.get_by_role("button",name="Assinar contrato")
    expect(sign).to_be_disabled()
    customer.get_by_label("Nome completo do responsável").fill("Synthetic Owner")
    customer.get_by_label("Li o instrumento integral e concordo com esta versão do contrato.").check()
    expect(sign).to_be_enabled()
    sign.click()
    expect(customer.get_by_text("Assinatura não confirmada. Consulte novamente o documento antes de tentar.")).to_be_visible(timeout=15000)
    assert lost[0]
    assert scalar("SELECT to_jsonb(count(*)) FROM public.neroxa_contract_signatures") == 1
    customer.reload()
    consult(customer)
    expect(customer.get_by_text("Sua assinatura foi registrada. Aguardando a NEROXA.")).to_be_visible()
    expect(customer.get_by_role("button",name="Assinar contrato")).to_have_count(0)
    provider = page(1,1366,768,"/assinar-contrato?customId="+cid+"&review=provider")
    consult(provider)
    provider.get_by_label("Nome completo do responsável").fill("Synthetic Provider")
    provider.get_by_label("Função do responsável").fill("Responsible")
    provider.get_by_label("Li o instrumento integral e concordo com esta versão do contrato.").check()
    provider.get_by_role("button",name="Assinar contrato").click()
    expect(provider.get_by_text("Contrato assinado pelas duas partes. A mensalidade ainda não começou.")).to_be_visible(timeout=15000)
    customer.reload()
    consult(customer)
    expect(customer.get_by_text("Contrato assinado pelas duas partes. A mensalidade ainda não começou.")).to_be_visible()
    assert calls.count("sign_customer_contract") == calls.count("sign_provider_contract") == 1
    assert not blocked and not errors,(blocked,errors)
    for ctx in contexts:
        ctx.close()
    b.close()
assert scalar("SELECT jsonb_build_object('signatures',(SELECT count(*) FROM public.neroxa_contract_signatures),'subscriptions',(SELECT count(*) FROM public.neroxa_subscriptions),'billing',(SELECT count(*) FROM public.neroxa_billing_records),'instances',(SELECT count(*) FROM public.neroxa_system_instances),'status',(SELECT status FROM public.neroxa_contracts),'signature_status',(SELECT signature_status FROM public.neroxa_contracts))") == {"signatures":2,"subscriptions":0,"billing":0,"instances":0,"status":"DRAFT","signature_status":"SIGNED"}
print("PROMISSAO_SIGNATURE_BROWSER_FOCUSED_PASS")
