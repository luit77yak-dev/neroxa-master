-- Disposable synthetic fixture ONLY. Columns/defaults, enum values, CHECK/PK/UNIQUE constraints,
-- functions and triggers captured from catalog metadata, not commercial rows.
-- No FK/RLS equivalence claim; auth helpers and login roles are synthetic.
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE ROLE neroxa_commercial_runtime NOLOGIN;
CREATE ROLE neroxa_commercial_admin_runtime NOLOGIN;
CREATE ROLE neroxa_commercial_master_runtime NOLOGIN;
CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid NOT NULL);
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$SELECT coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb$$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(auth.jwt()->>'sub','')::uuid$$;


CREATE TYPE public.neroxa_billing_period AS ENUM ('MONTHLY','YEARLY','ONE_TIME');
CREATE TYPE public.neroxa_billing_status AS ENUM ('PENDING','PAID','OVERDUE','CANCELLED','REFUNDED');
CREATE TYPE public.neroxa_domain_status AS ENUM ('PENDING','VERIFYING','VERIFIED','FAILED','DISABLED');
CREATE TYPE public.neroxa_instance_status AS ENUM ('PROVISIONING','ACTIVE','SUSPENDED','ARCHIVED');
CREATE TYPE public.neroxa_platform_role AS ENUM ('SUPER_ADMIN','ADMIN','SUPPORT','FINANCE');
CREATE TYPE public.neroxa_provisioning_status AS ENUM ('PENDING','RUNNING','COMPLETED','FAILED','CANCELLED');
CREATE TYPE public.neroxa_subscription_status AS ENUM ('TRIAL','ACTIVE','PAST_DUE','PAUSED','CANCELLED','EXPIRED');

CREATE TABLE public.neroxa_audit_logs (id uuid DEFAULT gen_random_uuid() NOT NULL, actor_id uuid, organization_id uuid, action text NOT NULL, resource_type text NOT NULL, resource_id uuid, details jsonb DEFAULT '{}'::jsonb NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.neroxa_billing_records (id uuid DEFAULT gen_random_uuid() NOT NULL, organization_id uuid NOT NULL, subscription_id uuid NOT NULL, reference_month date NOT NULL, amount numeric(12,2) NOT NULL, due_date date NOT NULL, paid_at timestamp with time zone, status neroxa_billing_status DEFAULT 'PENDING'::neroxa_billing_status NOT NULL, payment_method text, external_id text, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, gateway_provider text, gateway_payment_id text, gateway_status text, gateway_event_id text);
CREATE TABLE public.neroxa_client_contacts (id uuid DEFAULT gen_random_uuid() NOT NULL, client_id uuid NOT NULL, name text NOT NULL, role_title text, email text, phone text, whatsapp text, is_primary boolean DEFAULT false NOT NULL, active boolean DEFAULT true NOT NULL, notes text, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.neroxa_contract_signatures (id uuid DEFAULT gen_random_uuid() NOT NULL, contract_id uuid NOT NULL, party text NOT NULL, signer_user_id uuid, signer_name text NOT NULL, signer_document text, signer_role text, signed_at timestamp with time zone DEFAULT now() NOT NULL, contract_version integer NOT NULL, signature_method text DEFAULT 'ELECTRONIC_ACCEPTANCE'::text NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.neroxa_contracts (id uuid DEFAULT gen_random_uuid() NOT NULL, client_id uuid NOT NULL, proposal_id uuid, status text DEFAULT 'DRAFT'::text NOT NULL, contract_number text, title text NOT NULL, started_at date, ended_at date, signed_at timestamp with time zone, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, plan_id uuid, system_id uuid, commercial_model text DEFAULT 'SUBSCRIPTION'::text NOT NULL, billing_period text, recurring_value numeric(12,2), setup_value numeric(12,2) DEFAULT 0 NOT NULL, maintenance_value numeric(12,2), currency text DEFAULT 'BRL'::text NOT NULL, version integer DEFAULT 1 NOT NULL, signature_status text DEFAULT 'NOT_SENT'::text NOT NULL, public_signature_token uuid DEFAULT gen_random_uuid() NOT NULL, signature_requested_at timestamp with time zone, customer_signer_name text, customer_signer_document text, customer_signed_at timestamp with time zone, neroxa_signer_user_id uuid, neroxa_signer_name text, neroxa_signer_role text, neroxa_signed_at timestamp with time zone, issued_at timestamp with time zone, term_months integer, neroxa_entity_type text, neroxa_trade_name text, neroxa_legal_name text, neroxa_tax_id text);
CREATE TABLE public.neroxa_organizations (id uuid DEFAULT gen_random_uuid() NOT NULL, legal_name text NOT NULL, trade_name text, document text, email text, phone text, contact_name text, active boolean DEFAULT true NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, status text DEFAULT 'LEAD'::text NOT NULL, notes text, acquired_at timestamp with time zone, contracted_at timestamp with time zone, activated_at timestamp with time zone, paused_at timestamp with time zone, cancelled_at timestamp with time zone);
CREATE TABLE public.neroxa_plans (id uuid DEFAULT gen_random_uuid() NOT NULL, name text NOT NULL, slug text NOT NULL, description text, price_monthly numeric(12,2) DEFAULT 0 NOT NULL, setup_price numeric(12,2) DEFAULT 0 NOT NULL, billing_period neroxa_billing_period DEFAULT 'MONTHLY'::neroxa_billing_period NOT NULL, active boolean DEFAULT true NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, gateway_provider text, gateway_plan_id text, gateway_status text DEFAULT 'NOT_CONFIGURED'::text NOT NULL, gateway_synced_at timestamp with time zone, commercial_model text DEFAULT 'SUBSCRIPTION'::text NOT NULL, maintenance_price numeric(12,2), system_id uuid);
CREATE TABLE public.neroxa_platform_members (id uuid DEFAULT gen_random_uuid() NOT NULL, user_id uuid NOT NULL, role neroxa_platform_role DEFAULT 'SUPPORT'::neroxa_platform_role NOT NULL, active boolean DEFAULT true NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.neroxa_platform_settings (key text NOT NULL, value jsonb DEFAULT '{}'::jsonb NOT NULL, updated_by_user_id uuid, updated_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.neroxa_proposals (id uuid DEFAULT gen_random_uuid() NOT NULL, client_id uuid NOT NULL, status text DEFAULT 'DRAFT'::text NOT NULL, title text NOT NULL, notes text, valid_until date, sent_at timestamp with time zone, accepted_at timestamp with time zone, rejected_at timestamp with time zone, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, plan_id uuid, system_id uuid, commercial_model text DEFAULT 'SUBSCRIPTION'::text NOT NULL, billing_period text, recurring_value numeric(12,2), setup_value numeric(12,2) DEFAULT 0 NOT NULL, maintenance_value numeric(12,2), currency text DEFAULT 'BRL'::text NOT NULL, public_token uuid DEFAULT gen_random_uuid() NOT NULL, version integer DEFAULT 1 NOT NULL);
CREATE TABLE public.neroxa_provisioning_jobs (id uuid DEFAULT gen_random_uuid() NOT NULL, organization_id uuid NOT NULL, system_instance_id uuid, action text NOT NULL, status neroxa_provisioning_status DEFAULT 'PENDING'::neroxa_provisioning_status NOT NULL, payload jsonb DEFAULT '{}'::jsonb NOT NULL, error_message text, started_at timestamp with time zone, completed_at timestamp with time zone, created_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.neroxa_subscriptions (id uuid DEFAULT gen_random_uuid() NOT NULL, organization_id uuid NOT NULL, plan_id uuid NOT NULL, status neroxa_subscription_status DEFAULT 'TRIAL'::neroxa_subscription_status NOT NULL, price numeric(12,2) DEFAULT 0 NOT NULL, started_at timestamp with time zone DEFAULT now() NOT NULL, current_period_start date, current_period_end date, cancelled_at timestamp with time zone, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, gateway_provider text, gateway_subscription_id text, gateway_status text, checkout_url text, gateway_synced_at timestamp with time zone, contract_id uuid);
CREATE TABLE public.neroxa_system_domains (id uuid DEFAULT gen_random_uuid() NOT NULL, system_instance_id uuid NOT NULL, domain text NOT NULL, is_primary boolean DEFAULT false NOT NULL, status neroxa_domain_status DEFAULT 'PENDING'::neroxa_domain_status NOT NULL, verified_at timestamp with time zone, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.neroxa_system_instances (id uuid DEFAULT gen_random_uuid() NOT NULL, organization_id uuid NOT NULL, plan_id uuid, name text NOT NULL, system_type text NOT NULL, slug text NOT NULL, status neroxa_instance_status DEFAULT 'PROVISIONING'::neroxa_instance_status NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL, subscription_id uuid, system_id uuid);
CREATE TABLE public.neroxa_systems (id uuid DEFAULT gen_random_uuid() NOT NULL, name text NOT NULL, slug text NOT NULL, system_type text NOT NULL, description text, version text DEFAULT '1.0.0'::text NOT NULL, active boolean DEFAULT true NOT NULL, created_at timestamp with time zone DEFAULT now() NOT NULL, updated_at timestamp with time zone DEFAULT now() NOT NULL);

ALTER TABLE public.neroxa_audit_logs ADD CONSTRAINT "neroxa_audit_logs_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_billing_records ADD CONSTRAINT "neroxa_billing_records_amount_check" CHECK ((amount >= (0)::numeric));
ALTER TABLE public.neroxa_billing_records ADD CONSTRAINT "neroxa_billing_records_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_billing_records ADD CONSTRAINT "neroxa_billing_records_subscription_id_reference_month_key" UNIQUE (subscription_id, reference_month);
ALTER TABLE public.neroxa_client_contacts ADD CONSTRAINT "neroxa_client_contacts_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_contract_signatures ADD CONSTRAINT "neroxa_contract_signatures_party_check" CHECK ((party = ANY (ARRAY['CUSTOMER'::text, 'NEROXA'::text])));
ALTER TABLE public.neroxa_contract_signatures ADD CONSTRAINT "neroxa_contract_signatures_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_contracts ADD CONSTRAINT "neroxa_contracts_billing_period_check" CHECK (((billing_period IS NULL) OR (billing_period = ANY (ARRAY['MONTHLY'::text, 'YEARLY'::text, 'ONE_TIME'::text]))));
ALTER TABLE public.neroxa_contracts ADD CONSTRAINT "neroxa_contracts_commercial_model_check" CHECK ((commercial_model = ANY (ARRAY['SUBSCRIPTION'::text, 'PERMANENT'::text])));
ALTER TABLE public.neroxa_contracts ADD CONSTRAINT "neroxa_contracts_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_contracts ADD CONSTRAINT "neroxa_contracts_signature_status_check" CHECK ((signature_status = ANY (ARRAY['NOT_SENT'::text, 'PENDING_CUSTOMER'::text, 'PENDING_NEROXA'::text, 'SIGNED'::text, 'DECLINED'::text, 'CANCELLED'::text])));
ALTER TABLE public.neroxa_contracts ADD CONSTRAINT "neroxa_contracts_status_check" CHECK ((status = ANY (ARRAY['DRAFT'::text, 'ACTIVE'::text, 'SUSPENDED'::text, 'TERMINATED'::text, 'EXPIRED'::text])));
ALTER TABLE public.neroxa_organizations ADD CONSTRAINT "neroxa_organizations_email_not_blank" CHECK (((email IS NULL) OR (length(btrim(email)) > 0)));
ALTER TABLE public.neroxa_organizations ADD CONSTRAINT "neroxa_organizations_legal_name_not_blank" CHECK ((length(btrim(legal_name)) > 0));
ALTER TABLE public.neroxa_organizations ADD CONSTRAINT "neroxa_organizations_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_organizations ADD CONSTRAINT "neroxa_organizations_status_check" CHECK ((status = ANY (ARRAY['LEAD'::text, 'PROPOSAL'::text, 'NEGOTIATION'::text, 'CONTRACTED'::text, 'IMPLEMENTATION'::text, 'ACTIVE'::text, 'PAUSED'::text, 'DELINQUENT'::text, 'CANCELLED'::text])));
ALTER TABLE public.neroxa_plans ADD CONSTRAINT "neroxa_plans_commercial_model_check" CHECK ((commercial_model = ANY (ARRAY['SUBSCRIPTION'::text, 'PERMANENT'::text])));
ALTER TABLE public.neroxa_plans ADD CONSTRAINT "neroxa_plans_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_plans ADD CONSTRAINT "neroxa_plans_price_monthly_check" CHECK ((price_monthly >= (0)::numeric));
ALTER TABLE public.neroxa_plans ADD CONSTRAINT "neroxa_plans_setup_price_check" CHECK ((setup_price >= (0)::numeric));
ALTER TABLE public.neroxa_plans ADD CONSTRAINT "neroxa_plans_slug_key" UNIQUE (slug);
ALTER TABLE public.neroxa_platform_members ADD CONSTRAINT "neroxa_platform_members_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_platform_members ADD CONSTRAINT "neroxa_platform_members_user_id_key" UNIQUE (user_id);
ALTER TABLE public.neroxa_platform_settings ADD CONSTRAINT "neroxa_platform_settings_pkey" PRIMARY KEY (key);
ALTER TABLE public.neroxa_proposals ADD CONSTRAINT "neroxa_proposals_billing_period_check" CHECK (((billing_period IS NULL) OR (billing_period = ANY (ARRAY['MONTHLY'::text, 'YEARLY'::text, 'ONE_TIME'::text]))));
ALTER TABLE public.neroxa_proposals ADD CONSTRAINT "neroxa_proposals_commercial_model_check" CHECK ((commercial_model = ANY (ARRAY['SUBSCRIPTION'::text, 'PERMANENT'::text])));
ALTER TABLE public.neroxa_proposals ADD CONSTRAINT "neroxa_proposals_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_proposals ADD CONSTRAINT "neroxa_proposals_status_check" CHECK ((status = ANY (ARRAY['DRAFT'::text, 'SENT'::text, 'NEGOTIATION'::text, 'ACCEPTED'::text, 'REJECTED'::text, 'EXPIRED'::text, 'CANCELLED'::text])));
ALTER TABLE public.neroxa_provisioning_jobs ADD CONSTRAINT "neroxa_provisioning_jobs_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_subscriptions ADD CONSTRAINT "neroxa_subscriptions_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_subscriptions ADD CONSTRAINT "neroxa_subscriptions_price_check" CHECK ((price >= (0)::numeric));
ALTER TABLE public.neroxa_system_domains ADD CONSTRAINT "neroxa_system_domains_domain_format" CHECK (((length(TRIM(BOTH FROM domain)) > 0) AND (domain = lower(domain)) AND (POSITION((' '::text) IN (domain)) = 0) AND (POSITION(('/'::text) IN (domain)) = 0) AND (POSITION(('://'::text) IN (domain)) = 0)));
ALTER TABLE public.neroxa_system_domains ADD CONSTRAINT "neroxa_system_domains_domain_key" UNIQUE (domain);
ALTER TABLE public.neroxa_system_domains ADD CONSTRAINT "neroxa_system_domains_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_system_domains ADD CONSTRAINT "neroxa_system_domains_primary_not_disabled" CHECK ((NOT (is_primary AND (status = 'DISABLED'::neroxa_domain_status))));
ALTER TABLE public.neroxa_system_instances ADD CONSTRAINT "neroxa_system_instances_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_system_instances ADD CONSTRAINT "neroxa_system_instances_slug_key" UNIQUE (slug);
ALTER TABLE public.neroxa_systems ADD CONSTRAINT "neroxa_systems_pkey" PRIMARY KEY (id);
ALTER TABLE public.neroxa_systems ADD CONSTRAINT "neroxa_systems_slug_format" CHECK ((slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'::text));
ALTER TABLE public.neroxa_systems ADD CONSTRAINT "neroxa_systems_slug_key" UNIQUE (slug);
ALTER TABLE public.neroxa_systems ADD CONSTRAINT "neroxa_systems_type_check" CHECK ((system_type = ANY (ARRAY['DELIVERY'::text, 'FOOD'::text, 'CLINIC'::text, 'BEAUTY'::text, 'BARBER'::text, 'FITNESS'::text, 'CUSTOM'::text])));

CREATE VIEW public.neroxa_clients AS SELECT id,id AS organization_id,status,legal_name,trade_name,document AS tax_id,notes,acquired_at,contracted_at,activated_at,paused_at,cancelled_at,created_at,updated_at FROM public.neroxa_organizations;

SET check_function_bodies=off;

CREATE OR REPLACE FUNCTION public.activate_neroxa_contract_and_subscription(p_contract_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_contract public.neroxa_contracts%rowtype;
  v_existing uuid;
  v_subscription_id uuid;
  v_period_start date := current_date;
  v_period_end date;
  v_reference_month date := date_trunc('month', current_date)::date;
begin
  if not public.neroxa_has_platform_role(array['SUPER_ADMIN'::public.neroxa_platform_role, 'ADMIN'::public.neroxa_platform_role]) then raise exception 'Sem permissão para ativar contratos comerciais'; end if;
  select * into v_contract from public.neroxa_contracts where id = p_contract_id for update;
  if not found then raise exception 'Contrato não encontrado'; end if;
  if v_contract.status <> 'DRAFT' then raise exception 'Somente contratos em rascunho podem ser ativados'; end if;
  if v_contract.signature_status <> 'SIGNED' then raise exception 'O contrato precisa estar assinado pelas duas partes antes da ativação'; end if;
  if v_contract.proposal_id is not null and not exists (select 1 from public.neroxa_proposals p where p.id = v_contract.proposal_id and p.status = 'ACCEPTED') then raise exception 'O contrato só pode ser ativado após a aceitação da proposta vinculada'; end if;
  if v_contract.commercial_model = 'SUBSCRIPTION' then
    if v_contract.plan_id is null then raise exception 'Contrato de assinatura precisa estar vinculado a um plano'; end if;
    if v_contract.billing_period not in ('MONTHLY','YEARLY') then raise exception 'Contrato de assinatura precisa ter periodicidade mensal ou anual'; end if;
    if v_contract.recurring_value is null or v_contract.recurring_value <= 0 then raise exception 'Contrato de assinatura precisa ter valor recorrente válido'; end if;
    select s.id into v_existing from public.neroxa_subscriptions s where s.contract_id = p_contract_id limit 1;
    if v_existing is not null then
      perform set_config('neroxa.allow_contract_activation','true',true);
      update public.neroxa_contracts set status='ACTIVE', started_at=coalesce(started_at,current_date) where id=p_contract_id;
      return v_existing;
    end if;
    if exists (select 1 from public.neroxa_subscriptions s where s.organization_id=v_contract.client_id and s.plan_id=v_contract.plan_id and s.status in ('TRIAL','ACTIVE','PAUSED','PAST_DUE')) then raise exception 'Este cliente já possui uma assinatura não encerrada para este plano'; end if;
    if v_contract.billing_period='YEARLY' then v_period_end := (v_period_start + interval '1 year')::date; else v_period_end := (v_period_start + interval '1 month')::date; end if;
    insert into public.neroxa_subscriptions (organization_id,contract_id,plan_id,status,price,started_at,current_period_start,current_period_end,gateway_provider,gateway_status)
    values (v_contract.client_id,p_contract_id,v_contract.plan_id,'TRIAL',v_contract.recurring_value,now(),v_period_start,v_period_end,null,'NOT_CONFIGURED')
    returning id into v_subscription_id;
    insert into public.neroxa_billing_records (organization_id,subscription_id,reference_month,amount,due_date,status,payment_method,external_id,gateway_provider,gateway_payment_id,gateway_status,gateway_event_id)
    values (v_contract.client_id,v_subscription_id,v_reference_month,v_contract.recurring_value,v_period_start,'PENDING',null,null,null,null,'PENDING',null);
    perform set_config('neroxa.allow_contract_activation','true',true);
    update public.neroxa_contracts set status='ACTIVE', started_at=coalesce(started_at,current_date) where id=p_contract_id;
    return v_subscription_id;
  end if;
  perform set_config('neroxa.allow_contract_activation','true',true);
  update public.neroxa_contracts set status='ACTIVE', started_at=coalesce(started_at,current_date) where id=p_contract_id;
  return null;
end;
$function$;

CREATE OR REPLACE FUNCTION public.create_neroxa_client(p_legal_name text, p_trade_name text, p_tax_id text, p_notes text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
  insert into public.neroxa_organizations(legal_name, trade_name, document, notes, status)
  values (coalesce(nullif(btrim(p_legal_name),''), coalesce(nullif(btrim(p_trade_name),''),'Cliente')), nullif(btrim(p_trade_name),''), nullif(btrim(p_tax_id),''), p_notes, 'LEAD')
  returning id into v_id;
  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.create_neroxa_client_contact(p_client_id uuid, p_name text, p_role_title text, p_email text, p_phone text, p_whatsapp text, p_is_primary boolean, p_notes text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
  if p_is_primary then
    update public.neroxa_client_contacts set is_primary=false where client_id=p_client_id;
  end if;
  insert into public.neroxa_client_contacts(client_id,name,role_title,email,phone,whatsapp,is_primary,notes)
  values (p_client_id,p_name,p_role_title,p_email,p_phone,p_whatsapp,coalesce(p_is_primary,false),p_notes)
  returning id into v_id;
  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.guard_neroxa_implementation_write_path()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if current_setting('neroxa.implementation_write_path', true) is distinct from 'official' then
    raise exception 'Escrita de implantação deve ocorrer exclusivamente pelo fluxo oficial';
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.neroxa_has_platform_role(p_roles neroxa_platform_role[])
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select coalesce((auth.jwt() ->> 'aal') = 'aal2', false)
    and exists (
      select 1
      from public.neroxa_platform_members m
      where m.user_id = (select auth.uid())
        and m.active
        and m.role = any(p_roles)
    );
$function$;

CREATE OR REPLACE FUNCTION public.neroxa_prevent_instance_org_reassignment()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 IF NEW.organization_id IS DISTINCT FROM OLD.organization_id THEN
  RAISE EXCEPTION 'Instance organization reassignment forbidden'
   USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.neroxa_set_updated_at()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  new.updated_at = now();
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.prepare_neroxa_implementation_from_subscription(p_subscription_id uuid, p_name text, p_slug text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_subscription public.neroxa_subscriptions%rowtype;
  v_plan public.neroxa_plans%rowtype;
  v_instance public.neroxa_system_instances%rowtype;
  v_job public.neroxa_provisioning_jobs%rowtype;
  v_instance_id uuid;
begin
  if not public.neroxa_has_platform_role(array[
    'SUPER_ADMIN'::public.neroxa_platform_role,
    'ADMIN'::public.neroxa_platform_role,
    'SUPPORT'::public.neroxa_platform_role
  ]) then raise exception 'Sem permissão para preparar a implantação'; end if;

  if nullif(trim(p_name),'') is null or nullif(trim(p_slug),'') is null then
    raise exception 'Nome e slug da instância são obrigatórios';
  end if;

  select * into v_subscription from public.neroxa_subscriptions
  where id=p_subscription_id for update;
  if not found then raise exception 'Assinatura não encontrada'; end if;
  if v_subscription.status <> 'ACTIVE' then
    raise exception 'Somente assinaturas ativas podem iniciar uma implantação';
  end if;

  select * into v_plan from public.neroxa_plans where id=v_subscription.plan_id;
  if not found then raise exception 'Plano da assinatura não encontrado'; end if;
  if not v_plan.active then raise exception 'O plano da assinatura está inativo'; end if;
  if v_plan.commercial_model <> 'SUBSCRIPTION' then
    raise exception 'Somente assinaturas recorrentes podem iniciar este fluxo de implantação';
  end if;
  if v_plan.system_id is null then raise exception 'O plano não possui um sistema-base configurado'; end if;

  select * into v_instance from public.neroxa_system_instances
  where subscription_id=p_subscription_id limit 1;

  if found then
    if v_instance.status='ARCHIVED' then
      raise exception 'A implantação existente está arquivada e não pode ser reutilizada';
    end if;
    if v_instance.status='ACTIVE' then return v_instance.id; end if;
    if v_instance.status='SUSPENDED' then
      raise exception 'A implantação existente está suspensa e precisa ser reativada antes de uma nova preparação';
    end if;

    select * into v_job from public.neroxa_provisioning_jobs
    where system_instance_id=v_instance.id
    order by created_at desc,id desc limit 1;

    if found and v_job.status in ('PENDING','RUNNING') then return v_instance.id; end if;

    perform set_config('neroxa.implementation_write_path','official',true);

    insert into public.neroxa_provisioning_jobs
      (organization_id,system_instance_id,action,status,payload)
    values
      (v_subscription.organization_id,v_instance.id,'PROVISION_INSTANCE','PENDING',
       jsonb_build_object(
         'subscription_id',p_subscription_id,
         'plan_id',v_subscription.plan_id,
         'system_id',v_plan.system_id,
         'instance_id',v_instance.id,
         'retry',true
       ));

    return v_instance.id;
  end if;

  perform set_config('neroxa.implementation_write_path','official',true);

  insert into public.neroxa_system_instances
    (organization_id,plan_id,subscription_id,system_id,name,slug,system_type,status)
  values
    (v_subscription.organization_id,v_subscription.plan_id,p_subscription_id,
     v_plan.system_id,trim(p_name),lower(trim(p_slug)),
     coalesce(v_plan.slug,'CUSTOM'),'PROVISIONING')
  returning id into v_instance_id;

  insert into public.neroxa_provisioning_jobs
    (organization_id,system_instance_id,action,status,payload)
  values
    (v_subscription.organization_id,v_instance_id,'PROVISION_INSTANCE','PENDING',
     jsonb_build_object(
       'subscription_id',p_subscription_id,
       'plan_id',v_subscription.plan_id,
       'system_id',v_plan.system_id,
       'instance_id',v_instance_id,
       'retry',false
     ));

  return v_instance_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.prevent_neroxa_contract_commercial_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$ begin if old.status in ('ACTIVE','SUSPENDED','TERMINATED','EXPIRED') or old.signature_status='SIGNED' then if new.client_id is distinct from old.client_id or new.proposal_id is distinct from old.proposal_id or new.plan_id is distinct from old.plan_id or new.system_id is distinct from old.system_id or new.commercial_model is distinct from old.commercial_model or new.billing_period is distinct from old.billing_period or new.recurring_value is distinct from old.recurring_value or new.setup_value is distinct from old.setup_value or new.maintenance_value is distinct from old.maintenance_value or new.currency is distinct from old.currency or new.version is distinct from old.version or new.title is distinct from old.title or new.contract_number is distinct from old.contract_number then raise exception 'Commercial terms of a signed/contracted contract are immutable'; end if; end if; return new; end; $function$;

CREATE OR REPLACE FUNCTION public.record_neroxa_audit(p_action text, p_resource_type text, p_resource_id uuid DEFAULT NULL::uuid, p_organization_id uuid DEFAULT NULL::uuid, p_details jsonb DEFAULT '{}'::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;

  insert into public.neroxa_audit_logs (
    actor_id, organization_id, action, resource_type, resource_id, details
  )
  values (
    auth.uid(), p_organization_id, p_action, p_resource_type, p_resource_id, coalesce(p_details, '{}'::jsonb)
  )
  returning id into v_id;

  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reset_neroxa_domain_verification_on_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$ begin if new.domain is distinct from old.domain then new.status := 'PENDING'::public.neroxa_domain_status; new.verified_at := null; end if; return new; end; $function$;

CREATE OR REPLACE FUNCTION public.respond_neroxa_public_proposal(p_token uuid, p_action text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  proposal public.neroxa_proposals;
  next_status text;
begin
  if p_action not in ('ACCEPTED','REJECTED') then
    raise exception 'Ação inválida.';
  end if;

  select * into proposal
  from public.neroxa_proposals
  where public_token = p_token
  for update;

  if not found then
    raise exception 'Proposta não encontrada.';
  end if;

  if proposal.status not in ('SENT','NEGOTIATION') then
    raise exception 'Esta proposta não está disponível para resposta.';
  end if;

  if proposal.valid_until is not null and proposal.valid_until < current_date then
    update public.neroxa_proposals
      set status = 'EXPIRED', updated_at = now()
      where id = proposal.id;
    raise exception 'Esta proposta expirou.';
  end if;

  next_status := p_action;
  update public.neroxa_proposals
    set status = next_status,
        accepted_at = case when next_status = 'ACCEPTED' then now() else accepted_at end,
        rejected_at = case when next_status = 'REJECTED' then now() else rejected_at end,
        updated_at = now()
    where id = proposal.id;

  insert into public.neroxa_audit_logs(actor_id, organization_id, action, resource_type, resource_id, details)
  values (
    null,
    proposal.client_id,
    'PROPOSAL_PUBLIC_RESPONSE',
    'PROPOSAL',
    proposal.id,
    jsonb_build_object('status', next_status, 'channel', 'PUBLIC_LINK')
  );

  return jsonb_build_object('id', proposal.id, 'status', next_status);
end;
$function$;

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
$function$;

CREATE OR REPLACE FUNCTION public.set_neroxa_systems_updated_at()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  new.updated_at = now();
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.sign_neroxa_contract(p_contract_id uuid, p_signer_name text, p_signer_role text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ declare v_contract public.neroxa_contracts%rowtype; v_name text:=btrim(coalesce(p_signer_name,'')); v_role text:=btrim(coalesce(p_signer_role,'')); begin if not public.neroxa_has_platform_role(array['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role]) then raise exception 'Sem permissão para assinar contratos em nome da Neroxa'; end if; if length(v_name)<3 then raise exception 'Informe o nome do responsável pela Neroxa'; end if; if length(v_role)<2 then raise exception 'Informe o cargo do responsável pela Neroxa'; end if; select * into v_contract from public.neroxa_contracts where id=p_contract_id for update; if not found then raise exception 'Contrato não encontrado'; end if; if v_contract.signature_status='SIGNED' then return true; end if; if v_contract.signature_status<>'PENDING_NEROXA' then raise exception 'O contrato ainda não está aguardando assinatura da Neroxa'; end if; insert into public.neroxa_contract_signatures(contract_id,party,signer_user_id,signer_name,signer_role,signed_at,contract_version) values(v_contract.id,'NEROXA',auth.uid(),v_name,v_role,now(),v_contract.version); update public.neroxa_contracts set signature_status='SIGNED',neroxa_signer_user_id=auth.uid(),neroxa_signer_name=v_name,neroxa_signer_role=v_role,neroxa_signed_at=now(),signed_at=now() where id=v_contract.id; return true; end; $function$;

CREATE OR REPLACE FUNCTION public.sign_neroxa_contract_as_customer(p_token uuid, p_signer_name text, p_signer_document text, p_confirmed boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ declare v_contract public.neroxa_contracts%rowtype; v_name text:=btrim(coalesce(p_signer_name,'')); v_document text:=nullif(btrim(coalesce(p_signer_document,'')),''); begin if not p_confirmed then raise exception 'É necessário confirmar a leitura e concordância com o contrato'; end if; if length(v_name)<3 then raise exception 'Informe o nome completo do responsável pela assinatura'; end if; select * into v_contract from public.neroxa_contracts where public_signature_token=p_token for update; if not found then raise exception 'Link de assinatura inválido ou expirado'; end if; if v_contract.signature_status in ('PENDING_NEROXA','SIGNED') then return true; end if; if v_contract.signature_status<>'PENDING_CUSTOMER' then raise exception 'Este contrato não está aguardando assinatura do cliente'; end if; insert into public.neroxa_contract_signatures(contract_id,party,signer_name,signer_document,signed_at,contract_version) values(v_contract.id,'CUSTOMER',v_name,v_document,now(),v_contract.version); update public.neroxa_contracts set signature_status='PENDING_NEROXA',customer_signer_name=v_name,customer_signer_document=v_document,customer_signed_at=now() where id=v_contract.id; return true; end; $function$;

CREATE OR REPLACE FUNCTION public.sync_billing_with_subscription_terminal()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if old.status is distinct from new.status
     and new.status in ('CANCELLED','EXPIRED')
  then
    update public.neroxa_billing_records
    set status = 'CANCELLED'
    where subscription_id = new.id
      and status = 'PENDING';
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.sync_domains_with_instance_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.status = 'ARCHIVED' then
    update public.neroxa_system_domains
    set status = 'DISABLED'::neroxa_domain_status,
        updated_at = now()
    where system_instance_id = new.id
      and is_primary = false
      and status <> 'DISABLED'::neroxa_domain_status;
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.sync_instance_status_with_subscription()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if new.status in ('ACTIVE','PAUSED','CANCELLED') then
    update public.neroxa_system_instances
    set status = case
      when new.status = 'ACTIVE' then 'ACTIVE'::neroxa_instance_status
      when new.status = 'PAUSED' then 'SUSPENDED'::neroxa_instance_status
      when new.status = 'CANCELLED' then 'ARCHIVED'::neroxa_instance_status
    end,
    updated_at = now()
    where subscription_id = new.id;
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.sync_neroxa_contract_terminal_lifecycle()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_subscription record;
begin
  if new.status in ('TERMINATED','EXPIRED') and old.status is distinct from new.status then
    for v_subscription in
      select id, organization_id, status
      from public.neroxa_subscriptions
      where contract_id = new.id
        and status in ('TRIAL','ACTIVE','PAUSED','PAST_DUE')
      for update
    loop
      update public.neroxa_subscriptions
      set status = 'CANCELLED',
          cancelled_at = coalesce(cancelled_at, now()),
          updated_at = now()
      where id = v_subscription.id;

      insert into public.neroxa_audit_logs (
        actor_id,
        organization_id,
        action,
        resource_type,
        resource_id,
        details
      )
      values (
        auth.uid(),
        v_subscription.organization_id,
        'SUBSCRIPTION_STATUS_CHANGED',
        'SUBSCRIPTION',
        v_subscription.id,
        jsonb_build_object(
          'status', 'CANCELLED',
          'previousStatus', v_subscription.status,
          'reason', 'CONTRACT_TERMINAL_LIFECYCLE',
          'contractId', new.id,
          'contractStatus', new.status
        )
      );
    end loop;

    update public.neroxa_billing_records b
    set status = 'CANCELLED'
    where b.subscription_id in (
      select s.id
      from public.neroxa_subscriptions s
      where s.contract_id = new.id
    )
      and b.status = 'PENDING';
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.sync_neroxa_instance_from_provisioning_job()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_latest_status public.neroxa_provisioning_status;
begin
  if new.system_instance_id is null then
    return new;
  end if;

  select status
    into v_latest_status
    from public.neroxa_provisioning_jobs
   where system_instance_id = new.system_instance_id
   order by created_at desc, id desc
   limit 1;

  if v_latest_status = 'COMPLETED' then
    update public.neroxa_system_instances
       set status = 'ACTIVE',
           updated_at = now()
     where id = new.system_instance_id
       and status not in ('ARCHIVED', 'SUSPENDED');
  else
    update public.neroxa_system_instances
       set status = 'PROVISIONING',
           updated_at = now()
     where id = new.system_instance_id
       and status not in ('ARCHIVED', 'SUSPENDED');
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.transition_neroxa_client_status(p_client_id uuid, p_new_status text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  update public.neroxa_organizations
  set status = p_new_status, updated_at = now(),
      contracted_at = case when p_new_status = 'CONTRACTED' then coalesce(contracted_at, now()) else contracted_at end,
      activated_at = case when p_new_status = 'ACTIVE' then coalesce(activated_at, now()) else activated_at end,
      paused_at = case when p_new_status = 'PAUSED' then coalesce(paused_at, now()) else paused_at end,
      cancelled_at = case when p_new_status = 'CANCELLED' then coalesce(cancelled_at, now()) else cancelled_at end
  where id = p_client_id;
  return found;
end;
$function$;

CREATE OR REPLACE FUNCTION public.update_neroxa_client(p_client_id uuid, p_legal_name text, p_trade_name text, p_tax_id text, p_notes text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  update public.neroxa_organizations
  set legal_name = coalesce(nullif(btrim(p_legal_name),''), coalesce(nullif(btrim(p_trade_name),''), legal_name)),
      trade_name = nullif(btrim(p_trade_name),''),
      document = nullif(btrim(p_tax_id),''),
      notes = p_notes,
      updated_at = now()
  where id = p_client_id;
  return found;
end;
$function$;

CREATE OR REPLACE FUNCTION public.validate_neroxa_billing_record_integrity()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if tg_op = 'UPDATE' then
    if new.subscription_id is distinct from old.subscription_id
      or new.reference_month is distinct from old.reference_month
      or new.amount is distinct from old.amount
      or new.organization_id is distinct from old.organization_id
    then
      raise exception 'Dados estruturais da cobrança não podem ser alterados após a criação';
    end if;

    if old.status = 'PENDING' and new.status not in ('PENDING','PAID','OVERDUE','CANCELLED') then
      raise exception 'Transição de cobrança inválida: PENDING -> %', new.status;
    elsif old.status = 'OVERDUE' and new.status not in ('OVERDUE','PAID','CANCELLED') then
      raise exception 'Transição de cobrança inválida: OVERDUE -> %', new.status;
    elsif old.status = 'PAID' and new.status not in ('PAID','REFUNDED') then
      raise exception 'Transição de cobrança inválida: PAID -> %', new.status;
    elsif old.status in ('CANCELLED','REFUNDED') and new.status is distinct from old.status then
      raise exception 'Cobrança em estado terminal não pode ser reaberta';
    end if;
  end if;

  if new.status = 'PAID' then
    if new.paid_at is null then
      raise exception 'Cobrança paga precisa possuir paid_at';
    end if;
  elsif new.status in ('PENDING','OVERDUE','CANCELLED') then
    if new.paid_at is not null then
      raise exception 'Cobrança % não pode possuir paid_at', new.status;
    end if;
  elsif new.status = 'REFUNDED' then
    if new.paid_at is null then
      raise exception 'Cobrança reembolsada precisa possuir paid_at';
    end if;
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.validate_neroxa_contract_proposal_integrity()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_proposal public.neroxa_proposals%rowtype;
begin
  if new.proposal_id is null then
    return new;
  end if;

  select *
    into v_proposal
  from public.neroxa_proposals
  where id = new.proposal_id
  for share;

  if not found then
    raise exception 'Proposta vinculada ao contrato não encontrada';
  end if;

  if v_proposal.status <> 'ACCEPTED' then
    raise exception 'Contrato só pode ser criado a partir de proposta aceita';
  end if;

  if new.client_id is distinct from v_proposal.client_id
    or new.plan_id is distinct from v_proposal.plan_id
    or new.system_id is distinct from v_proposal.system_id
    or new.commercial_model is distinct from v_proposal.commercial_model
    or new.billing_period is distinct from v_proposal.billing_period
    or new.recurring_value is distinct from v_proposal.recurring_value
    or new.setup_value is distinct from v_proposal.setup_value
    or new.maintenance_value is distinct from v_proposal.maintenance_value
    or new.currency is distinct from v_proposal.currency
  then
    raise exception 'Dados comerciais do contrato não correspondem à proposta aceita';
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.validate_neroxa_contract_status_transition()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.status = old.status then return new; end if;
  if old.status = 'DRAFT' and new.status = 'ACTIVE' then
    if current_setting('neroxa.allow_contract_activation', true) is distinct from 'true' then
      raise exception 'Ativação de contrato deve ocorrer exclusivamente pelo fluxo oficial de ativação';
    end if;
  elsif old.status = 'DRAFT' and new.status not in ('DRAFT','ACTIVE') then
    raise exception 'Invalid contract transition: % -> %', old.status, new.status;
  elsif old.status = 'ACTIVE' and new.status not in ('SUSPENDED','TERMINATED','EXPIRED') then
    raise exception 'Invalid contract transition: % -> %', old.status, new.status;
  elsif old.status = 'SUSPENDED' and new.status not in ('ACTIVE','TERMINATED','EXPIRED') then
    raise exception 'Invalid contract transition: % -> %', old.status, new.status;
  elsif old.status in ('TERMINATED','EXPIRED') then
    raise exception 'Contract % is final and cannot transition to %', old.status, new.status;
  end if;
  if new.status = 'ACTIVE' and new.signature_status is distinct from 'SIGNED' then raise exception 'Contrato só pode ser ativado após as duas assinaturas'; end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.validate_neroxa_proposal_status_transition()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if new.status = old.status then
    return new;
  end if;

  if old.status = 'DRAFT' and new.status not in ('SENT','CANCELLED') then
    raise exception 'Invalid proposal transition: % -> %', old.status, new.status;
  end if;
  if old.status = 'SENT' and new.status not in ('NEGOTIATION','ACCEPTED','REJECTED','EXPIRED','CANCELLED') then
    raise exception 'Invalid proposal transition: % -> %', old.status, new.status;
  end if;
  if old.status = 'NEGOTIATION' and new.status not in ('SENT','ACCEPTED','REJECTED','EXPIRED','CANCELLED') then
    raise exception 'Invalid proposal transition: % -> %', old.status, new.status;
  end if;
  if old.status in ('ACCEPTED','REJECTED','EXPIRED','CANCELLED') then
    raise exception 'Proposal % is final and cannot transition to %', old.status, new.status;
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.validate_neroxa_subscription_integrity()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if tg_op = 'UPDATE' then
    if new.organization_id is distinct from old.organization_id
      or new.plan_id is distinct from old.plan_id
      or new.contract_id is distinct from old.contract_id
    then
      raise exception 'Organização, plano e contrato da assinatura não podem ser alterados após a criação';
    end if;

    if old.status = 'TRIAL' and new.status not in ('TRIAL','ACTIVE','CANCELLED','EXPIRED') then
      raise exception 'Transição de assinatura inválida: TRIAL -> %', new.status;
    elsif old.status = 'ACTIVE' and new.status not in ('ACTIVE','PAST_DUE','PAUSED','CANCELLED','EXPIRED') then
      raise exception 'Transição de assinatura inválida: ACTIVE -> %', new.status;
    elsif old.status = 'PAST_DUE' and new.status not in ('PAST_DUE','ACTIVE','PAUSED','CANCELLED') then
      raise exception 'Transição de assinatura inválida: PAST_DUE -> %', new.status;
    elsif old.status = 'PAUSED' and new.status not in ('PAUSED','ACTIVE','CANCELLED') then
      raise exception 'Transição de assinatura inválida: PAUSED -> %', new.status;
    elsif old.status in ('CANCELLED','EXPIRED') and new.status is distinct from old.status then
      raise exception 'Assinatura em estado terminal não pode ser reaberta';
    end if;
  end if;

  if new.current_period_start is not null
    and new.current_period_end is not null
    and new.current_period_end <= new.current_period_start
  then
    raise exception 'O fim do período da assinatura deve ser posterior ao início';
  end if;

  if new.status = 'CANCELLED' then
    if new.cancelled_at is null then
      raise exception 'Assinatura cancelada precisa possuir cancelled_at';
    end if;
  elsif new.cancelled_at is not null then
    raise exception 'Somente assinaturas canceladas podem possuir cancelled_at';
  end if;

  if new.status in ('ACTIVE','PAST_DUE','PAUSED','TRIAL')
    and new.current_period_start is null
  then
    raise exception 'Assinatura em ciclo ativo precisa possuir current_period_start';
  end if;

  if new.status in ('ACTIVE','PAST_DUE','PAUSED','TRIAL')
    and new.current_period_end is null
  then
    raise exception 'Assinatura em ciclo ativo precisa possuir current_period_end';
  end if;

  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_neroxa_public_contract(p_token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_contract public.neroxa_contracts%rowtype;
  v_client public.neroxa_organizations%rowtype;
begin
  select * into v_contract
  from public.neroxa_contracts
  where public_signature_token = p_token
    and signature_status in ('PENDING_CUSTOMER','PENDING_NEROXA','SIGNED')
  limit 1;

  if not found then raise exception 'Contrato não encontrado, indisponível ou já encerrado'; end if;

  select * into v_client from public.neroxa_organizations where id = v_contract.client_id limit 1;

  return jsonb_build_object(
    'id', v_contract.id,
    'contract_number', v_contract.contract_number,
    'title', v_contract.title,
    'status', v_contract.status,
    'signature_status', v_contract.signature_status,
    'version', v_contract.version,
    'commercial_model', v_contract.commercial_model,
    'billing_period', v_contract.billing_period,
    'recurring_value', v_contract.recurring_value,
    'setup_value', v_contract.setup_value,
    'maintenance_value', v_contract.maintenance_value,
    'currency', v_contract.currency,
    'issued_at', v_contract.issued_at,
    'term_months', v_contract.term_months,
    'started_at', v_contract.started_at,
    'customer_name', coalesce(v_client.trade_name, v_client.legal_name),
    'customer_document', v_client.document,
    'neroxa_entity_type', v_contract.neroxa_entity_type,
    'neroxa_trade_name', v_contract.neroxa_trade_name,
    'neroxa_legal_name', v_contract.neroxa_legal_name,
    'neroxa_tax_id', v_contract.neroxa_tax_id,
    'customer_signed_at', v_contract.customer_signed_at,
    'neroxa_signer_name', v_contract.neroxa_signer_name,
    'neroxa_signer_role', v_contract.neroxa_signer_role,
    'neroxa_signed_at', v_contract.neroxa_signed_at
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_neroxa_public_proposal(p_token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  result jsonb;
begin
  select jsonb_build_object(
    'id', p.id,
    'title', p.title,
    'status', p.status,
    'notes', p.notes,
    'valid_until', p.valid_until,
    'sent_at', p.sent_at,
    'accepted_at', p.accepted_at,
    'rejected_at', p.rejected_at,
    'commercial_model', p.commercial_model,
    'billing_period', p.billing_period,
    'recurring_value', p.recurring_value,
    'setup_value', p.setup_value,
    'maintenance_value', p.maintenance_value,
    'currency', p.currency,
    'version', p.version,
    'client_name', coalesce(c.trade_name, c.legal_name, 'Cliente'),
    'plan_name', pl.name,
    'system_name', s.name
  )
  into result
  from public.neroxa_proposals p
  left join public.neroxa_organizations o on o.id = p.client_id
  left join public.neroxa_clients c on c.organization_id = o.id
  left join public.neroxa_plans pl on pl.id = p.plan_id
  left join public.neroxa_systems s on s.id = p.system_id
  where p.public_token = p_token
    and p.status in ('SENT','NEGOTIATION','ACCEPTED');

  return result;
end;
$function$;
CREATE OR REPLACE FUNCTION public.delete_neroxa_system_instance_safely(p_instance_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare v_instance public.neroxa_system_instances%rowtype;
begin
  if not public.neroxa_has_platform_role(array['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role,'SUPPORT'::public.neroxa_platform_role]) then
    raise exception using errcode='42501', message='Você não tem permissão para excluir instâncias.';
  end if;
  select * into v_instance from public.neroxa_system_instances where id=p_instance_id for update;
  if not found then raise exception using errcode='P0002', message='INSTANCE_NOT_FOUND: A instância não foi encontrada ou já foi removida.'; end if;
  if v_instance.status <> 'ARCHIVED'::public.neroxa_instance_status then
    raise exception using errcode='P0001', message=format('INSTANCE_STATUS_NOT_ARCHIVED: A instância está em %s e só pode ser excluída quando estiver ARCHIVED.',v_instance.status);
  end if;
  if v_instance.subscription_id is not null then raise exception using errcode='P0001', message='INSTANCE_HAS_SUBSCRIPTION: Esta instância está vinculada a uma assinatura e não pode ser excluída.'; end if;
  if v_instance.system_id is not null then raise exception using errcode='P0001', message='INSTANCE_HAS_SYSTEM: Esta instância está vinculada a um sistema e não pode ser excluída.'; end if;
  if exists(select 1 from public.neroxa_system_domains d where d.system_instance_id=v_instance.id) then raise exception using errcode='P0001', message='INSTANCE_HAS_DOMAINS: Esta instância possui domínios vinculados e não pode ser excluída.'; end if;
  if exists(select 1 from public.neroxa_provisioning_jobs j where j.system_instance_id=v_instance.id) then raise exception using errcode='P0001', message='INSTANCE_HAS_PROVISIONING_HISTORY: Esta instância possui histórico de implantação e não pode ser excluída.'; end if;
  delete from public.neroxa_system_instances where id=v_instance.id;
  return jsonb_build_object('deleted',true,'instance_id',v_instance.id,'status',v_instance.status);
end;
$function$;

CREATE OR REPLACE FUNCTION public.retry_neroxa_provisioning_job(p_job_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_job public.neroxa_provisioning_jobs%rowtype;
  v_instance public.neroxa_system_instances%rowtype;
  v_existing uuid;
  v_new_job uuid;
begin
  if not public.neroxa_has_platform_role(array[
    'SUPER_ADMIN'::public.neroxa_platform_role,
    'ADMIN'::public.neroxa_platform_role,
    'SUPPORT'::public.neroxa_platform_role
  ]) then
    raise exception 'Sem permissão para tentar novamente o provisionamento';
  end if;

  select * into v_job from public.neroxa_provisioning_jobs
  where id=p_job_id for update;
  if not found then raise exception 'Job de provisionamento não encontrado'; end if;
  if v_job.status not in ('FAILED','CANCELLED') then
    raise exception 'Somente jobs falhos ou cancelados podem ser tentados novamente';
  end if;
  if v_job.system_instance_id is null then
    raise exception 'O job não está vinculado a uma instância';
  end if;

  select * into v_instance from public.neroxa_system_instances
  where id=v_job.system_instance_id for update;
  if not found then raise exception 'Instância do job não encontrada'; end if;
  if v_instance.status='ARCHIVED' then
    raise exception 'Uma instância arquivada não pode receber novo provisionamento';
  end if;

  select id into v_existing from public.neroxa_provisioning_jobs
  where system_instance_id=v_instance.id
    and status in ('PENDING','RUNNING')
    and id<>v_job.id
  order by created_at desc,id desc limit 1;
  if v_existing is not null then
    raise exception 'Já existe um job de provisionamento ativo para esta instância';
  end if;

  perform set_config('neroxa.implementation_write_path','official',true);

  insert into public.neroxa_provisioning_jobs
    (organization_id,system_instance_id,action,status,payload)
  values
    (v_job.organization_id,v_job.system_instance_id,v_job.action,'PENDING',
     jsonb_set(coalesce(v_job.payload,'{}'::jsonb),'{retry}','true'::jsonb,true))
  returning id into v_new_job;

  return v_new_job;
end;
$function$;

CREATE OR REPLACE FUNCTION public.transition_neroxa_instance_status(p_instance_id uuid, p_status neroxa_instance_status)
 RETURNS neroxa_instance_status
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare v_instance public.neroxa_system_instances%rowtype;
begin
  if not public.neroxa_has_platform_role(array['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role,'SUPPORT'::public.neroxa_platform_role]) then raise exception 'Sem permissão para alterar o status da instância'; end if;
  select * into v_instance from public.neroxa_system_instances where id=p_instance_id for update;
  if not found then raise exception 'Instância não encontrada'; end if;
  if v_instance.status=p_status then return v_instance.status; end if;
  if v_instance.status='ARCHIVED' then raise exception 'Uma instância arquivada não pode ter o status alterado'; end if;
  if v_instance.status='PROVISIONING' and p_status not in ('ACTIVE','SUSPENDED','ARCHIVED') then raise exception 'Uma instância em provisionamento só pode ficar ativa, suspensa ou arquivada'; end if;
  if v_instance.status='ACTIVE' and p_status not in ('SUSPENDED','ARCHIVED') then raise exception 'Uma instância ativa só pode ser suspensa ou arquivada'; end if;
  if v_instance.status='SUSPENDED' and p_status not in ('ACTIVE','ARCHIVED') then raise exception 'Uma instância suspensa só pode ser reativada ou arquivada'; end if;
  update public.neroxa_system_instances set status=p_status,updated_at=now() where id=p_instance_id;
  return p_status;
end;
$function$;

CREATE OR REPLACE FUNCTION public.update_neroxa_provisioning_job_status(p_job_id uuid, p_status neroxa_provisioning_status, p_error_message text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_job public.neroxa_provisioning_jobs%rowtype;
  v_latest_status public.neroxa_provisioning_status;
  v_now timestamptz := now();
begin
  if not public.neroxa_has_platform_role(array[
    'SUPER_ADMIN'::public.neroxa_platform_role,
    'ADMIN'::public.neroxa_platform_role,
    'SUPPORT'::public.neroxa_platform_role
  ]) then
    raise exception 'Sem permissão para atualizar o job de implantação';
  end if;

  select *
    into v_job
    from public.neroxa_provisioning_jobs
   where id = p_job_id
   for update;

  if not found then
    raise exception 'Job de implantação não encontrado';
  end if;

  if v_job.status in ('COMPLETED', 'FAILED', 'CANCELLED') then
    raise exception 'O job de implantação já foi encerrado';
  end if;

  if v_job.status = 'PENDING' and p_status not in ('RUNNING', 'FAILED', 'CANCELLED') then
    raise exception 'Um job pendente só pode iniciar, falhar ou ser cancelado';
  end if;

  if v_job.status = 'RUNNING' and p_status not in ('COMPLETED', 'FAILED', 'CANCELLED') then
    raise exception 'Um job em execução só pode concluir, falhar ou ser cancelado';
  end if;

  if v_job.system_instance_id is not null then
    perform 1
      from public.neroxa_system_instances
     where id = v_job.system_instance_id
     for update;

    if not found then
      raise exception 'Instância da implantação não encontrada';
    end if;
  end if;

  update public.neroxa_provisioning_jobs
     set status = p_status,
         error_message = case
           when p_status = 'FAILED' then nullif(trim(coalesce(p_error_message, '')), '')
           else null
         end,
         started_at = case
           when p_status = 'RUNNING' then coalesce(started_at, v_now)
           else started_at
         end,
         completed_at = case
           when p_status in ('COMPLETED', 'FAILED', 'CANCELLED') then coalesce(completed_at, v_now)
           else completed_at
         end
   where id = p_job_id;

  if v_job.system_instance_id is null then
    return;
  end if;

  select status
    into v_latest_status
    from public.neroxa_provisioning_jobs
   where system_instance_id = v_job.system_instance_id
   order by created_at desc, id desc
   limit 1;

  if v_latest_status = 'COMPLETED' then
    update public.neroxa_system_instances
       set status = 'ACTIVE',
           updated_at = v_now
     where id = v_job.system_instance_id
       and status <> 'ARCHIVED';
  else
    update public.neroxa_system_instances
       set status = 'PROVISIONING',
           updated_at = v_now
     where id = v_job.system_instance_id
       and status not in ('ARCHIVED', 'SUSPENDED');
  end if;
end;
$function$;
SET check_function_bodies=on;

CREATE TRIGGER trg_neroxa_billing_record_integrity BEFORE INSERT OR UPDATE ON public.neroxa_billing_records FOR EACH ROW EXECUTE FUNCTION validate_neroxa_billing_record_integrity();
CREATE TRIGGER trg_neroxa_billing_records_updated_at BEFORE UPDATE ON public.neroxa_billing_records FOR EACH ROW EXECUTE FUNCTION neroxa_set_updated_at();
CREATE TRIGGER trg_neroxa_contract_commercial_immutability BEFORE UPDATE ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION prevent_neroxa_contract_commercial_change();
CREATE TRIGGER trg_neroxa_contract_proposal_integrity BEFORE INSERT OR UPDATE OF proposal_id, client_id, plan_id, system_id, commercial_model, billing_period, recurring_value, setup_value, maintenance_value, currency ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION validate_neroxa_contract_proposal_integrity();
CREATE TRIGGER trg_neroxa_contract_status_transition BEFORE UPDATE OF status ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION validate_neroxa_contract_status_transition();
CREATE TRIGGER trg_sync_neroxa_contract_terminal_lifecycle AFTER UPDATE OF status ON public.neroxa_contracts FOR EACH ROW EXECUTE FUNCTION sync_neroxa_contract_terminal_lifecycle();
CREATE TRIGGER neroxa_organizations_set_updated_at BEFORE UPDATE ON public.neroxa_organizations FOR EACH ROW EXECUTE FUNCTION neroxa_set_updated_at();
CREATE TRIGGER trg_neroxa_plans_updated_at BEFORE UPDATE ON public.neroxa_plans FOR EACH ROW EXECUTE FUNCTION neroxa_set_updated_at();
CREATE TRIGGER trg_neroxa_platform_members_updated_at BEFORE UPDATE ON public.neroxa_platform_members FOR EACH ROW EXECUTE FUNCTION neroxa_set_updated_at();
CREATE TRIGGER trg_neroxa_proposal_status_transition BEFORE UPDATE OF status ON public.neroxa_proposals FOR EACH ROW EXECUTE FUNCTION validate_neroxa_proposal_status_transition();
CREATE TRIGGER trg_guard_neroxa_provisioning_job_insert BEFORE INSERT ON public.neroxa_provisioning_jobs FOR EACH ROW EXECUTE FUNCTION guard_neroxa_implementation_write_path();
CREATE TRIGGER trg_neroxa_sync_instance_from_provisioning_job AFTER UPDATE OF status ON public.neroxa_provisioning_jobs FOR EACH ROW WHEN ((old.status IS DISTINCT FROM new.status)) EXECUTE FUNCTION sync_neroxa_instance_from_provisioning_job();
CREATE TRIGGER trg_neroxa_subscription_integrity BEFORE INSERT OR UPDATE ON public.neroxa_subscriptions FOR EACH ROW EXECUTE FUNCTION validate_neroxa_subscription_integrity();
CREATE TRIGGER trg_neroxa_subscriptions_updated_at BEFORE UPDATE ON public.neroxa_subscriptions FOR EACH ROW EXECUTE FUNCTION neroxa_set_updated_at();
CREATE TRIGGER trg_sync_billing_with_subscription_terminal AFTER UPDATE OF status ON public.neroxa_subscriptions FOR EACH ROW WHEN ((old.status IS DISTINCT FROM new.status)) EXECUTE FUNCTION sync_billing_with_subscription_terminal();
CREATE TRIGGER trg_sync_instance_status_with_subscription AFTER UPDATE OF status ON public.neroxa_subscriptions FOR EACH ROW WHEN ((old.status IS DISTINCT FROM new.status)) EXECUTE FUNCTION sync_instance_status_with_subscription();
CREATE TRIGGER trg_neroxa_system_domains_reset_verification BEFORE UPDATE ON public.neroxa_system_domains FOR EACH ROW EXECUTE FUNCTION reset_neroxa_domain_verification_on_change();
CREATE TRIGGER trg_neroxa_system_domains_updated_at BEFORE UPDATE ON public.neroxa_system_domains FOR EACH ROW EXECUTE FUNCTION neroxa_set_updated_at();
CREATE TRIGGER neroxa_instance_org_immutable BEFORE UPDATE OF organization_id ON public.neroxa_system_instances FOR EACH ROW EXECUTE FUNCTION neroxa_prevent_instance_org_reassignment();
CREATE TRIGGER trg_guard_neroxa_system_instance_insert BEFORE INSERT ON public.neroxa_system_instances FOR EACH ROW EXECUTE FUNCTION guard_neroxa_implementation_write_path();
CREATE TRIGGER trg_neroxa_system_instances_updated_at BEFORE UPDATE ON public.neroxa_system_instances FOR EACH ROW EXECUTE FUNCTION neroxa_set_updated_at();
CREATE TRIGGER trg_sync_domains_with_instance_status AFTER UPDATE OF status ON public.neroxa_system_instances FOR EACH ROW WHEN ((old.status IS DISTINCT FROM new.status)) EXECUTE FUNCTION sync_domains_with_instance_status();
CREATE TRIGGER trg_set_neroxa_systems_updated_at BEFORE UPDATE ON public.neroxa_systems FOR EACH ROW EXECUTE FUNCTION set_neroxa_systems_updated_at();

-- Support fixture from historical schema; auth.users foreign keys omitted in the synthetic Auth fixture.
do $$ begin
  create type public.neroxa_support_ticket_status as enum ('OPEN','IN_PROGRESS','WAITING_CLIENT','RESOLVED','CLOSED');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.neroxa_support_ticket_priority as enum ('LOW','NORMAL','HIGH','URGENT');
exception when duplicate_object then null; end $$;

create table if not exists public.neroxa_support_tickets (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.neroxa_organizations(id) on delete cascade,
  subject text not null check (length(btrim(subject)) > 0),
  description text not null check (length(btrim(description)) > 0),
  category text not null default 'GENERAL',
  priority public.neroxa_support_ticket_priority not null default 'NORMAL',
  status public.neroxa_support_ticket_status not null default 'OPEN',
  assignee_user_id uuid,
  created_by_user_id uuid,
  last_response_at timestamptz,
  resolved_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.neroxa_support_messages (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references public.neroxa_support_tickets(id) on delete cascade,
  author_user_id uuid,
  body text not null check (length(btrim(body)) > 0),
  internal boolean not null default false,
  created_at timestamptz not null default now()
);

