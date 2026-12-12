-- Exact captured production functions for disposable fixture ONLY, not migrations.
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

CREATE OR REPLACE FUNCTION public.prevent_neroxa_contract_commercial_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$ begin if old.status in ('ACTIVE','SUSPENDED','TERMINATED','EXPIRED') or old.signature_status='SIGNED' then if new.client_id is distinct from old.client_id or new.proposal_id is distinct from old.proposal_id or new.plan_id is distinct from old.plan_id or new.system_id is distinct from old.system_id or new.commercial_model is distinct from old.commercial_model or new.billing_period is distinct from old.billing_period or new.recurring_value is distinct from old.recurring_value or new.setup_value is distinct from old.setup_value or new.maintenance_value is distinct from old.maintenance_value or new.currency is distinct from old.currency or new.version is distinct from old.version or new.title is distinct from old.title or new.contract_number is distinct from old.contract_number then raise exception 'Commercial terms of a signed/contracted contract are immutable'; end if; end if; return new; end; $function$;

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
