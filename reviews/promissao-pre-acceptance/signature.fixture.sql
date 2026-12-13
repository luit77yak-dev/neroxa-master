-- Disposable extension, not a migration. Synthetic data only.
BEGIN;
ALTER TABLE public.neroxa_proposals ADD COLUMN title text;
ALTER TABLE public.neroxa_proposals ADD COLUMN notes text;
ALTER TABLE public.neroxa_proposals ADD COLUMN valid_until date;
ALTER TABLE public.neroxa_proposals ADD COLUMN accepted_at timestamptz;
ALTER TABLE public.neroxa_proposals ADD COLUMN rejected_at timestamptz;
ALTER TABLE public.neroxa_contracts ADD COLUMN issued_at timestamptz;
ALTER TABLE public.neroxa_contracts ADD COLUMN signature_requested_at timestamptz;
ALTER TABLE public.neroxa_contracts ADD COLUMN signed_at timestamptz;
ALTER TABLE public.neroxa_contracts ADD COLUMN term_months integer;
ALTER TABLE public.neroxa_contracts ADD COLUMN neroxa_entity_type text;
ALTER TABLE public.neroxa_contracts ADD COLUMN neroxa_trade_name text;
ALTER TABLE public.neroxa_contracts ADD COLUMN neroxa_legal_name text;
ALTER TABLE public.neroxa_contracts ADD COLUMN neroxa_tax_id text;
ALTER TABLE public.neroxa_contracts ADD COLUMN neroxa_signer_name text;
ALTER TABLE public.neroxa_contracts ADD COLUMN neroxa_signer_role text;
ALTER TABLE public.neroxa_contracts ADD COLUMN neroxa_signer_user_id uuid;
ALTER TABLE public.neroxa_contracts ADD COLUMN customer_signer_name text;
ALTER TABLE public.neroxa_contracts ADD COLUMN customer_signer_document text;
ALTER TABLE public.neroxa_contract_signatures ADD COLUMN signer_user_id uuid;
ALTER TABLE public.neroxa_contract_signatures ADD COLUMN signer_name text;
ALTER TABLE public.neroxa_contract_signatures ADD COLUMN signer_role text;
ALTER TABLE public.neroxa_contract_signatures ADD COLUMN signer_document text;
CREATE TABLE public.neroxa_platform_settings(key text PRIMARY KEY,value jsonb);
INSERT INTO public.neroxa_platform_settings VALUES('legal_profile','{"legal_name":"Synthetic provider","trade_name":"Synthetic Neroxa","tax_id":"SYNTHETIC","signer_name":"Synthetic Admin","signer_role":"Responsible"}');
CREATE TABLE public.neroxa_audit_logs(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),actor_id uuid,organization_id uuid,action text,resource_type text,resource_id uuid,details jsonb);
-- Captured official functions below are fixtures only.
CREATE OR REPLACE FUNCTION public.send_neroxa_contract_for_signature(p_contract_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_contract public.neroxa_contracts%rowtype;
  v_number text;
  v_profile jsonb;
  v_legal_name text;
  v_trade_name text;
  v_tax_id text;
  v_signer_name text;
  v_signer_role text;
begin
  if not public.neroxa_has_platform_role(array['SUPER_ADMIN'::public.neroxa_platform_role, 'ADMIN'::public.neroxa_platform_role]) then
    raise exception 'Sem permissão para enviar contratos para assinatura';
  end if;

  select * into v_contract from public.neroxa_contracts where id = p_contract_id for update;
  if not found then raise exception 'Contrato não encontrado'; end if;
  if v_contract.status <> 'DRAFT' then raise exception 'Somente contratos em rascunho podem ser enviados para assinatura'; end if;

  if v_contract.proposal_id is not null and not exists (
    select 1 from public.neroxa_proposals p
    where p.id = v_contract.proposal_id and p.status = 'ACCEPTED'
  ) then
    raise exception 'O contrato só pode ser enviado após a aceitação da proposta vinculada';
  end if;

  select value into v_profile from public.neroxa_platform_settings where key = 'legal_profile' limit 1;

  v_legal_name := btrim(coalesce(v_profile->>'legal_name', ''));
  v_trade_name := btrim(coalesce(v_profile->>'trade_name', ''));
  v_tax_id := btrim(coalesce(v_profile->>'tax_id', ''));
  v_signer_name := btrim(coalesce(v_profile->>'signer_name', ''));
  v_signer_role := btrim(coalesce(v_profile->>'signer_role', ''));

  if v_legal_name = '' then raise exception 'Configure o nome completo da prestadora em Configurações > Identificação da Neroxa'; end if;
  if v_tax_id = '' then raise exception 'Configure o CPF da prestadora em Configurações > Identificação da Neroxa'; end if;
  if v_signer_name = '' then raise exception 'Configure o responsável pela assinatura da Neroxa em Configurações > Identificação da Neroxa'; end if;
  if v_signer_role = '' then raise exception 'Configure o cargo do responsável pela Neroxa em Configurações > Identificação da Neroxa'; end if;

  if coalesce(btrim(v_contract.contract_number), '') = '' then
    v_number := 'NRX-' || to_char(current_date, 'YYYY') || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));
  else
    v_number := v_contract.contract_number;
  end if;

  update public.neroxa_contracts
  set
    contract_number = v_number,
    issued_at = coalesce(issued_at, now()),
    signature_status = 'PENDING_CUSTOMER',
    signature_requested_at = now(),
    neroxa_entity_type = 'INDIVIDUAL',
    neroxa_trade_name = coalesce(nullif(v_trade_name, ''), 'Neroxa | Soluções Personalizadas'),
    neroxa_legal_name = v_legal_name,
    neroxa_tax_id = v_tax_id,
    neroxa_signer_name = v_signer_name,
    neroxa_signer_role = v_signer_role
  where id = p_contract_id;

  return p_contract_id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.sign_neroxa_contract(p_contract_id uuid, p_signer_name text, p_signer_role text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ declare v_contract public.neroxa_contracts%rowtype; v_name text:=btrim(coalesce(p_signer_name,'')); v_role text:=btrim(coalesce(p_signer_role,'')); begin if not public.neroxa_has_platform_role(array['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role]) then raise exception 'Sem permissão para assinar contratos em nome da Neroxa'; end if; if length(v_name)<3 then raise exception 'Informe o nome do responsável pela Neroxa'; end if; if length(v_role)<2 then raise exception 'Informe o cargo do responsável pela Neroxa'; end if; select * into v_contract from public.neroxa_contracts where id=p_contract_id for update; if not found then raise exception 'Contrato não encontrado'; end if; if v_contract.signature_status='SIGNED' then return true; end if; if v_contract.signature_status<>'PENDING_NEROXA' then raise exception 'O contrato ainda não está aguardando assinatura da Neroxa'; end if; insert into public.neroxa_contract_signatures(contract_id,party,signer_user_id,signer_name,signer_role,signed_at,contract_version) values(v_contract.id,'NEROXA',auth.uid(),v_name,v_role,now(),v_contract.version); update public.neroxa_contracts set signature_status='SIGNED',neroxa_signer_user_id=auth.uid(),neroxa_signer_name=v_name,neroxa_signer_role=v_role,neroxa_signed_at=now(),signed_at=now() where id=v_contract.id; return true; end; $function$
;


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

