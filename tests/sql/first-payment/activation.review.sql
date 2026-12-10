-- REVIEW CANDIDATE ONLY. Not a migration or production authorization.
-- Ref #109. This file is restricted to the synthetic PostgreSQL fixture.
-- Period dates are intentionally unchanged; provisioned access/renewal remains a separate blocker.
DO $fixture_guard$
BEGIN
  IF current_database() <> 'neroxa_first_payment_fixture' THEN
    RAISE EXCEPTION 'This candidate may only run in the isolated fixture database';
  END IF;
END;
$fixture_guard$;

CREATE OR REPLACE FUNCTION public.activate_neroxa_contract_and_subscription(p_contract_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_contract public.neroxa_contracts%rowtype;
  v_existing uuid;
  v_proposal public.neroxa_proposals%rowtype;
  v_first_amount numeric;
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
    -- New monthly contracts: only the first invoice includes the agreed setup.
    -- Existing subscriptions and non-monthly models retain their previous path.
    v_first_amount := v_contract.recurring_value;
    if v_contract.billing_period = 'MONTHLY' then
      if v_contract.proposal_id is null or v_contract.system_id is null
         or v_contract.currency is distinct from 'BRL'
         or v_contract.setup_value is null or v_contract.setup_value < 0
         or v_contract.setup_value::text in ('NaN','Infinity','-Infinity')
         or v_contract.recurring_value::text in ('NaN','Infinity','-Infinity')
         or coalesce(v_contract.maintenance_value,0) <> 0 then
        raise exception 'Condições inválidas para primeira cobrança mensal';
      end if;
      select * into v_proposal from public.neroxa_proposals
        where id = v_contract.proposal_id for share;
      if not found
         or v_proposal.status is distinct from 'ACCEPTED'
         or v_proposal.client_id is distinct from v_contract.client_id
         or v_proposal.plan_id is distinct from v_contract.plan_id
         or v_proposal.system_id is distinct from v_contract.system_id
         or v_proposal.commercial_model is distinct from 'SUBSCRIPTION'
         or v_proposal.billing_period is distinct from 'MONTHLY'
         or v_proposal.currency is distinct from v_contract.currency
         or v_proposal.setup_value is distinct from v_contract.setup_value
         or v_proposal.recurring_value is distinct from v_contract.recurring_value
         or coalesce(v_proposal.maintenance_value,0) <> 0 then
        raise exception 'Condições da proposta aceita divergem do contrato';
      end if;
      v_first_amount := v_contract.setup_value + v_contract.recurring_value;
      if v_first_amount <= 0 or v_first_amount > 9999999999.99 then
        raise exception 'Primeira cobrança fora do intervalo financeiro';
      end if;
    end if;
    if exists (select 1 from public.neroxa_subscriptions s where s.organization_id=v_contract.client_id and s.plan_id=v_contract.plan_id and s.status in ('TRIAL','ACTIVE','PAUSED','PAST_DUE')) then raise exception 'Este cliente já possui uma assinatura não encerrada para este plano'; end if;
    if v_contract.billing_period='YEARLY' then v_period_end := (v_period_start + interval '1 year')::date; else v_period_end := (v_period_start + interval '1 month')::date; end if;
    insert into public.neroxa_subscriptions (organization_id,contract_id,plan_id,status,price,started_at,current_period_start,current_period_end,gateway_provider,gateway_status)
    values (v_contract.client_id,p_contract_id,v_contract.plan_id,'TRIAL',v_contract.recurring_value,now(),v_period_start,v_period_end,null,'NOT_CONFIGURED')
    returning id into v_subscription_id;
    insert into public.neroxa_billing_records (organization_id,subscription_id,reference_month,amount,due_date,status,payment_method,external_id,gateway_provider,gateway_payment_id,gateway_status,gateway_event_id)
    values (v_contract.client_id,v_subscription_id,v_reference_month,v_first_amount,v_period_start,'PENDING',null,null,null,null,'PENDING',null);
    perform set_config('neroxa.allow_contract_activation','true',true);
    update public.neroxa_contracts set status='ACTIVE', started_at=coalesce(started_at,current_date) where id=p_contract_id;
    return v_subscription_id;
  end if;
  perform set_config('neroxa.allow_contract_activation','true',true);
  update public.neroxa_contracts set status='ACTIVE', started_at=coalesce(started_at,current_date) where id=p_contract_id;
  return null;
end;
$function$;
