-- Synthetic schema only. Never connect this suite to a production database.
\set ON_ERROR_STOP on
DO $$
BEGIN
  IF current_database() <> 'neroxa_first_payment_fixture' THEN
    RAISE EXCEPTION 'Not the isolated fixture database';
  END IF;
END;
$$;

CREATE TYPE public.neroxa_platform_role AS ENUM ('SUPER_ADMIN','ADMIN','SUPPORT');
CREATE FUNCTION public.neroxa_has_platform_role(allowed public.neroxa_platform_role[])
RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT coalesce(current_setting('neroxa.fixture.role',true) = ANY(allowed::text[]),false)
$$;

CREATE TABLE public.neroxa_proposals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id uuid NOT NULL,
  plan_id uuid,
  system_id uuid,
  status text NOT NULL,
  commercial_model text NOT NULL,
  billing_period text,
  currency text NOT NULL DEFAULT 'BRL',
  setup_value numeric(12,2) NOT NULL DEFAULT 0,
  recurring_value numeric(12,2),
  maintenance_value numeric(12,2)
);
CREATE TABLE public.neroxa_contracts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  proposal_id uuid REFERENCES public.neroxa_proposals(id),
  client_id uuid NOT NULL,
  plan_id uuid,
  system_id uuid,
  status text NOT NULL DEFAULT 'DRAFT',
  signature_status text NOT NULL DEFAULT 'SIGNED',
  commercial_model text NOT NULL DEFAULT 'SUBSCRIPTION',
  billing_period text DEFAULT 'MONTHLY',
  currency text NOT NULL DEFAULT 'BRL',
  setup_value numeric(12,2) NOT NULL DEFAULT 0,
  recurring_value numeric(12,2),
  maintenance_value numeric(12,2),
  started_at date
);
CREATE TABLE public.neroxa_subscriptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  contract_id uuid REFERENCES public.neroxa_contracts(id),
  plan_id uuid NOT NULL,
  status text NOT NULL,
  price numeric(12,2) NOT NULL,
  started_at timestamptz NOT NULL,
  current_period_start date,
  current_period_end date,
  gateway_provider text,
  gateway_status text
);
CREATE UNIQUE INDEX fixture_contract_unique ON public.neroxa_subscriptions(contract_id)
  WHERE contract_id IS NOT NULL;
CREATE UNIQUE INDEX fixture_active_plan_unique ON public.neroxa_subscriptions(organization_id,plan_id)
  WHERE status IN ('TRIAL','ACTIVE','PAUSED','PAST_DUE');
CREATE TABLE public.neroxa_billing_records (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  subscription_id uuid NOT NULL REFERENCES public.neroxa_subscriptions(id),
  reference_month date NOT NULL,
  amount numeric(12,2) NOT NULL,
  due_date date NOT NULL,
  status text NOT NULL,
  payment_method text,
  external_id text,
  gateway_provider text,
  gateway_payment_id text,
  gateway_status text,
  gateway_event_id text,
  UNIQUE(subscription_id,reference_month)
);

-- Helper creates only synthetic signed contracts and accepted proposals.
CREATE FUNCTION public.fixture_contract(setup numeric, monthly numeric, period text DEFAULT 'MONTHLY')
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  org uuid := gen_random_uuid();
  plan uuid := gen_random_uuid();
  system uuid := gen_random_uuid();
  proposal uuid;
  contract uuid;
BEGIN
  INSERT INTO public.neroxa_proposals
    (client_id,plan_id,system_id,status,commercial_model,billing_period,setup_value,recurring_value)
    VALUES (org,plan,system,'ACCEPTED','SUBSCRIPTION',period,setup,monthly)
    RETURNING id INTO proposal;
  INSERT INTO public.neroxa_contracts
    (proposal_id,client_id,plan_id,system_id,billing_period,setup_value,recurring_value)
    VALUES (proposal,org,plan,system,period,setup,monthly) RETURNING id INTO contract;
  RETURN contract;
END;
$$;
