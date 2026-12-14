-- Focal V2 supplement. Existing PG17 fixtures already tested acceptance and other legacy writes.
\set ON_ERROR_STOP on
BEGIN;
DO $fixture$
BEGIN
 IF inet_server_addr() IS NOT NULL OR current_setting('port') <> '55438'
 OR NOT EXISTS (SELECT FROM pg_roles WHERE rolname='fixture_checkout_writer')
 THEN RAISE EXCEPTION 'SYNTHETIC_FIXTURE_REQUIRED'; END IF;
END $fixture$;
SELECT set_config('request.jwt.claims',jsonb_build_object(
 'sub','10000000-0000-4000-8000-000000000001','session_id','20000000-0000-4000-8000-000000000001',
 'role','authenticated','aal','aal2','exp',floor(extract(epoch FROM now()))+300)::text,true) AS fixture_claims \gset
SELECT set_config('lab.legacy_pids',(
 SELECT jsonb_agg(jsonb_build_object('id',p.id,'slug',z.slug))
 FROM public.neroxa_proposals p JOIN public.neroxa_plans z ON z.id=p.plan_id
 WHERE p.title='Fixture PG17 smoke' AND p.status='SENT'
)::text,true) AS fixture_ids \gset
SET LOCAL ROLE neroxa_commercial_master_runtime;
DO $legacy$
DECLARE p record; link jsonb; token jsonb; result jsonb; cases integer:=0;
BEGIN
 FOR p IN SELECT * FROM jsonb_to_recordset(current_setting('lab.legacy_pids')::jsonb) AS x(id uuid,slug text) LOOP
  link:=private.neroxa_issue_customer_link_v1('proposal',jsonb_build_object('id',p.id));
  token:=jsonb_build_object('token',link->>'token');
  result:=private.neroxa_customer_link_v1('proposal',token);
  IF result->>'id' IS DISTINCT FROM p.id::text THEN RAISE EXCEPTION 'LEGACY_READ_DIFF'; END IF;
  result:=private.neroxa_customer_link_v1('respond',token || '{"action":"REJECTED"}'::jsonb);
  IF result->>'status' IS DISTINCT FROM 'REJECTED' THEN RAISE EXCEPTION 'LEGACY_REJECT_DIFF'; END IF;
  result:=private.neroxa_customer_link_v1('proposal',token);
  IF result IS DISTINCT FROM jsonb_build_object('id',p.id,'status','REJECTED') THEN
   RAISE EXCEPTION 'LEGACY_REJECTED_READ_DIFF';
  END IF;
  BEGIN
   PERFORM private.neroxa_customer_link_v1('respond',token || '{"action":"ACCEPTED"}'::jsonb);
   RAISE EXCEPTION 'LEGACY_REPLAY_ACCEPTED';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  cases:=cases+1;
 END LOOP;
 IF cases<>3 THEN RAISE EXCEPTION 'LEGACY_FIXTURE_COVERAGE'; END IF;
END $legacy$;
ROLLBACK;
\echo LEGACY_REJECTED_CAPABILITY_3_OF_3_PASS
