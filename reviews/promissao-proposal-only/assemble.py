"""HOLD: proposal-only stage over the exact closed package. Never execute on production.
Emit additive review SQL, no COMMIT, no runtime grant, no identity or approvals.
The operational release is a separate future migration, not an automatic unlock.
"""
from pathlib import Path
import hashlib,re,sys
root=Path(__file__).resolve().parents[2]
base=Path(sys.argv[1]).read_text()
out=Path(sys.argv[2])
assert hashlib.sha256(base.encode()).hexdigest()=="3a69768fa0a315654c0c40bd2d94912315e817f744a834ce4917c1b0eb69a202"
draft=(root/"reviews/promissao-pre-acceptance/negotiated-draft.review.sql").read_text()
assert hashlib.sha1(("blob "+str(len(draft.encode()))+"\0").encode()+draft.encode()).hexdigest()=="d39eb64ce6edffbd75fcfc9825de0d55df6a6a47"
def replace(s,old,new):
    assert s.count(old)==1,old
    return s.replace(old,new)
def function(name):
    matches=re.findall(r"CREATE FUNCTION "+re.escape(name)+r"\([^\n]*\)[\s\S]*?AS \$\$[\s\S]*?END \$\$;",base)
    assert len(matches)==1,name
    return matches[0].replace("CREATE FUNCTION ","CREATE OR REPLACE FUNCTION ",1)
draft=replace(draft,"z.active IS DISTINCT FROM true","z.active IS DISTINCT FROM false")
draft=replace(draft,"Proposta em rascunho.","Escopo sujeito ao aceite operacional. Não inclui integração automática iFood nem atendimento por voz.")
scope=replace(function("neroxa_preacceptance.guard_commercial_scope"),
    "IF TG_OP='INSERT' AND (NEW.status<>'DRAFT' OR NOT coalesce(plan_active,false)) THEN",
    "IF TG_OP='INSERT' AND (NEW.status<>'DRAFT' OR (TG_TABLE_NAME<>'neroxa_proposals' AND NOT coalesce(plan_active,false))) THEN")
doc=replace(function("neroxa_preacceptance.proposal_document"),"AND z.active AND z.system_id=p.system_id","AND NOT z.active AND z.system_id=p.system_id")
guard=r"""
-- The plan cannot be activated or edited during the proposal-only stage.
CREATE FUNCTION neroxa_preacceptance.proposal_stage_plan_fence() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fence$
BEGIN
 IF OLD.slug='food-personalizado' THEN RAISE EXCEPTION 'PROPOSAL_ONLY_PLAN_FROZEN' USING ERRCODE='42501'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $fence$;
CREATE TRIGGER a_proposal_stage_plan_fence BEFORE UPDATE OR DELETE ON public.neroxa_plans FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.proposal_stage_plan_fence();

-- Prevent new custom contracts/subscriptions/instances, including reassignment
-- from a legacy plan. Existing legacy rows pass unchanged.
CREATE FUNCTION neroxa_preacceptance.proposal_stage_later_fence() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fence$
DECLARE old_plan uuid; new_plan uuid;
BEGIN
 IF TG_OP<>'INSERT' THEN old_plan:=OLD.plan_id; END IF;
 IF TG_OP<>'DELETE' THEN new_plan:=NEW.plan_id; END IF;
 IF EXISTS(SELECT 1 FROM public.neroxa_plans WHERE id IN(old_plan,new_plan) AND slug='food-personalizado') THEN
  RAISE EXCEPTION 'PROPOSAL_ONLY_LATER_STAGE_CLOSED' USING ERRCODE='42501';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $fence$;
CREATE TRIGGER a_proposal_stage_contract_fence BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.proposal_stage_later_fence();
CREATE TRIGGER a_proposal_stage_subscription_fence BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_subscriptions FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.proposal_stage_later_fence();
CREATE TRIGGER a_proposal_stage_instance_fence BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_system_instances FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.proposal_stage_later_fence();

CREATE FUNCTION neroxa_preacceptance.proposal_stage_authorized(pid uuid,action text)
RETURNS neroxa_preacceptance.negotiated_draft_authorizations
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $gate$
DECLARE a neroxa_preacceptance.negotiated_draft_authorizations; u uuid:=neroxa_preacceptance.actor();
BEGIN
 SELECT * INTO a FROM neroxa_preacceptance.negotiated_draft_authorizations WHERE proposal_id=pid FOR UPDATE NOWAIT;
 IF NOT FOUND OR a.revoked_at IS NOT NULL OR a.expires_at<=clock_timestamp()
 OR a.valid_until<(clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_plans z JOIN public.neroxa_systems y ON y.id=z.system_id
  WHERE z.id=a.plan_id AND z.slug='food-personalizado' AND NOT z.active AND y.active AND y.system_type='FOOD')
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organizations o WHERE o.id=a.client_id AND o.active AND o.status NOT IN ('CANCELLED','CANCELED'))
 OR NOT EXISTS(SELECT 1 FROM public.neroxa_organization_members m JOIN auth.users au ON au.id=m.user_id
  WHERE m.organization_id=a.client_id AND m.user_id=a.owner_id AND m.active AND m.role='OWNER'
  AND au.deleted_at IS NULL AND au.email_confirmed_at IS NOT NULL AND (au.banned_until IS NULL OR au.banned_until<=clock_timestamp()))
 OR EXISTS(SELECT 1 FROM public.neroxa_platform_members m WHERE m.user_id=a.owner_id AND m.active)
 THEN RAISE EXCEPTION 'PROPOSAL_STAGE_AUTHORIZATION_REQUIRED' USING ERRCODE='42501'; END IF;
 IF action IN ('create_proposal_draft','send_proposal') THEN
  IF u IS DISTINCT FROM a.actor_id OR neroxa_preacceptance.platform_actor() IS DISTINCT FROM u OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2'
  THEN RAISE EXCEPTION 'PROPOSAL_STAGE_PLATFORM_REQUIRED' USING ERRCODE='42501'; END IF;
 ELSIF action IN ('review_proposal','decide_proposal') THEN
  IF u IS DISTINCT FROM a.owner_id OR neroxa_preacceptance.customer_actor(a.client_id) IS DISTINCT FROM u
  THEN RAISE EXCEPTION 'PROPOSAL_STAGE_OWNER_REQUIRED' USING ERRCODE='42501'; END IF;
 ELSE RAISE EXCEPTION 'COMMERCIAL_ACTION_NOT_ALLOWED' USING ERRCODE='42501';
 END IF;
 RETURN a;
END $gate$;

-- Invoker trigger: a browser or direct service-role table write cannot use
-- the privileged dispatcher context. The legacy path has no private lookup.
CREATE FUNCTION neroxa_preacceptance.proposal_stage_write_fence() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fence$
DECLARE old_plan uuid; new_plan uuid; a record; act text;
BEGIN
 IF TG_OP<>'INSERT' THEN old_plan:=OLD.plan_id; END IF;
 IF TG_OP<>'DELETE' THEN new_plan:=NEW.plan_id; END IF;
 IF old_plan IS DISTINCT FROM TG_ARGV[0]::uuid AND new_plan IS DISTINCT FROM TG_ARGV[0]::uuid THEN
  IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
 END IF;
 IF TG_OP='DELETE' OR current_user<>'postgres' OR current_setting('role',true) IS DISTINCT FROM 'service_role'
 THEN RAISE EXCEPTION 'PROPOSAL_STAGE_DIRECT_WRITE_BLOCKED' USING ERRCODE='42501'; END IF;
 IF TG_OP='INSERT' THEN act:='create_proposal_draft';
 ELSIF OLD.status='DRAFT' AND NEW.status='SENT' THEN act:='send_proposal';
 ELSIF OLD.status IN ('SENT','NEGOTIATION') AND NEW.status IN ('ACCEPTED','REJECTED') THEN act:='decide_proposal';
 ELSE RAISE EXCEPTION 'PROPOSAL_STAGE_TRANSITION_BLOCKED' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM neroxa_preacceptance.proposal_stage_authorized(NEW.id,act);
 IF NEW.client_id IS DISTINCT FROM a.client_id OR NEW.plan_id IS DISTINCT FROM a.plan_id
 OR NEW.valid_until IS DISTINCT FROM a.valid_until OR NEW.version IS DISTINCT FROM 1
 OR NEW.recurring_value IS DISTINCT FROM 99.90::numeric OR NEW.setup_value IS DISTINCT FROM 149.90::numeric
 OR NEW.maintenance_value IS NOT NULL OR NEW.currency IS DISTINCT FROM 'BRL'
 THEN RAISE EXCEPTION 'PROPOSAL_STAGE_TERMS_MISMATCH' USING ERRCODE='42501'; END IF;
 IF TG_OP='UPDATE' AND (to_jsonb(NEW)-ARRAY['status','sent_at','accepted_at','rejected_at','updated_at'])
 IS DISTINCT FROM (to_jsonb(OLD)-ARRAY['status','sent_at','accepted_at','rejected_at','updated_at'])
 THEN RAISE EXCEPTION 'PROPOSAL_STAGE_TERMS_FROZEN' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $fence$;
DO $install_fence$
DECLARE pid uuid;
BEGIN
 SELECT id INTO STRICT pid FROM public.neroxa_plans WHERE slug='food-personalizado';
 EXECUTE format('CREATE TRIGGER a_proposal_stage_write_fence BEFORE INSERT OR UPDATE OR DELETE ON public.neroxa_proposals FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.proposal_stage_write_fence(%L)',pid);
END $install_fence$;
"""
dispatch=function("public.neroxa_custom_commercial_dispatch_v1")
dispatch=replace(dispatch,"DECLARE prior text; result jsonb; u uuid;","DECLARE prior text; result jsonb; u uuid; a neroxa_preacceptance.negotiated_draft_authorizations; p public.neroxa_proposals;")
start=dispatch.index("  CASE p_action")
end=dispatch.index("  END CASE;",start)+len("  END CASE;")
dispatch=dispatch[:start]+r"""  a:=neroxa_preacceptance.proposal_stage_authorized(p_id,p_action);
  CASE p_action
   WHEN 'create_proposal_draft' THEN
    IF p_payload<>'{}'::jsonb THEN RAISE EXCEPTION 'UNEXPECTED_PROPOSAL_PAYLOAD'; END IF;
    result:=neroxa_preacceptance.create_promissao_negotiated_draft(p_id,a.client_id,a.plan_id,a.owner_id);
   WHEN 'send_proposal' THEN
    IF p_payload<>'{}'::jsonb THEN RAISE EXCEPTION 'UNEXPECTED_PROPOSAL_PAYLOAD'; END IF;
    SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=p_id FOR UPDATE NOWAIT;
    IF p.client_id IS DISTINCT FROM a.client_id OR p.plan_id IS DISTINCT FROM a.plan_id OR p.status NOT IN ('DRAFT','SENT')
    THEN RAISE EXCEPTION 'PROPOSAL_STAGE_SEND_CONFLICT'; END IF;
    IF p.status='DRAFT' THEN
     UPDATE public.neroxa_proposals SET status='SENT',sent_at=clock_timestamp() WHERE id=p_id;
     INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
     VALUES(u,a.client_id,'CUSTOM_PROPOSAL_SENT','PROPOSAL',p_id,jsonb_build_object('billing_started',false));
    END IF;
    result:=jsonb_build_object('id',p_id,'status','SENT','billing_started',false);
   WHEN 'review_proposal' THEN result:=neroxa_preacceptance.review_proposal(p_id);
   WHEN 'decide_proposal' THEN
    PERFORM neroxa_preacceptance.decide_proposal(p_id,p_payload->'expected',p_payload->>'decision',p_payload->'confirmed'='true'::jsonb);
    result:=jsonb_build_object('ok',true);
   ELSE RAISE EXCEPTION 'COMMERCIAL_ACTION_NOT_ALLOWED' USING ERRCODE='42501';
  END CASE;"""+dispatch[end:]
close=r"""
REVOKE ALL ON SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL TABLES IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_preacceptance FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.neroxa_register_reviewed_instrument_v1(uuid,integer,text,text) FROM PUBLIC,anon,authenticated,service_role;
-- No grant, no authorization rows, no COMMIT. Only a review candidate.
"""
legacy=(root/"reviews/promissao-proposal-only/legacy-token-fence.review.sql").read_text()
sql="\n".join([draft,scope,doc,guard,dispatch,legacy,close])+"\n"
assert not re.search(r"(?im)^\s*(COMMIT|GRANT|SET ROLE)\b",sql)
out.write_text(sql)
print("PROPOSAL_ONLY_OVERLAY_GENERATED",hashlib.sha256(sql.encode()).hexdigest())
