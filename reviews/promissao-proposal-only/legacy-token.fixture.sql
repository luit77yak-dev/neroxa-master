-- Disposable CI fixture only; production preimages are separately pinned.
ALTER TABLE public.neroxa_proposals ADD COLUMN IF NOT EXISTS sent_at timestamptz;
ALTER TABLE public.neroxa_proposals ADD COLUMN IF NOT EXISTS updated_at timestamptz;
ALTER TABLE public.neroxa_proposals ADD COLUMN IF NOT EXISTS public_token uuid NOT NULL DEFAULT gen_random_uuid();
ALTER TABLE public.neroxa_systems ADD COLUMN IF NOT EXISTS name text;
CREATE TABLE IF NOT EXISTS public.neroxa_clients(organization_id uuid,trade_name text,legal_name text);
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
