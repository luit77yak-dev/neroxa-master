"""Compose the closed delta from the exact, preserved Proposal Only installer."""
from hashlib import sha256
from pathlib import Path
import re
import sys

HERE = Path(__file__).resolve().parent
BASE_HASH = "262d731a7db952864590634a6e7ead973e450af140f51f68abcd4951c6b96c48"
NAMES = (
    "neroxa_preacceptance.proposal_stage_later_fence",
    "neroxa_preacceptance.guard_commercial_scope",
    "neroxa_preacceptance.signed_terms",
)
ARGUMENTS = ("", "", "uuid")


def replace_once(source, old, new):
    if source.count(old) != 1:
        raise ValueError("predecessor function body does not match")
    return source.replace(old, new, 1)


def function(source, name):
    pattern = rf"CREATE (?:OR REPLACE )?FUNCTION {re.escape(name)}\(.*?\bAS (\$\w*\$)(.*?)\1;"
    match = list(re.finditer(pattern, source, flags=re.S))[-1]
    return re.sub(r"^CREATE (?:OR REPLACE )?", "CREATE OR REPLACE ", match[0]), match[2]


def digest(body):
    return sha256(body.encode()).hexdigest()


def image_guard(images):
    clauses = []
    for name, signature, body in zip(NAMES, ARGUMENTS, images, strict=True):
        clauses.append(f"""NOT EXISTS(SELECT FROM pg_proc WHERE
 oid=to_regprocedure('{name}({signature})')
 AND proowner='postgres'::regrole AND proconfig=ARRAY['search_path=""']
 AND prosecdef={str(not name.endswith('signed_terms')).lower()}
 AND encode(sha256(convert_to(prosrc,'UTF8')),'hex')='{digest(body)}')""")
    return "DO $$ BEGIN IF " + " OR ".join(clauses) + """
 THEN RAISE EXCEPTION 'DELIVERY_FUNCTION_PREIMAGE_DRIFT';
 END IF; END $$;
"""


def compose(source, out):
    originals = [function(source, name) for name in NAMES]
    after = [originals[0][0].replace(
        "  RAISE EXCEPTION 'PROPOSAL_ONLY_LATER_STAGE_CLOSED' USING ERRCODE='42501';",
        """  IF TG_OP='DELETE' OR neroxa_promissao_delivery.allows_write(TG_TABLE_NAME,TG_OP,to_jsonb(NEW),to_jsonb(OLD)) IS DISTINCT FROM true THEN
   RAISE EXCEPTION 'PROPOSAL_ONLY_LATER_STAGE_CLOSED' USING ERRCODE='42501';
  END IF;"""
    )]
    after.append(replace_once(
        originals[1][0],
        "TG_TABLE_NAME<>'neroxa_proposals' AND NOT coalesce(plan_active,false)",
        """TG_TABLE_NAME<>'neroxa_proposals' AND NOT coalesce(plan_active,false)
  AND neroxa_promissao_delivery.allows_write(TG_TABLE_NAME,TG_OP,to_jsonb(NEW),NULL) IS DISTINCT FROM true""",
    ))
    after.append(replace_once(
        originals[2][0], "OR NOT z.active",
        "OR (NOT z.active AND neroxa_promissao_delivery.in_context(cid) IS DISTINCT FROM true)",
    ))
    installed = [function(change, name)[1] for name, change in zip(NAMES, after, strict=True)]
    setup = (HERE.parent / "promissao-pre-acceptance/closed-setup.review.sql").read_text()
    admission = (HERE.parent / "promissao-native-admission/preflight.review.sql").read_text()
    install = (
        (HERE / "begin.sql").read_text() + image_guard([body for _, body in originals])
        + (HERE / "core.sql").read_text() + "\n".join(after) + "\n" + setup + admission
        + (HERE / "transport.sql").read_text() + image_guard(installed)
        + (HERE / "readback.sql").read_text()
    )
    reverse = (
        (HERE / "begin.sql").read_text() + image_guard(installed)
        + (HERE / "reverse-guard.sql").read_text()
        + "\n".join(full for full, _ in originals) + "\n"
        + """DROP FUNCTION neroxa_preacceptance.stage_closed_store_setup(uuid,uuid,integer,jsonb) RESTRICT;
DROP TABLE neroxa_preacceptance.closed_store_setup RESTRICT;
DROP FUNCTION neroxa_preacceptance.native_admission_preflight(uuid,uuid) RESTRICT;
DROP FUNCTION neroxa_promissao_delivery.staff(text,jsonb,uuid,jsonb) RESTRICT;
DROP FUNCTION neroxa_promissao_delivery.owner(text,jsonb,uuid,jsonb) RESTRICT;
DROP FUNCTION neroxa_promissao_delivery.dispatch(text,jsonb,uuid,jsonb) RESTRICT;
DROP FUNCTION neroxa_promissao_delivery.allows_write(text,text,jsonb,jsonb) RESTRICT;
DROP FUNCTION neroxa_promissao_delivery.in_context(uuid) RESTRICT;
DROP TABLE neroxa_promissao_delivery.provisioning_approvals RESTRICT;
DROP TABLE neroxa_promissao_delivery.leases RESTRICT;
DROP TABLE neroxa_promissao_delivery.cases RESTRICT;
DROP SCHEMA neroxa_promissao_delivery RESTRICT;
"""
        + image_guard([body for _, body in originals]) + "COMMIT;\n"
    )
    out.mkdir(parents=True, exist_ok=True)
    (out / "install.closed.sql").write_text(install)
    (out / "reverse.unused.sql").write_text(reverse)


if __name__ == "__main__":
    base = Path(sys.argv[1]).read_bytes()
    if sha256(base).hexdigest() != BASE_HASH:
        raise SystemExit("unexpected Proposal Only installer SHA-256")
    compose(base.decode(), Path(sys.argv[2]))
