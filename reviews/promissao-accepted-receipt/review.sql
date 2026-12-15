-- HOLD: coordinate with receipt-aware owner portal; never deploy this alone.
-- Keep mutate(), its claims, lease, actor and proposal-stage checks unchanged.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $patch$
DECLARE f oid:='neroxa_preacceptance.review_proposal(uuid)'::regprocedure;
 src text; dst text; own oid; acl aclitem[]; cfg text[]; sd boolean;
BEGIN
 SELECT pg_get_functiondef(oid),proowner,proacl,proconfig,prosecdef INTO STRICT src,own,acl,cfg,sd FROM pg_proc WHERE oid=f;
 IF md5(src)<>'ecadca8e125a92d069a08c62d14c8cf3' THEN RAISE EXCEPTION 'REVIEW_PREIMAGE_CHANGED'; END IF;
 IF md5(pg_get_functiondef('neroxa_promissao_transport.mutate(text,jsonb,uuid,uuid,jsonb)'::regprocedure))<>'0b84c8e60d19404d3b11dd4aaf86be38'
 OR md5(pg_get_functiondef('neroxa_preacceptance.decide_proposal(uuid,jsonb,text,boolean)'::regprocedure))<>'de4ae87c2eb63e4304bcb67220e12ced'
 THEN RAISE EXCEPTION 'TRANSPORT_OR_DECISION_CHANGED'; END IF;
 dst:=replace(src,$old$DECLARE p public.neroxa_proposals;$old$,
 $new$DECLARE p public.neroxa_proposals; u uuid; d neroxa_preacceptance.proposal_decisions; doc jsonb;$new$);
 IF dst=src THEN RAISE EXCEPTION 'DECLARATION_ANCHOR_MISSING'; END IF;
 src:=dst;
 dst:=replace(src,$old$ PERFORM neroxa_preacceptance.customer_actor(p.client_id);$old$,
 $new$ u:=neroxa_preacceptance.customer_actor(p.client_id);
 IF p.status IN ('ACCEPTED','REJECTED') THEN
  SELECT * INTO d FROM neroxa_preacceptance.proposal_decisions WHERE proposal_id=pid FOR SHARE;
  IF NOT FOUND OR d.actor_id IS DISTINCT FROM u OR d.decision IS DISTINCT FROM p.status THEN
   RAISE EXCEPTION 'PROPOSAL_NOT_AVAILABLE' USING ERRCODE='42501';
  END IF;
  doc:=neroxa_preacceptance.proposal_document(pid);
  IF d.document IS DISTINCT FROM doc OR d.decided_at IS NULL THEN
   RAISE EXCEPTION 'PROPOSAL_DECISION_CONFLICT';
  END IF;
  RETURN jsonb_build_object('document',d.document,'decision',d.decision,'decided_at',
   to_char(d.decided_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"'));
 END IF;$new$);
 IF dst=src THEN RAISE EXCEPTION 'REVIEW_ANCHOR_MISSING'; END IF;
 EXECUTE dst;
 IF NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND pg_get_functiondef(oid)=dst AND proowner=own AND proacl IS NOT DISTINCT FROM acl AND proconfig IS NOT DISTINCT FROM cfg AND prosecdef=sd) THEN RAISE EXCEPTION 'REVIEW_METADATA_CHANGED'; END IF;
END $patch$;
ROLLBACK;
