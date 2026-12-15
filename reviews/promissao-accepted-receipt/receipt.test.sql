-- Before candidate: accepted proposal is unreadable.
-- After candidate: real owner wrapper returns the immutable decision.
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
DO $test$
DECLARE a jsonb; b jsonb;
BEGIN
 a:=neroxa_promissao_transport.review_proposal(public.receipt_claims(),'60000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001');
 b:=neroxa_promissao_transport.review_proposal(public.receipt_claims()||'{"session_id":"20000000-0000-4000-8000-000000000004"}','60000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001');
 IF a IS DISTINCT FROM b OR a->>'decision' IS DISTINCT FROM 'ACCEPTED' OR a->'document'->>'id' IS DISTINCT FROM '60000000-0000-4000-8000-000000000001'
 OR (a->'document'->>'setup')::numeric IS DISTINCT FROM 149.90::numeric OR (a->'document'->>'recurring')::numeric IS DISTINCT FROM 99.90::numeric
 OR coalesce(a->>'decided_at','') !~ 'Z$' THEN RAISE EXCEPTION 'COMPLETED_RECEIPT_MISMATCH'; END IF;
 -- Existing replay semantics remain, with no new event.
 IF neroxa_promissao_transport.decide_proposal(public.receipt_claims(),'60000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',jsonb_build_object('expected',a->'document','decision','ACCEPTED','confirmed',true)) IS DISTINCT FROM '{"ok":true}'::jsonb THEN RAISE EXCEPTION 'REPLAY_CHANGED'; END IF;
 BEGIN
  PERFORM neroxa_promissao_transport.decide_proposal(public.receipt_claims(),'60000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',jsonb_build_object('expected',a->'document','decision','REJECTED','confirmed',true));
  RAISE EXCEPTION 'DECISION_CHANGED';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'PROPOSAL_DECISION_CONFLICT' THEN RAISE; END IF; END;
END $test$;
SELECT public.receipt_denied(public.receipt_claims()||'{"sub":"10000000-0000-4000-8000-000000000001","session_id":"20000000-0000-4000-8000-000000000001"}','TRANSPORT_LEASE_DENIED');
SELECT public.receipt_denied(public.receipt_claims(),'TRANSPORT_LEASE_DENIED','60000000-0000-4000-8000-000000000002');
SELECT public.receipt_denied(public.receipt_claims()||'{"exp":1}','TRANSPORT_LEASE_DENIED');
RESET SESSION AUTHORIZATION;
BEGIN;
DELETE FROM neroxa_preacceptance.proposal_decisions WHERE proposal_id='60000000-0000-4000-8000-000000000001';
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
SELECT public.receipt_denied(public.receipt_claims(),'PROPOSAL_NOT_AVAILABLE');
RESET SESSION AUTHORIZATION;
ROLLBACK;
BEGIN;
UPDATE neroxa_preacceptance.proposal_decisions SET document='{}';
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
SELECT public.receipt_denied(public.receipt_claims(),'PROPOSAL_DECISION_CONFLICT');
RESET SESSION AUTHORIZATION;
ROLLBACK;
BEGIN;
UPDATE neroxa_promissao_transport.lease SET revoked_at=now();
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
SELECT public.receipt_denied(public.receipt_claims(),'TRANSPORT_LEASE_DENIED');
RESET SESSION AUTHORIZATION;
ROLLBACK;
BEGIN;
UPDATE auth.sessions SET not_after=now()-interval '1 second' WHERE id='20000000-0000-4000-8000-000000000002';
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
SELECT public.receipt_denied(public.receipt_claims(),'SESSION_REQUIRED');
RESET SESSION AUTHORIZATION;
ROLLBACK;
DO $$ BEGIN
 IF (SELECT count(*) FROM neroxa_preacceptance.proposal_decisions)<>1 OR EXISTS(SELECT 1 FROM public.neroxa_audit_logs)
 THEN RAISE EXCEPTION 'READ_MUTATED_STATE'; END IF;
END $$;
UPDATE neroxa_promissao_transport.lease SET proposal_id='60000000-0000-4000-8000-000000000002';
SET SESSION AUTHORIZATION neroxa_promissao_owner_runtime;
DO $test$
DECLARE a jsonb; b jsonb;
BEGIN
 a:=neroxa_promissao_transport.review_proposal(public.receipt_claims(),'60000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000001');
 IF a ? 'decision' OR a->>'id' IS DISTINCT FROM '60000000-0000-4000-8000-000000000002' THEN RAISE EXCEPTION 'PENDING_RECEIPT_CHANGED'; END IF;
 PERFORM neroxa_promissao_transport.decide_proposal(public.receipt_claims(),'60000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000001',jsonb_build_object('expected',a,'decision','REJECTED','confirmed',true));
 b:=neroxa_promissao_transport.review_proposal(public.receipt_claims(),'60000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000001');
 IF b->>'decision' IS DISTINCT FROM 'REJECTED' OR b->'document' IS DISTINCT FROM a THEN RAISE EXCEPTION 'REJECTED_RECEIPT_MISMATCH'; END IF;
END $test$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM neroxa_preacceptance.proposal_decisions)<>2 OR (SELECT count(*) FROM public.neroxa_audit_logs)<>1
 OR EXISTS(SELECT 1 FROM public.neroxa_contracts) OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions)
 OR EXISTS(SELECT 1 FROM public.neroxa_system_instances) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records)
 THEN RAISE EXCEPTION 'BOUNDARY_CHANGED'; END IF;
END $$;
\echo ACCEPTED_RECEIPT_FOCUSED_PASS
