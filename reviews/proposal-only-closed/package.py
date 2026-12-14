"""Build reviewed atomic units from the independently verified Proposal Only ZIP."""
import hashlib
import json
import re
import sys
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent
PIN = "a0ba56e488495992f53179917d364b111dd1bba972b2e08dc3817f1fcfa4fc7f"
OBJECTS = (
    "public.get_neroxa_public_proposal(uuid)",
    "public.respond_neroxa_public_proposal(uuid,text)",
    "private.neroxa_issue_customer_link_v1(text,jsonb)",
    "private.neroxa_customer_link_v1(text,jsonb)",
    "private.neroxa_food_guard_instance_activation_v1()",
)
TABLES = (
    "neroxa_billing_records", "neroxa_checkout_sessions", "neroxa_contract_signatures",
    "neroxa_contracts", "neroxa_instance_members", "neroxa_organizations",
    "neroxa_plans", "neroxa_proposals", "neroxa_provisioning_jobs", "neroxa_subscriptions",
    "neroxa_system_domains", "neroxa_system_instances", "neroxa_systems",
)
LOCKS = ",\n ".join(["private.neroxa_customer_links_v1"] + ["public." + t for t in TABLES])
HEADER = f"""BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '90s';
SET LOCAL search_path = pg_catalog, public;
SELECT pg_catalog.pg_advisory_xact_lock(17324004, 111);
LOCK TABLE {LOCKS} IN ACCESS EXCLUSIVE MODE;
DO $installer$
BEGIN
 IF current_user <> 'postgres' THEN
  RAISE EXCEPTION 'PROPOSAL_ONLY_INSTALLER_ROLE_MISMATCH';
 END IF;
END $installer$;
"""
OBJECT_LIST = ",".join("'" + sig + "'" for sig in OBJECTS)
SNAPSHOT = (ROOT / "catalog.sql").read_text().replace("__OBJECTS__", OBJECT_LIST)


def replace_once(source, old, new):
    if source.count(old) != 1:
        raise ValueError(f"Expected one occurrence of {old!r}")
    return source.replace(old, new, 1)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def body(sql, name):
    return re.search(
        r"CREATE (?:OR REPLACE )?FUNCTION " + re.escape(name)
        + r"\([\s\S]*?\bAS (\$\w*\$)([\s\S]*?)\1\s*;", sql, re.I
    )[2]


def guard(source, name):
    start = source.index("FUNCTION neroxa_preacceptance." + name + "() RETURNS trigger")
    return source[:start] + replace_once(
        source[start:].split("AS $$", 1)[0],
        "SECURITY INVOKER", "SECURITY DEFINER"
    ) + "AS $$" + source[start:].split("AS $$", 1)[1]


def capability(name):
    original = (ROOT / (name + ".preimage.sql")).read_text()
    anchor = "   v_org:=v_p.client_id;" if name == "issue" else "   IF p_operation='respond' THEN"
    # Shared tables are only read. Classification precedes status changes,
    # token issuance, delegates, and the rejected-result shortcut.
    fence = """   IF v_p.custom_scope IS NOT NULL OR v_p.custom_scope_version IS NOT NULL
      OR EXISTS (SELECT 1 FROM public.neroxa_plans z WHERE z.id=v_p.plan_id AND z.slug='food-personalizado')
   THEN RAISE EXCEPTION 'Proposal unavailable' USING ERRCODE='42501'; END IF;
"""
    return original, replace_once(original, anchor, fence + anchor)


def build(archive, output):
    if digest(archive.read_bytes()) != PIN:
        raise ValueError("Unexpected audited ZIP SHA-256")
    with ZipFile(archive) as package:
        base = package.read("commercial.closed.review.sql").decode()
        overlay = package.read("proposal-only.review.sql").decode()
        reverse = package.read("proposal-only.reverse.review.sql").decode()

    base = replace_once(base, "BEGIN;\nSET LOCAL lock_timeout='5s';\nSET LOCAL statement_timeout='90s';\n", "")
    base = replace_once(base, " ON CONFLICT(slug) DO NOTHING;", ";")
    base = replace_once(base, "GRANT EXECUTE ON FUNCTION public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb) TO service_role;\n", "")
    base = guard(base, "guard_commercial_scope")
    base = guard(base, "guard_custom_checkout")
    overlay = guard(overlay, "guard_commercial_scope")
    fenced_overlay = replace_once(overlay, "    and p.custom_scope is null",
                                  "    and p.custom_scope is null and p.custom_scope_version is null")
    fenced_overlay = replace_once(fenced_overlay, "  if proposal.custom_scope is not null or exists",
                                  "  if proposal.custom_scope is not null or proposal.custom_scope_version is not null or exists")
    for signature in OBJECTS[:2]:
        name = signature.split("(")[0]
        old_digest = hashlib.md5(body(overlay, name).encode(), usedforsecurity=False).hexdigest()
        new_digest = hashlib.md5(body(fenced_overlay, name).encode(), usedforsecurity=False).hexdigest()
        reverse = replace_once(reverse, f"'{old_digest}'", f"'{new_digest}'")
    overlay = fenced_overlay

    issue, new_issue = capability("issue")
    consume, new_consume = capability("consume")
    cap_pairs = (
        (OBJECTS[2], issue, new_issue),
        (OBJECTS[3], consume, new_consume),
    )
    prechecks = []
    for sig, original, _ in cap_pairs:
        sha = digest(body(original, sig.split("(")[0]).encode())
        prechecks.append(
            f" IF (SELECT encode(sha256(convert_to(prosrc,'UTF8')),'hex') FROM pg_proc "
            f"WHERE oid=to_regprocedure('{sig}')) IS DISTINCT FROM '{sha}' "
            "THEN RAISE EXCEPTION 'LEGACY_CAPABILITY_PREIMAGE_DRIFT'; END IF;"
        )

    install = (HEADER + SNAPSHOT + """
CREATE TEMP TABLE proposal_only_before ON COMMIT DROP AS
 SELECT pg_temp.proposal_only_catalog(false) AS image;
DO $capabilities$
BEGIN
 IF to_regnamespace('neroxa_preacceptance') IS NOT NULL
    OR EXISTS (SELECT 1 FROM public.neroxa_plans WHERE slug='food-personalizado')
 THEN RAISE EXCEPTION 'COMMERCIAL_PREIMAGE_ALREADY_CHANGED'; END IF;
 IF EXISTS (
  SELECT 1 FROM (VALUES
   ('public.get_neroxa_public_proposal(uuid)','service_role','search_path=public'),
   ('public.respond_neroxa_public_proposal(uuid,text)','service_role','search_path=public'),
   ('private.neroxa_issue_customer_link_v1(text,jsonb)','neroxa_commercial_master_runtime','search_path=""'),
   ('private.neroxa_customer_link_v1(text,jsonb)','neroxa_commercial_master_runtime','search_path=""'),
   ('private.neroxa_food_guard_instance_activation_v1()',NULL,'search_path=""')
  ) v(signature,caller,config)
  LEFT JOIN pg_proc p ON p.oid=to_regprocedure(v.signature)
  WHERE p.proowner IS DISTINCT FROM 'postgres'::regrole::oid OR p.prosecdef IS DISTINCT FROM true
   OR p.proconfig IS DISTINCT FROM ARRAY[v.config]
   OR ARRAY(SELECT format('%s:%s:%s:%s',a.grantor::regrole,a.grantee::regrole,a.privilege_type,a.is_grantable)
       FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a ORDER BY 1)
     IS DISTINCT FROM CASE WHEN v.caller IS NULL THEN ARRAY['postgres:postgres:EXECUTE:f']
        ELSE ARRAY(SELECT x FROM unnest(ARRAY['postgres:postgres:EXECUTE:f','postgres:'||v.caller||':EXECUTE:f']) x ORDER BY x) END
 ) THEN RAISE EXCEPTION 'PROPOSAL_ONLY_METADATA_PREIMAGE_DRIFT'; END IF;
""" + "\n".join(prechecks) + """
END $capabilities$;
""" + base + overlay + new_issue + new_consume + (ROOT / "closed.sql").read_text() + """
CREATE TABLE neroxa_preacceptance.closed_install_catalog (
 singleton boolean PRIMARY KEY CHECK (singleton),
 before_image jsonb NOT NULL,
 installed_image jsonb NOT NULL
);
ALTER TABLE neroxa_preacceptance.closed_install_catalog ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.closed_install_catalog FROM PUBLIC, anon, authenticated, service_role;
INSERT INTO neroxa_preacceptance.closed_install_catalog
 SELECT true, image, pg_temp.proposal_only_catalog(true) FROM pg_temp.proposal_only_before;
COMMIT;
""")

    reverse = replace_once(reverse, "BEGIN;\n", "")
    # Restore the full production capability definitions before the new columns
    # are removed. Definitions, owner, ACL and dependency identities are checked.
    reverse = replace_once(reverse, "DROP FUNCTION neroxa_preacceptance.proposal_stage_write_fence() RESTRICT;",
                           issue + consume + "DROP FUNCTION neroxa_preacceptance.proposal_stage_write_fence() RESTRICT;")
    undo = (HEADER + SNAPSHOT + """
CREATE TEMP TABLE proposal_only_before ON COMMIT DROP AS
 SELECT before_image AS image FROM neroxa_preacceptance.closed_install_catalog WHERE singleton;
DO $installed$
BEGIN
 IF pg_temp.proposal_only_catalog(true) IS DISTINCT FROM
    (SELECT installed_image FROM neroxa_preacceptance.closed_install_catalog WHERE singleton)
 THEN RAISE EXCEPTION 'PROPOSAL_ONLY_INSTALLED_CATALOG_DRIFT'; END IF;
 IF EXISTS (
   SELECT 1 FROM public.neroxa_audit_logs
   WHERE action IN ('PROMISSAO_NEGOTIATED_DRAFT_CREATED','CUSTOM_PROPOSAL_SENT','CUSTOM_PROPOSAL_RESPONSE')
 ) THEN RAISE EXCEPTION 'PROPOSAL_ONLY_AUDIT_HISTORY_PRESENT'; END IF;
END $installed$;
DROP TABLE neroxa_preacceptance.closed_install_catalog RESTRICT;
""" + reverse + """
DO $restored$
BEGIN
 IF pg_temp.proposal_only_catalog(false) IS DISTINCT FROM
    (SELECT image FROM pg_temp.proposal_only_before)
 THEN RAISE EXCEPTION 'PROPOSAL_ONLY_RESTORED_CATALOG_DRIFT'; END IF;
END $restored$;
COMMIT;
""")

    output.mkdir(parents=True, exist_ok=True)
    files = {"install.closed.sql": install, "reverse.closed.sql": undo}
    for name, sql in files.items():
        if len(re.findall(r"(?im)^BEGIN;", sql)) != 1 or len(re.findall(r"(?im)^COMMIT;", sql)) != 1:
            raise ValueError(f"Ambiguous transaction in {name}")
        (output / name).write_text(sql)
    (output / "MANIFEST.json").write_text(json.dumps({
        "state": "CANDIDATE_CLOSED_REVIEW",
        "source_commit": "b096951dab0658129fd77ab9c65f29cb82eebee7",
        "source_zip_sha256": PIN,
        "files": {name: digest(sql.encode()) for name, sql in files.items()},
    }, indent=2) + "\n")


if __name__ == "__main__":
    build(Path(sys.argv[1]), Path(sys.argv[2]))
