"""Assemble a single CLOSED, rollback-by-default commercial review artifact.
No connection to any database, no real identity, no fixture DDL in the output.
"""
import hashlib,json,re,sys
from pathlib import Path
repo=Path(__file__).resolve().parents[2]
src=repo/"reviews/promissao-pre-acceptance"
out=Path(sys.argv[1]);out.mkdir(parents=True,exist_ok=False)
def read(name):return (src/name).read_text()
def md(s):return hashlib.md5(s.encode(),usedforsecurity=False).hexdigest()
def sha(s):return hashlib.sha256(s.encode()).hexdigest()
def body(file,name):
    s=read(file)
    pat=r"CREATE OR REPLACE FUNCTION "+re.escape(name)+r"\([^\n]*\).*?AS \$function\$(.*?)\$function\$;"
    matches=re.findall(pat,s,re.S)
    # Some captured signature functions have whitespace before semicolon.
    if not matches:
        pat=r"CREATE OR REPLACE FUNCTION "+re.escape(name)+r"\([^\n]*\).*?AS \$function\$(.*?)\$function\$\s*;"
        matches=re.findall(pat,s,re.S)
    assert len(matches)==1,(file,name)
    return matches[0]
pins=[
 ("official.fixture.sql","public.activate_neroxa_contract_and_subscription","uuid"),
 ("official.fixture.sql","public.neroxa_has_platform_role","public.neroxa_platform_role[]"),
 ("official.fixture.sql","public.prevent_neroxa_contract_commercial_change",""),
 ("official.fixture.sql","public.validate_neroxa_billing_record_integrity",""),
 ("official.fixture.sql","public.validate_neroxa_contract_proposal_integrity",""),
 ("official.fixture.sql","public.validate_neroxa_contract_status_transition",""),
 ("official.fixture.sql","public.validate_neroxa_subscription_integrity",""),
 ("signature.fixture.sql","public.send_neroxa_contract_for_signature","uuid"),
 ("signature.fixture.sql","public.sign_neroxa_contract","uuid,text,text"),
 ("native-preparation.fixture.sql","private.neroxa_food_guard_instance_activation_v1",""),
 ("native-preparation.fixture.sql","private.neroxa_food_guard_job_completion_v1",""),
 ("native-preparation.fixture.sql","public.guard_neroxa_implementation_write_path",""),
 ("native-preparation.fixture.sql","public.sync_neroxa_instance_from_provisioning_job",""),
 ("native-preparation.fixture.sql","public.neroxa_prevent_instance_org_reassignment",""),
]
expected=[(name+"("+args+")",md(body(file,name))) for file,name,args in pins]
vals=",\n ".join("('%s','%s')"%x for x in expected)
preflight="""DO $commercial_preflight$
DECLARE f record;
BEGIN
 IF to_regnamespace('neroxa_preacceptance') IS NOT NULL
 OR to_regprocedure('public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)') IS NOT NULL
 OR to_regprocedure('public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)') IS NOT NULL
 OR EXISTS(SELECT 1 FROM public.neroxa_plans WHERE slug='food-personalizado')
 OR EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name IN ('neroxa_proposals','neroxa_contracts') AND column_name IN ('custom_scope','custom_scope_version'))
 THEN RAISE EXCEPTION 'COMMERCIAL_PREIMAGE_ALREADY_CHANGED'; END IF;
 FOR f IN SELECT * FROM (VALUES
 """+vals+"""
 ) AS x(signature,digest) LOOP
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=to_regprocedure(f.signature)) IS DISTINCT FROM f.digest
  THEN RAISE EXCEPTION 'COMMERCIAL_PREIMAGE_DRIFT: %',f.signature; END IF;
 END LOOP;
 IF (SELECT count(*) FROM public.neroxa_systems WHERE active AND system_type='FOOD')<>1
 OR (SELECT count(*) FROM public.neroxa_plans WHERE active AND slug IN ('essencial-neroxa-food','profissional','premium'))<>3
 THEN RAISE EXCEPTION 'COMMERCIAL_CATALOG_PREIMAGE_DRIFT'; END IF;
END $commercial_preflight$;
"""
anchor="ALTER TABLE public.neroxa_proposals ADD COLUMN IF NOT EXISTS custom_scope jsonb;"
fixture=read("signature.fixture.sql")
assert fixture.count(anchor)==1
scope=anchor+fixture.split(anchor,1)[1]
assert scope.count("CREATE TRIGGER ")==3 and "Synthetic" not in scope
# Both phases are assembled in dependency order. No captured official function
# is copied from the fixtures: only the previously reviewed scope extension.
names=["lifecycle.review.sql","catalog.review.sql","signature.review.sql","preparation.review.sql","native-preparation.review.sql","conversion.review.sql","operational-review.review.sql","training.review.sql","transport.review.sql","instrument-registration.review.sql"]
chunks=[read(names[0]),scope]+[read(n) for n in names[1:]]
closed="""
-- The assembled package is not an authorization to enable any service endpoint.
REVOKE ALL ON FUNCTION public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL TABLES IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
DO $closed$
DECLARE r text;
BEGIN
 IF (SELECT count(*) FROM public.neroxa_plans WHERE slug='food-personalizado' AND NOT active AND price_monthly=0 AND setup_price=0)<>1
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.reservations)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.native_preparations)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.qualification_receipts)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.native_conversions)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.training_windows)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.training_orders)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.instrument_registration_approvals)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.contract_instruments)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.signature_authorizations)
 THEN RAISE EXCEPTION 'COMMERCIAL_INSTALL_NOT_CLOSED'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) acl WHERE p.oid=to_regprocedure('public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)') AND acl.grantee=0 AND acl.privilege_type='EXECUTE')
 THEN RAISE EXCEPTION 'REGISTRATION_PUBLIC_EXECUTE'; END IF;
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF has_schema_privilege(r,'neroxa_preacceptance','USAGE')
  OR has_function_privilege(r,'public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
  OR has_function_privilege(r,'public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
  OR has_table_privilege(r,'neroxa_preacceptance.instrument_registration_approvals','SELECT,INSERT,UPDATE,DELETE')
  OR has_table_privilege(r,'neroxa_preacceptance.signature_authorizations','SELECT,INSERT,UPDATE,DELETE')
  OR EXISTS(SELECT 1 FROM pg_proc p WHERE p.pronamespace='neroxa_preacceptance'::regnamespace AND has_function_privilege(r,p.oid,'EXECUTE'))
  THEN RAISE EXCEPTION 'COMMERCIAL_INSTALL_ACL_DRIFT: %',r; END IF;
 END LOOP;
END $closed$;
-- No COMMIT. Independent review, explicit release authorization and complete
-- preacceptance admission are required before a production installation.
"""
sql="-- HOLD CLOSED REVIEW ONLY. No production execution.\nBEGIN;\nSET LOCAL lock_timeout='5s';\nSET LOCAL statement_timeout='90s';\n"+preflight+"\n"+"\n".join(chunks)+closed
assert not re.search(r"(?im)^\s*(COMMIT|CREATE ROLE|SET SESSION AUTHORIZATION)\b",sql)
assert "10000000-0000-4000-8000-" not in sql and "Synthetic provider" not in sql
(out/"commercial.closed.review.sql").write_text(sql)
manifest={"state":"HOLD_NOT_INSTALLABLE","production_db":False,"admission":"CLOSED","transport":"CLOSED","billing":"CLOSED","source_commit":sys.argv[2],"source_sha256":{n:sha(read(n)) for n in names},"scope_sha256":sha(scope),"official_preimages":dict(expected),"files":{"commercial.closed.review.sql":sha(sql)}}
(out/"MANIFEST.json").write_text(json.dumps(manifest,indent=2)+"\n")
print("PROMISSAO_COMMERCIAL_CLOSED_PACKAGE_GENERATED")
