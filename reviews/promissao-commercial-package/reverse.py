"""Generate reviewed reversal of CLOSED installation only. Never for an admitted tenant."""
import hashlib,re,sys
from pathlib import Path
root=Path(__file__).resolve().parents[1]/'promissao-pre-acceptance'
out=Path(sys.argv[1])
install=(out/'commercial.closed.review.sql').read_text()
old=(root/'native-preparation.fixture.sql').read_text()
name='private.neroxa_food_guard_instance_activation_v1'
pat=r'CREATE OR REPLACE FUNCTION '+re.escape(name)+r'\(\)[\s\S]*?AS \$function\$([\s\S]*?)\$function\$\s*;'
def exact(s):
    m=list(re.finditer(pat,s))
    assert len(m)==1
    return m[0]
original=exact(old)
candidate=exact(install)
assert original.group(1)!=candidate.group(1)
digest=lambda s:hashlib.md5(s.encode(),usedforsecurity=False).hexdigest()
registration=re.findall(r'CREATE FUNCTION public\.neroxa_register_reviewed_instrument_v1\([\s\S]*?AS \$register\$([\s\S]*?)\$register\$;',install)
assert len(registration)==1
tables=sorted(set(re.findall(r'^CREATE TABLE neroxa_preacceptance\.(\w+)',install,re.M)))
functions=sorted(set(re.findall(r'^CREATE (?:OR REPLACE )?FUNCTION neroxa_preacceptance\.(\w+)\(',install,re.M)))
triggers=re.findall(r'^CREATE TRIGGER (\w+)[\s\S]*?\bON (public|neroxa_preacceptance)\.(\w+)',install,re.M)
assert len(tables)==13 and len(functions)==43 and len(triggers)==17
assert len(set(triggers))==17
assert all(re.fullmatch(r'[a-z_][a-z_0-9]*',n) for n in tables+functions+[t[0] for t in triggers]+[t[2] for t in triggers])
arr=lambda xs:'ARRAY['+','.join("'"+x+"'" for x in xs)+']::text[]'
lock_names=sorted(set('public.'+t[2] for t in triggers if t[1]=='public')|{'public.neroxa_contract_signatures','public.neroxa_subscriptions','public.neroxa_billing_records'}|{'neroxa_preacceptance.'+t for t in tables})
s="""-- HOLD: reversal candidate, CLOSED and unused install only. No COMMIT.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE """+', '.join(lock_names)+""" IN ACCESS EXCLUSIVE MODE;
DO $guard$
DECLARE t text; present boolean; pid uuid; f record;
BEGIN
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=to_regprocedure('private.neroxa_food_guard_instance_activation_v1()')) IS DISTINCT FROM '"""+digest(candidate.group(1))+"""'
 OR to_regprocedure('public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)') IS NULL
 OR (SELECT md5(prosrc) FROM pg_proc WHERE oid=to_regprocedure('public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)')) IS DISTINCT FROM '"""+digest(registration[0])+"""'
 OR has_function_privilege('authenticated','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
 OR has_function_privilege('anon','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
 OR has_function_privilege('service_role','public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)','EXECUTE')
 OR has_function_privilege('service_role','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR (SELECT array_agg(c.relname::text ORDER BY c.relname::text) FROM pg_class c WHERE c.relnamespace='neroxa_preacceptance'::regnamespace AND c.relkind IN ('r','p')) IS DISTINCT FROM """+arr(tables)+"""
 OR (SELECT array_agg(p.proname::text ORDER BY p.proname::text) FROM pg_proc p WHERE p.pronamespace='neroxa_preacceptance'::regnamespace) IS DISTINCT FROM """+arr(functions)+"""
 THEN RAISE EXCEPTION 'REVERSAL_PREIMAGE_CHANGED'; END IF;
 FOREACH t IN ARRAY """+arr(tables)+""" LOOP
  EXECUTE format('SELECT EXISTS(SELECT 1 FROM neroxa_preacceptance.%I)',t) INTO present;
  IF present THEN RAISE EXCEPTION 'REVERSAL_HISTORY_PRESENT: %',t; END IF;
 END LOOP;
 SELECT id INTO STRICT pid FROM public.neroxa_plans WHERE slug='food-personalizado' AND NOT active AND price_monthly=0 AND setup_price=0 AND gateway_plan_id IS NULL AND gateway_provider IS NULL;
 IF EXISTS(SELECT 1 FROM public.neroxa_proposals WHERE plan_id=pid OR custom_scope IS NOT NULL OR custom_scope_version IS NOT NULL)
 OR EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE plan_id=pid OR custom_scope IS NOT NULL OR custom_scope_version IS NOT NULL)
 OR EXISTS(SELECT 1 FROM public.neroxa_system_instances WHERE plan_id=pid)
 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE plan_id=pid)
 OR EXISTS(SELECT 1 FROM public.neroxa_checkout_sessions WHERE plan_id=pid)
 THEN RAISE EXCEPTION 'REVERSAL_PLAN_IN_USE'; END IF;
 -- Refuse even references with ON DELETE CASCADE/SET NULL; do not delete history.
 FOR f IN SELECT k.conrelid,k.conkey,k.confkey,a.attname
  FROM pg_constraint k LEFT JOIN pg_attribute a ON a.attrelid=k.conrelid AND a.attnum=k.conkey[1]
  WHERE k.contype='f' AND k.confrelid='public.neroxa_plans'::regclass LOOP
  IF cardinality(f.conkey)<>1 OR cardinality(f.confkey)<>1 OR f.attname IS NULL
  OR f.confkey[1] IS DISTINCT FROM (SELECT attnum FROM pg_attribute WHERE attrelid='public.neroxa_plans'::regclass AND attname='id')
  THEN RAISE EXCEPTION 'REVERSAL_UNKNOWN_PLAN_REFERENCE'; END IF;
  EXECUTE format('LOCK TABLE %s IN SHARE ROW EXCLUSIVE MODE',f.conrelid::regclass);
  EXECUTE format('SELECT EXISTS(SELECT 1 FROM %s WHERE %I=$1)',f.conrelid::regclass,f.attname) INTO present USING pid;
  IF present THEN RAISE EXCEPTION 'REVERSAL_PLAN_REFERENCED'; END IF;
 END LOOP;
END $guard$;
"""
s+='\n'.join('DROP TRIGGER '+n+' ON '+schema+'.'+table+' RESTRICT;' for n,schema,table in triggers)+'\n'
s+=original.group(0)+'\n'
s+="DROP FUNCTION public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text) RESTRICT;\n"
s+="DROP FUNCTION public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb) RESTRICT;\n"
s+="""DO $functions$
DECLARE signatures text;
BEGIN
 SELECT string_agg(format('%I.%I(%s)',n.nspname,p.proname,pg_get_function_identity_arguments(p.oid)),', ' ORDER BY p.proname)
 INTO STRICT signatures FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='neroxa_preacceptance';
 EXECUTE 'DROP FUNCTION '||signatures||' RESTRICT';
END $functions$;
"""
s+='DROP TABLE '+', '.join('neroxa_preacceptance.'+t for t in tables)+' RESTRICT;\n'
s+="""DROP SCHEMA neroxa_preacceptance RESTRICT;
ALTER TABLE public.neroxa_proposals DROP COLUMN custom_scope RESTRICT,DROP COLUMN custom_scope_version RESTRICT;
ALTER TABLE public.neroxa_contracts DROP COLUMN custom_scope RESTRICT,DROP COLUMN custom_scope_version RESTRICT;
DELETE FROM public.neroxa_plans WHERE slug='food-personalizado' AND NOT active AND price_monthly=0 AND setup_price=0;
DO $readback$
BEGIN
 IF to_regnamespace('neroxa_preacceptance') IS NOT NULL
 OR to_regprocedure('public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)') IS NOT NULL
 OR to_regprocedure('public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text)') IS NOT NULL
 OR EXISTS(SELECT 1 FROM public.neroxa_plans WHERE slug='food-personalizado')
 OR (SELECT md5(prosrc) FROM pg_proc WHERE oid=to_regprocedure('private.neroxa_food_guard_instance_activation_v1()')) IS DISTINCT FROM '"""+digest(original.group(1))+"""'
 THEN RAISE EXCEPTION 'REVERSAL_READBACK_FAILED'; END IF;
END $readback$;
-- No COMMIT. Separate explicit authorization and independent readback required.
"""
assert not re.search(r'(?im)^\s*COMMIT\b',s)
(out/'commercial.closed.reverse.review.sql').write_text(s)
print('PROMISSAO_CLOSED_REVERSAL_GENERATED')
