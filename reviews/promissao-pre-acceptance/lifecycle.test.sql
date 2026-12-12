-- These are synthetic identity claims; not an authenticated real customer.
\set cid '70000000-0000-4000-8000-000000000001'
BEGIN;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true),set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
DO $$
DECLARE c uuid:='70000000-0000-4000-8000-000000000001'; w timestamptz:=clock_timestamp()+interval '1 day';
BEGIN
 -- Early legacy activation and unsigned contracts must fail.
 BEGIN PERFORM public.activate_neroxa_contract_and_subscription(c); RAISE EXCEPTION 'early legacy activation passed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.neroxa_contracts SET signature_status='PENDING_CUSTOMER' WHERE id=c; PERFORM neroxa_preacceptance.prepare(c,w); RAISE EXCEPTION 'unsigned accepted' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'SIGNED_CUSTOM_TERMS_REQUIRED' THEN RAISE; END IF; END;
 PERFORM neroxa_preacceptance.prepare(c,w);
 PERFORM neroxa_preacceptance.prepare(c,w);
 IF (SELECT count(*) FROM neroxa_preacceptance.reservations)<>1 OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions) OR EXISTS(SELECT 1 FROM public.neroxa_billing_records) THEN RAISE EXCEPTION 'Reservation charged or duplicated'; END IF;
 BEGIN PERFORM neroxa_preacceptance.start_billing(c); RAISE EXCEPTION 'early billing passed' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'ACCEPTANCE_REQUIRED' THEN RAISE; END IF; END;
 PERFORM neroxa_preacceptance.mark_ready(c,repeat('a',64));
 BEGIN PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true); RAISE EXCEPTION 'platform accepted for customer' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000003',true),set_config('fixture.session','20000000-0000-4000-8000-000000000003',true);
DO $$ BEGIN
 BEGIN PERFORM neroxa_preacceptance.accept('70000000-0000-4000-8000-000000000001',1,repeat('a',64),true); RAISE EXCEPTION 'foreign tenant accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000004',true),set_config('fixture.session','20000000-0000-4000-8000-000000000004',true);
DO $$ BEGIN
 BEGIN PERFORM neroxa_preacceptance.accept('70000000-0000-4000-8000-000000000001',1,repeat('a',64),true); RAISE EXCEPTION 'operator accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000002',true),set_config('fixture.session','20000000-0000-4000-8000-000000000002',true);
DO $$
DECLARE c uuid:='70000000-0000-4000-8000-000000000001';
BEGIN
 BEGIN PERFORM neroxa_preacceptance.accept(c,2,repeat('a',64),true); RAISE EXCEPTION 'wrong contract version accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.accept(c,1,repeat('b',64),true); RAISE EXCEPTION 'wrong evidence accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),false); RAISE EXCEPTION 'implicit acceptance accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE auth.sessions SET not_after=now()-interval '1 minute' WHERE user_id=auth.uid(); PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true); RAISE EXCEPTION 'expired session accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE neroxa_preacceptance.reservations SET expires_at=now()-interval '1 minute' WHERE contract_id=c; PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true); RAISE EXCEPTION 'expired preview accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true);
 PERFORM neroxa_preacceptance.accept(c,1,repeat('a',64),true);
 IF EXISTS(SELECT 1 FROM public.neroxa_billing_records) OR EXISTS(SELECT 1 FROM public.neroxa_subscriptions) THEN RAISE EXCEPTION 'Acceptance alone charged'; END IF;
END $$;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true),set_config('fixture.session','20000000-0000-4000-8000-000000000001',true);
DO $$
DECLARE c uuid:='70000000-0000-4000-8000-000000000001'; sid uuid; legacy uuid;
BEGIN
 BEGIN PERFORM public.activate_neroxa_contract_and_subscription(c); RAISE EXCEPTION 'legacy bypass after acceptance' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM neroxa_preacceptance.revoke(c); PERFORM neroxa_preacceptance.start_billing(c); RAISE EXCEPTION 'revoked billing passed' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'ACCEPTANCE_REQUIRED' THEN RAISE; END IF; END;
 BEGIN UPDATE neroxa_preacceptance.reservations SET accepted_at=now()-interval '1 day' WHERE contract_id=c; PERFORM neroxa_preacceptance.start_billing(c); RAISE EXCEPTION 'silent date shift' USING ERRCODE='P0002'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'ACCEPTANCE_DATE_RECONCILIATION_REQUIRED' THEN RAISE; END IF; END;
 sid:=neroxa_preacceptance.start_billing(c);
 IF sid IS DISTINCT FROM neroxa_preacceptance.start_billing(c) OR (SELECT count(*) FROM public.neroxa_subscriptions WHERE contract_id=c)<>1 OR (SELECT count(*) FROM public.neroxa_billing_records WHERE subscription_id=sid)<>1 THEN RAISE EXCEPTION 'billing replay failed'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=sid AND amount=99.90 AND status='PENDING' AND paid_at IS NULL AND due_date=current_date) OR NOT EXISTS(SELECT 1 FROM public.neroxa_subscriptions WHERE id=sid AND status='TRIAL') THEN RAISE EXCEPTION 'payment or amount mismatch'; END IF;
 legacy:=public.activate_neroxa_contract_and_subscription('70000000-0000-4000-8000-000000000002');
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_billing_records WHERE subscription_id=legacy AND amount=79.90 AND status='PENDING') THEN RAISE EXCEPTION 'legacy plan broken'; END IF;
 IF has_schema_privilege('authenticated','neroxa_preacceptance','USAGE') OR has_function_privilege('authenticated','neroxa_preacceptance.accept(uuid,integer,text,boolean)','EXECUTE') OR has_function_privilege('anon','neroxa_preacceptance.start_billing(uuid)','EXECUTE') THEN RAISE EXCEPTION 'browser grant'; END IF;
END $$;
COMMIT;
\echo PROMISSAO_PREACCEPTANCE_BILLING_REVIEW_PASS


-- Focused scope persistence review. The preceding billing rehearsal is unchanged.
-- All changes below are rolled back. Extract/review the candidate separately
-- before preparing an installation; never run this laboratory file in production.
BEGIN;

-- BEGIN SCOPE PERSISTENCE CANDIDATE (HOLD)
ALTER TABLE public.neroxa_proposals ADD COLUMN IF NOT EXISTS custom_scope jsonb;
ALTER TABLE public.neroxa_proposals ADD COLUMN IF NOT EXISTS custom_scope_version integer;
ALTER TABLE public.neroxa_contracts ADD COLUMN IF NOT EXISTS custom_scope jsonb;
ALTER TABLE public.neroxa_contracts ADD COLUMN IF NOT EXISTS custom_scope_version integer;

CREATE FUNCTION neroxa_preacceptance.guard_custom_plan_slug() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
BEGIN
 IF OLD.slug IS DISTINCT FROM NEW.slug AND
    (OLD.slug='food-personalizado' OR NEW.slug='food-personalizado') THEN
  RAISE EXCEPTION 'CUSTOM_PLAN_IDENTITY_IMMUTABLE' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER promissao_custom_plan_slug_guard BEFORE UPDATE OF slug
 ON public.neroxa_plans FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_custom_plan_slug();

CREATE FUNCTION neroxa_preacceptance.guard_commercial_scope() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE slug text; old_slug text; plan_system uuid; plan_active boolean;
 p public.neroxa_proposals; frozen boolean; scope jsonb;
BEGIN
 IF TG_OP IN ('UPDATE','DELETE') THEN
  SELECT z.slug INTO old_slug FROM public.neroxa_plans z WHERE z.id=OLD.plan_id;
  IF TG_OP='DELETE' THEN
   IF old_slug='food-personalizado' AND
      (TG_TABLE_NAME='neroxa_contracts' OR OLD.status<>'DRAFT') THEN
    RAISE EXCEPTION 'CUSTOM_COMMERCIAL_HISTORY_IMMUTABLE' USING ERRCODE='23514';
   END IF;
   RETURN OLD;
  END IF;
 END IF;
 SELECT z.slug,z.system_id,z.active INTO slug,plan_system,plan_active
 FROM public.neroxa_plans z WHERE z.id=NEW.plan_id;
 IF NEW.plan_id IS NOT NULL AND NOT FOUND THEN
  RAISE EXCEPTION 'COMMERCIAL_PLAN_NOT_VISIBLE' USING ERRCODE='23514';
 END IF;
 IF TG_OP='UPDATE' AND (old_slug='food-personalizado' OR slug='food-personalizado')
    AND OLD.plan_id IS DISTINCT FROM NEW.plan_id THEN
  RAISE EXCEPTION 'CUSTOM_PLAN_IDENTITY_IMMUTABLE' USING ERRCODE='23514';
 END IF;
 IF slug IS DISTINCT FROM 'food-personalizado' THEN
  IF NEW.custom_scope IS NOT NULL OR NEW.custom_scope_version IS NOT NULL THEN
   RAISE EXCEPTION 'SCOPE_ONLY_FOR_CUSTOM_PLAN' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
 END IF;
 scope:=NEW.custom_scope;
 IF NEW.custom_scope_version IS DISTINCT FROM 1 OR jsonb_typeof(scope) IS DISTINCT FROM 'array' THEN
  RAISE EXCEPTION 'INVALID_CUSTOM_SCOPE' USING ERRCODE='23514';
 END IF;
 IF jsonb_array_length(scope) NOT BETWEEN 1 AND 11
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(scope) e(v) WHERE jsonb_typeof(v)<>'string')
 OR scope IS DISTINCT FROM (SELECT jsonb_agg(v ORDER BY (v #>> '{}') COLLATE "C")
      FROM (SELECT DISTINCT value v FROM jsonb_array_elements(scope)) q)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(scope) e(v)
      WHERE v NOT IN ('assist_textual','catalogo','central','clientes','cozinha','historico','loja','pdv','registro_externo','suporte','tv'))
 OR (scope?'pdv' AND NOT scope?&ARRAY['catalogo','central'])
 OR (scope?'assist_textual' AND NOT scope?'pdv')
 OR (scope?'loja' AND NOT scope?'catalogo')
 OR (scope?|ARRAY['cozinha','historico','registro_externo','tv'] AND NOT scope?'central') THEN
  RAISE EXCEPTION 'INVALID_CUSTOM_SCOPE' USING ERRCODE='23514';
 END IF;
 IF NEW.system_id IS DISTINCT FROM plan_system
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_systems y WHERE y.id=plan_system AND y.system_type='FOOD')
 OR NEW.commercial_model IS DISTINCT FROM 'SUBSCRIPTION'
 OR NEW.billing_period IS DISTINCT FROM 'MONTHLY' OR NEW.currency IS DISTINCT FROM 'BRL'
 OR NEW.recurring_value IS NULL OR NEW.recurring_value NOT BETWEEN 0.01 AND 9999999.99
 OR NEW.recurring_value<>round(NEW.recurring_value,2)
 OR NEW.setup_value IS NULL OR NEW.setup_value NOT BETWEEN 0 AND 9999999.99
 OR NEW.setup_value<>round(NEW.setup_value,2)
 OR (NEW.maintenance_value IS NOT NULL AND (NEW.maintenance_value NOT BETWEEN 0 AND 9999999.99
    OR NEW.maintenance_value<>round(NEW.maintenance_value,2))) THEN
  RAISE EXCEPTION 'INVALID_CUSTOM_TERMS' USING ERRCODE='23514';
 END IF;
 IF TG_OP='INSERT' AND (NEW.status<>'DRAFT' OR NOT coalesce(plan_active,false)) THEN
  RAISE EXCEPTION 'CUSTOM_DRAFT_REQUIRED' USING ERRCODE='23514';
 END IF;

 IF TG_TABLE_NAME='neroxa_proposals' THEN
  IF TG_OP='UPDATE' THEN
   frozen:=OLD.status<>'DRAFT' OR NEW.status<>'DRAFT';
   IF frozen AND (NEW.client_id,NEW.plan_id,NEW.system_id,NEW.commercial_model,NEW.billing_period,
     NEW.recurring_value,NEW.setup_value,NEW.maintenance_value,NEW.currency,NEW.version,
     NEW.custom_scope,NEW.custom_scope_version)
    IS DISTINCT FROM (OLD.client_id,OLD.plan_id,OLD.system_id,OLD.commercial_model,OLD.billing_period,
     OLD.recurring_value,OLD.setup_value,OLD.maintenance_value,OLD.currency,OLD.version,
     OLD.custom_scope,OLD.custom_scope_version) THEN
    RAISE EXCEPTION 'CUSTOM_PROPOSAL_TERMS_FROZEN' USING ERRCODE='23514';
   END IF;
  END IF;
 ELSE
  SELECT * INTO p FROM public.neroxa_proposals WHERE id=NEW.proposal_id FOR SHARE;
  IF NOT FOUND OR p.status IS DISTINCT FROM 'ACCEPTED' OR
   (NEW.client_id,NEW.plan_id,NEW.system_id,NEW.commercial_model,NEW.billing_period,
    NEW.recurring_value,NEW.setup_value,NEW.maintenance_value,NEW.currency,NEW.custom_scope,NEW.custom_scope_version)
    IS DISTINCT FROM
   (p.client_id,p.plan_id,p.system_id,p.commercial_model,p.billing_period,
    p.recurring_value,p.setup_value,p.maintenance_value,p.currency,p.custom_scope,p.custom_scope_version) THEN
   RAISE EXCEPTION 'CUSTOM_CONTRACT_PROPOSAL_MISMATCH' USING ERRCODE='23514';
  END IF;
  IF TG_OP='INSERT' AND NEW.signature_status IS DISTINCT FROM 'NOT_SENT' THEN
   RAISE EXCEPTION 'CUSTOM_DRAFT_REQUIRED' USING ERRCODE='23514';
  END IF;
  IF TG_OP='UPDATE' AND
   (NEW.proposal_id,NEW.version,NEW.custom_scope,NEW.custom_scope_version)
   IS DISTINCT FROM (OLD.proposal_id,OLD.version,OLD.custom_scope,OLD.custom_scope_version) THEN
   RAISE EXCEPTION 'CUSTOM_CONTRACT_TERMS_FROZEN' USING ERRCODE='23514';
  END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER promissao_proposal_scope_guard BEFORE INSERT OR UPDATE OR DELETE
 ON public.neroxa_proposals FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_commercial_scope();
CREATE TRIGGER promissao_contract_scope_guard BEFORE INSERT OR UPDATE OR DELETE
 ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_commercial_scope();
REVOKE ALL ON FUNCTION neroxa_preacceptance.guard_custom_plan_slug() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION neroxa_preacceptance.guard_commercial_scope() FROM PUBLIC,anon,authenticated,service_role;
-- END SCOPE PERSISTENCE CANDIDATE

-- Focused laboratory assertions. Existing fixture has version columns already;
-- this rehearsal exercises the guards, not a clean production schema migration.
DO $$
DECLARE pid uuid:='60000000-0000-4000-8000-000000000003';
 cid uuid:='70000000-0000-4000-8000-000000000003';
 plan uuid:='50000000-0000-4000-8000-000000000001';
 legacy uuid:='50000000-0000-4000-8000-000000000002';
 client uuid:='30000000-0000-4000-8000-000000000001';
 sys uuid:='40000000-0000-4000-8000-000000000001';
 sc jsonb:='["catalogo","central","pdv","tv"]';
 subs bigint; bills bigint;
BEGIN
 SELECT count(*) INTO subs FROM public.neroxa_subscriptions;
 SELECT count(*) INTO bills FROM public.neroxa_billing_records;
 BEGIN
  UPDATE public.neroxa_plans SET slug='food-personalizado-other' WHERE id=plan;
  RAISE EXCEPTION 'plan rename passed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM<>'CUSTOM_PLAN_IDENTITY_IMMUTABLE' THEN RAISE; END IF;
 END;
 INSERT INTO public.neroxa_proposals(id,client_id,plan_id,system_id,status,commercial_model,billing_period,
  recurring_value,setup_value,maintenance_value,currency,version,custom_scope,custom_scope_version)
 VALUES(pid,client,plan,sys,'DRAFT','SUBSCRIPTION','MONTHLY',99.90,149.90,NULL,'BRL',1,sc,1);
 BEGIN
  UPDATE public.neroxa_proposals SET custom_scope_version=NULL WHERE id=pid;
  RAISE EXCEPTION 'missing version passed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'INVALID_CUSTOM_SCOPE' THEN RAISE; END IF; END;
 BEGIN
  UPDATE public.neroxa_proposals SET custom_scope='["pdv"]' WHERE id=pid;
  RAISE EXCEPTION 'missing dependencies passed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'INVALID_CUSTOM_SCOPE' THEN RAISE; END IF; END;
 BEGIN
  UPDATE public.neroxa_proposals SET custom_scope='["central","central"]' WHERE id=pid;
  RAISE EXCEPTION 'duplicate passed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'INVALID_CUSTOM_SCOPE' THEN RAISE; END IF; END;
 BEGIN
  UPDATE public.neroxa_proposals SET status='SENT',recurring_value=1 WHERE id=pid;
  RAISE EXCEPTION 'terms changed during send' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'CUSTOM_PROPOSAL_TERMS_FROZEN' THEN RAISE; END IF; END;
 UPDATE public.neroxa_proposals SET status='SENT' WHERE id=pid;
 UPDATE public.neroxa_proposals SET status='ACCEPTED' WHERE id=pid;
 BEGIN
  UPDATE public.neroxa_proposals SET custom_scope='["central"]' WHERE id=pid;
  RAISE EXCEPTION 'accepted scope changed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'CUSTOM_PROPOSAL_TERMS_FROZEN' THEN RAISE; END IF; END;
 BEGIN
  INSERT INTO public.neroxa_contracts(id,client_id,proposal_id,plan_id,system_id,status,signature_status,
   commercial_model,billing_period,recurring_value,setup_value,maintenance_value,currency,version,custom_scope,custom_scope_version,title)
  VALUES(cid,client,pid,plan,sys,'DRAFT','NOT_SENT','SUBSCRIPTION','MONTHLY',99.90,149.90,NULL,'BRL',1,'["central"]',1,'Synthetic mismatch');
  RAISE EXCEPTION 'different scope passed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'CUSTOM_CONTRACT_PROPOSAL_MISMATCH' THEN RAISE; END IF; END;
 INSERT INTO public.neroxa_contracts(id,client_id,proposal_id,plan_id,system_id,status,signature_status,
  commercial_model,billing_period,recurring_value,setup_value,maintenance_value,currency,version,custom_scope,custom_scope_version,title)
 VALUES(cid,client,pid,plan,sys,'DRAFT','NOT_SENT','SUBSCRIPTION','MONTHLY',99.90,149.90,NULL,'BRL',1,sc,1,'Synthetic unsigned');
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_contracts WHERE id=cid AND custom_scope=sc AND custom_scope_version=1 AND signature_status='NOT_SENT') THEN
  RAISE EXCEPTION 'scope readback mismatch';
 END IF;
 BEGIN
  UPDATE public.neroxa_contracts SET custom_scope='["central"]' WHERE id=cid;
  RAISE EXCEPTION 'contract scope changed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'CUSTOM_CONTRACT_PROPOSAL_MISMATCH' THEN RAISE; END IF; END;
 BEGIN
  UPDATE public.neroxa_proposals SET custom_scope=sc,custom_scope_version=1 WHERE plan_id=legacy;
  RAISE EXCEPTION 'legacy custom scope passed' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN IF SQLERRM<>'SCOPE_ONLY_FOR_CUSTOM_PLAN' THEN RAISE; END IF; END;
 UPDATE public.neroxa_proposals SET status=status WHERE plan_id=legacy;
 IF (SELECT count(*) FROM public.neroxa_subscriptions)<>subs OR
    (SELECT count(*) FROM public.neroxa_billing_records)<>bills THEN
  RAISE EXCEPTION 'scope persistence created financial records';
 END IF;
END $$;
ROLLBACK;
\echo PROMISSAO_SCOPE_PERSISTENCE_REVIEW_PASS
