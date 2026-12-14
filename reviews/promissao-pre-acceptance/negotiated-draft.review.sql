-- HOLD: negotiated draft creation only; not an installable commercial release.
-- Empty approval table by default. No runtime grant or API for issuing approvals.
CREATE TABLE neroxa_preacceptance.negotiated_draft_authorizations(
 proposal_id uuid PRIMARY KEY,
 client_id uuid NOT NULL REFERENCES public.neroxa_organizations(id),
 plan_id uuid NOT NULL REFERENCES public.neroxa_plans(id),
 owner_id uuid NOT NULL REFERENCES auth.users(id),
 actor_id uuid NOT NULL REFERENCES auth.users(id),
 review_reference text NOT NULL CHECK(length(btrim(review_reference)) BETWEEN 3 AND 300),
 valid_until date NOT NULL,
 expires_at timestamptz NOT NULL,
 revoked_at timestamptz,
 CHECK(owner_id<>actor_id)
);
ALTER TABLE neroxa_preacceptance.negotiated_draft_authorizations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.negotiated_draft_authorizations FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION neroxa_preacceptance.create_promissao_negotiated_draft(pid uuid,expected_client uuid,expected_plan uuid,expected_owner uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $draft$
DECLARE u uuid:=neroxa_preacceptance.platform_actor(); a neroxa_preacceptance.negotiated_draft_authorizations;
 z public.neroxa_plans; p public.neroxa_proposals;
 scope CONSTANT jsonb:='["assist_textual","catalogo","central","clientes","cozinha","historico","loja","pdv","registro_externo","suporte","tv"]';
BEGIN
 IF auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' THEN
  RAISE EXCEPTION 'NEGOTIATED_DRAFT_MFA_REQUIRED' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM neroxa_preacceptance.negotiated_draft_authorizations WHERE proposal_id=pid FOR UPDATE NOWAIT;
 IF NOT FOUND OR a.revoked_at IS NOT NULL OR a.expires_at<=clock_timestamp()
 OR a.actor_id IS DISTINCT FROM u OR a.client_id IS DISTINCT FROM expected_client
 OR a.plan_id IS DISTINCT FROM expected_plan OR a.owner_id IS DISTINCT FROM expected_owner
 OR a.valid_until<(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date
 THEN RAISE EXCEPTION 'NEGOTIATED_DRAFT_AUTHORIZATION_REQUIRED' USING ERRCODE='42501'; END IF;
 SELECT * INTO z FROM public.neroxa_plans WHERE id=a.plan_id FOR SHARE NOWAIT;
 IF NOT FOUND OR z.slug IS DISTINCT FROM 'food-personalizado' OR z.active IS DISTINCT FROM true
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_systems y WHERE y.id=z.system_id AND y.active AND y.system_type='FOOD')
 THEN RAISE EXCEPTION 'NEGOTIATED_PLAN_RELEASE_REQUIRED' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.neroxa_organizations o WHERE o.id=a.client_id AND o.active AND o.status NOT IN ('CANCELLED','CANCELED'))
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organization_members m JOIN auth.users au ON au.id=m.user_id
 WHERE m.organization_id=a.client_id AND m.user_id=a.owner_id AND m.active AND m.role='OWNER'
 AND au.deleted_at IS NULL AND au.email_confirmed_at IS NOT NULL
 AND (au.banned_until IS NULL OR au.banned_until<=clock_timestamp()))
 OR EXISTS(SELECT 1 FROM public.neroxa_platform_members m WHERE m.user_id=a.owner_id AND m.active)
 THEN RAISE EXCEPTION 'NEGOTIATED_OWNER_SCOPE_REQUIRED' USING ERRCODE='42501'; END IF;
 SELECT * INTO p FROM public.neroxa_proposals WHERE id=pid FOR UPDATE NOWAIT;
 IF NOT FOUND THEN
  INSERT INTO public.neroxa_proposals(id,client_id,plan_id,system_id,status,commercial_model,billing_period,
   recurring_value,setup_value,maintenance_value,currency,version,custom_scope,custom_scope_version,title,notes,valid_until)
  VALUES(pid,a.client_id,a.plan_id,z.system_id,'DRAFT','SUBSCRIPTION','MONTHLY',
   99.90,149.90,NULL,'BRL',1,scope,1,'Promissão — Food Personalizado',
   'Implantação na entrega; mensalidade somente após aceite operacional expresso. Proposta em rascunho.',a.valid_until)
  RETURNING * INTO p;
  INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
  VALUES(u,a.client_id,'PROMISSAO_NEGOTIATED_DRAFT_CREATED','PROPOSAL',pid,
   jsonb_build_object('review_reference',a.review_reference,'billing_started',false));
 END IF;
 IF p.client_id IS DISTINCT FROM a.client_id OR p.plan_id IS DISTINCT FROM a.plan_id
 OR p.system_id IS DISTINCT FROM z.system_id OR p.status IS DISTINCT FROM 'DRAFT'
 OR p.version IS DISTINCT FROM 1 OR p.custom_scope IS DISTINCT FROM scope OR p.custom_scope_version IS DISTINCT FROM 1
 OR p.commercial_model IS DISTINCT FROM 'SUBSCRIPTION' OR p.billing_period IS DISTINCT FROM 'MONTHLY'
 OR p.currency IS DISTINCT FROM 'BRL' OR p.recurring_value IS DISTINCT FROM 99.90::numeric
 OR p.setup_value IS DISTINCT FROM 149.90::numeric OR p.maintenance_value IS NOT NULL
 OR p.valid_until IS DISTINCT FROM a.valid_until
 THEN RAISE EXCEPTION 'NEGOTIATED_DRAFT_CONFLICT' USING ERRCODE='PT409'; END IF;
 RETURN jsonb_build_object('id',p.id,'client_id',p.client_id,'plan_id',p.plan_id,'status','DRAFT',
  'recurring_value',p.recurring_value,'setup_value',p.setup_value,'currency','BRL','scope',scope,
  'proposal_sent',false,'billing_started',false);
END $draft$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.create_promissao_negotiated_draft(uuid,uuid,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role;
