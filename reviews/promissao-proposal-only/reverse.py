"""Closed, unused proposal-only reversal candidate. Never remove commercial history."""
import hashlib
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parent
lab = Path(sys.argv[1])
overlay = Path(sys.argv[2]).read_text()
out = Path(sys.argv[3])
base = (lab / "commercial.closed.review.sql").read_text()
reverse = (lab / "commercial.closed.reverse.review.sql").read_text()
assert hashlib.sha256(base.encode()).hexdigest() == "3a69768fa0a315654c0c40bd2d94912315e817f744a834ce4917c1b0eb69a202"
assert hashlib.sha256(reverse.encode()).hexdigest() == "488f351053427dc8daeee8b5badf27cef31d169d38f4159db756f8e78d8d27fa"
names = [
    ("neroxa_preacceptance.guard_commercial_scope", ""),
    ("neroxa_preacceptance.proposal_document", "uuid"),
    ("public.neroxa_custom_commercial_dispatch_v1", "jsonb,text,uuid,jsonb"),
    ("neroxa_preacceptance.create_promissao_negotiated_draft", "uuid,uuid,uuid,uuid"),
    ("neroxa_preacceptance.proposal_stage_plan_fence", ""),
    ("neroxa_preacceptance.proposal_stage_later_fence", ""),
    ("neroxa_preacceptance.proposal_stage_authorized", "uuid,text"),
    ("neroxa_preacceptance.proposal_stage_write_fence", ""),
    ("public.get_neroxa_public_proposal", "uuid"),
    ("public.respond_neroxa_public_proposal", "uuid,text"),
]
def extract(source, name):
    pattern = r"CREATE (?:OR REPLACE )?FUNCTION " + re.escape(name) + r"\([\s\S]*?\bAS (\$[\w]*\$)([\s\S]*?)\1\s*;"
    m = list(re.finditer(pattern, source, re.I))
    assert len(m) == 1, name
    return m[0]
checks = []
for name, args in names:
    digest = hashlib.md5(extract(overlay, name).group(2).encode(), usedforsecurity=False).hexdigest()
    checks.append(" IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=to_regprocedure('" + name + "(" + args + ")')) IS DISTINCT FROM '" + digest + "' THEN RAISE EXCEPTION 'PROPOSAL_ONLY_FUNCTION_DRIFT'; END IF;")
s = """-- HOLD: closed, unused stage only; no COMMIT.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE public.neroxa_plans,public.neroxa_proposals,public.neroxa_contracts,
 public.neroxa_subscriptions,public.neroxa_system_instances,
 neroxa_preacceptance.negotiated_draft_authorizations IN ACCESS EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF EXISTS(SELECT 1 FROM neroxa_preacceptance.negotiated_draft_authorizations)
 OR EXISTS(SELECT 1 FROM public.neroxa_proposals p JOIN public.neroxa_plans z ON z.id=p.plan_id WHERE z.slug='food-personalizado')
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.proposal_decisions)
 OR has_function_privilege('service_role','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('anon','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'PROPOSAL_ONLY_HISTORY_OR_RUNTIME_PRESENT'; END IF;
""" + "\n".join(checks) + """
END $guard$;
DROP TRIGGER a_proposal_stage_write_fence ON public.neroxa_proposals RESTRICT;
DROP TRIGGER a_proposal_stage_plan_fence ON public.neroxa_plans RESTRICT;
DROP TRIGGER a_proposal_stage_contract_fence ON public.neroxa_contracts RESTRICT;
DROP TRIGGER a_proposal_stage_subscription_fence ON public.neroxa_subscriptions RESTRICT;
DROP TRIGGER a_proposal_stage_instance_fence ON public.neroxa_system_instances RESTRICT;
"""
for name, _ in names[:3]:
    definition = extract(base, name).group(0)
    s += definition.replace("CREATE FUNCTION ", "CREATE OR REPLACE FUNCTION ", 1) + "\n"
s += (root / "legacy-token.preimage.sql").read_text()
s += """DROP FUNCTION neroxa_preacceptance.proposal_stage_write_fence() RESTRICT;
DROP FUNCTION neroxa_preacceptance.proposal_stage_plan_fence() RESTRICT;
DROP FUNCTION neroxa_preacceptance.proposal_stage_later_fence() RESTRICT;
DROP FUNCTION neroxa_preacceptance.proposal_stage_authorized(uuid,text) RESTRICT;
DROP FUNCTION neroxa_preacceptance.create_promissao_negotiated_draft(uuid,uuid,uuid,uuid) RESTRICT;
DROP TABLE neroxa_preacceptance.negotiated_draft_authorizations RESTRICT;
"""
assert reverse.count("BEGIN;") == 1
s += reverse.replace("BEGIN;", "", 1)
assert not re.search(r"(?im)^\s*COMMIT\b", s)
out.write_text(s)
print("PROPOSAL_ONLY_CLOSED_REVERSAL_GENERATED", hashlib.sha256(s.encode()).hexdigest())
