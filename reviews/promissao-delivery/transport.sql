CREATE FUNCTION neroxa_promissao_delivery.dispatch(a text,claims jsonb,cid uuid,input_payload jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET timezone='America/Sao_Paulo'
AS $dispatch$
DECLARE c neroxa_promissao_delivery.cases; l neroxa_promissao_delivery.leases;
 p public.neroxa_proposals; d neroxa_preacceptance.proposal_decisions; row_contract public.neroxa_contracts;
 approvals neroxa_promissao_delivery.provisioning_approvals; n neroxa_preacceptance.native_preparations;
 doc jsonb; packet jsonb; answer jsonb; u uuid; body_text text; digest text; lease_action text;
 owner_action boolean; document_read boolean; instance_id uuid;
 prior_claims text:=current_setting('request.jwt.claims',true);
 prior_action text:=current_setting('neroxa.delivery_action',true);
 prior_contract text:=current_setting('neroxa.delivery_contract',true);
 prior_activation text:=current_setting('neroxa.allow_contract_activation',true);
BEGIN
 owner_action:=a IN ('review_contract','customer_sign','review_operational','accept_operational',
  'training_snapshot','training_tv','training_quote','training_create','training_advance');
 IF owner_action IS NULL OR current_setting('role',true)<>'none' OR
 (owner_action AND session_user<>'neroxa_promissao_owner_runtime') OR
 (NOT owner_action AND session_user<>'neroxa_promissao_runtime') OR
 jsonb_typeof(claims) IS DISTINCT FROM 'object' OR octet_length(claims::text)>4096 OR
 claims-ARRAY['sub','session_id','role','aud','iss','aal','exp']<>'{}'::jsonb OR
 claims->>'role' IS DISTINCT FROM 'authenticated' OR claims->>'aud' IS DISTINCT FROM 'authenticated' OR
 claims->>'iss' IS DISTINCT FROM 'https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1' OR
 claims->>'aal' IS DISTINCT FROM 'aal2' OR jsonb_typeof(claims->'exp') IS DISTINCT FROM 'number' OR
 coalesce(claims->>'exp','') !~ '^[0-9]{1,12}$' OR
 jsonb_typeof(input_payload) IS DISTINCT FROM 'object' OR octet_length(input_payload::text)>100000
 THEN RAISE EXCEPTION 'DELIVERY_TRANSPORT_DENIED' USING ERRCODE='42501'; END IF;
 lease_action:=CASE WHEN a LIKE 'training_%' THEN 'training' ELSE a END;
 document_read:=a IN ('review_contract','review_provider_contract');
 IF document_read THEN
  SELECT * INTO c FROM neroxa_promissao_delivery.cases WHERE contract_id=cid FOR SHARE NOWAIT;
 ELSE
  SELECT * INTO c FROM neroxa_promissao_delivery.cases WHERE contract_id=cid FOR UPDATE NOWAIT;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'DELIVERY_SCOPE_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO l FROM neroxa_promissao_delivery.leases WHERE contract_id=cid AND action=lease_action FOR SHARE NOWAIT;
 IF NOT FOUND OR l.revoked_at IS NOT NULL OR clock_timestamp()<l.starts_at OR clock_timestamp()>=l.expires_at
 OR claims->>'sub' IS DISTINCT FROM l.subject_id::text OR claims->>'session_id' IS DISTINCT FROM l.session_id::text
 OR (claims->>'exp')::numeric<=extract(epoch FROM clock_timestamp())
 THEN RAISE EXCEPTION 'DELIVERY_LEASE_DENIED' USING ERRCODE='42501'; END IF;
 PERFORM set_config('request.jwt.claims',claims::text,true);
 PERFORM set_config('neroxa.delivery_contract',cid::text,true);
 PERFORM set_config('neroxa.delivery_action',lease_action,true);
 u:=CASE WHEN owner_action THEN neroxa_preacceptance.customer_actor(c.organization_id)
         ELSE neroxa_preacceptance.platform_actor() END;
 IF u IS DISTINCT FROM l.subject_id OR (owner_action AND u IS DISTINCT FROM c.owner_id)
 OR (a IN ('issue_contract','review_provider_contract','provider_sign') AND u IS DISTINCT FROM c.provider_id)
 THEN RAISE EXCEPTION 'DELIVERY_ACTOR_DENIED' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM auth.sessions s JOIN auth.users au ON au.id=s.user_id
 WHERE s.id=l.session_id AND s.user_id=u AND (s.not_after IS NULL OR s.not_after>clock_timestamp())
 AND au.deleted_at IS NULL AND au.email_confirmed_at IS NOT NULL
 AND (au.banned_until IS NULL OR au.banned_until<=clock_timestamp()) FOR SHARE OF s,au;
 IF NOT FOUND THEN RAISE EXCEPTION 'DELIVERY_SESSION_DENIED' USING ERRCODE='42501'; END IF;
 IF owner_action THEN
  PERFORM 1 FROM public.neroxa_organization_members WHERE organization_id=c.organization_id
   AND user_id=u AND active AND role='OWNER' FOR SHARE;
 ELSE
  PERFORM 1 FROM public.neroxa_platform_members WHERE user_id=u AND active AND role IN ('ADMIN','SUPER_ADMIN') FOR SHARE;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'DELIVERY_MEMBERSHIP_DENIED' USING ERRCODE='42501'; END IF;

 SELECT * INTO STRICT p FROM public.neroxa_proposals WHERE id=c.proposal_id FOR SHARE;
 SELECT * INTO STRICT d FROM neroxa_preacceptance.proposal_decisions WHERE proposal_id=p.id FOR SHARE;
 doc:=neroxa_preacceptance.proposal_document(p.id);
 IF p.status IS DISTINCT FROM 'ACCEPTED' OR p.client_id IS DISTINCT FROM c.organization_id OR p.accepted_at IS NULL
 OR p.version IS DISTINCT FROM 1 OR p.setup_value IS DISTINCT FROM 149.90::numeric
 OR p.recurring_value IS DISTINCT FROM 99.90::numeric OR p.maintenance_value IS NOT NULL
 OR p.custom_scope IS DISTINCT FROM '["assist_textual","catalogo","central","clientes","cozinha","historico","loja","pdv","registro_externo","suporte","tv"]'::jsonb
 OR d.decision IS DISTINCT FROM 'ACCEPTED' OR d.actor_id IS DISTINCT FROM c.owner_id OR d.document IS DISTINCT FROM doc
 OR encode(sha256(convert_to(doc::text,'UTF8')),'hex') IS DISTINCT FROM c.accepted_sha256
 THEN RAISE EXCEPTION 'DELIVERY_ACCEPTED_PROPOSAL_MISMATCH' USING ERRCODE='42501'; END IF;
 IF document_read THEN
  SELECT * INTO row_contract FROM public.neroxa_contracts WHERE id=cid FOR SHARE NOWAIT;
 ELSE
  SELECT * INTO row_contract FROM public.neroxa_contracts WHERE id=cid FOR UPDATE NOWAIT;
 END IF;
 IF FOUND THEN
  IF row_contract.proposal_id IS DISTINCT FROM p.id OR row_contract.client_id IS DISTINCT FROM c.organization_id
  OR NOT EXISTS(SELECT FROM neroxa_preacceptance.contract_instruments i WHERE i.contract_id=cid
      AND i.body_sha256=c.instrument_sha256 AND i.proposal_snapshot=doc AND i.contract_version=row_contract.version)
  THEN RAISE EXCEPTION 'DELIVERY_CONTRACT_MISMATCH'; END IF;
 ELSIF a<>'issue_contract' THEN RAISE EXCEPTION 'DELIVERY_CONTRACT_REQUIRED'; END IF;

 CASE a
 WHEN 'issue_contract' THEN
  body_text:=input_payload->>'body';
  IF input_payload-ARRAY['body','proposal_id']<>'{}'::jsonb
  OR input_payload->>'proposal_id' IS DISTINCT FROM c.proposal_id::text OR jsonb_typeof(input_payload->'body') IS DISTINCT FROM 'string'
  OR length(btrim(body_text)) NOT BETWEEN 100 AND 12000 OR octet_length(body_text)>48000
  OR left(body_text,1)=chr(65279) OR body_text ~* '\[[^]]*(a pactuar|a confirmar|preencher|pendente|●)[^]]*\]'
  OR body_text ~* '(minuta confidencial|minuta não assinável|não assinar sem revisão|\mHOLD\M)'
  OR encode(sha256(convert_to(body_text,'UTF8')),'hex') IS DISTINCT FROM c.instrument_sha256
  THEN RAISE EXCEPTION 'DELIVERY_INSTRUMENT_MISMATCH'; END IF;
  IF row_contract.id IS NULL THEN
   IF c.signature_deadline<=clock_timestamp() THEN RAISE EXCEPTION 'DELIVERY_SIGNATURE_WINDOW_EXPIRED'; END IF;
   INSERT INTO public.neroxa_contracts(id,client_id,proposal_id,plan_id,system_id,status,signature_status,
    title,version,commercial_model,billing_period,currency,recurring_value,setup_value,maintenance_value,custom_scope,custom_scope_version)
   VALUES(cid,p.client_id,p.id,p.plan_id,p.system_id,'DRAFT','NOT_SENT',p.title,1,p.commercial_model,
    p.billing_period,p.currency,p.recurring_value,p.setup_value,p.maintenance_value,p.custom_scope,p.custom_scope_version);
   digest:=neroxa_preacceptance.register_instrument(cid,1,body_text,c.review_reference);
   IF digest IS DISTINCT FROM c.instrument_sha256 THEN RAISE EXCEPTION 'DELIVERY_INSTRUMENT_READBACK'; END IF;
   packet:=neroxa_preacceptance.issue_contract(cid);
   IF NOT EXISTS(SELECT FROM public.neroxa_contracts k WHERE k.id=cid AND k.signature_status='PENDING_CUSTOMER'
      AND k.neroxa_signer_name=btrim(c.provider_name) AND k.neroxa_signer_role=btrim(c.provider_role))
   THEN RAISE EXCEPTION 'DELIVERY_PROVIDER_PROFILE_MISMATCH'; END IF;
   INSERT INTO neroxa_preacceptance.signature_authorizations(contract_id,document,customer_id,provider_id,
    customer_name,provider_name,provider_role,review_reference,expires_at)
   VALUES(cid,packet,c.owner_id,c.provider_id,c.customer_name,c.provider_name,c.provider_role,c.review_reference,c.signature_deadline);
   INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
   VALUES(u,c.organization_id,'CUSTOM_INSTRUMENT_REGISTERED','CONTRACT',cid,
    jsonb_build_object('version',1,'sha256',digest,'accepted_sha256',c.accepted_sha256));
  END IF;
  SELECT document INTO STRICT packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid;
  IF packet IS DISTINCT FROM neroxa_preacceptance.contract_document(cid) THEN RAISE EXCEPTION 'DELIVERY_PACKET_DRIFT'; END IF;
  answer:=jsonb_build_object('contract_id',cid,'version',1,'sha256',c.instrument_sha256,'registered',true,'issued',true);
 WHEN 'review_contract','review_provider_contract' THEN
  SELECT document INTO STRICT packet FROM neroxa_preacceptance.contract_packets WHERE contract_id=cid FOR SHARE;
  IF input_payload<>'{}'::jsonb OR packet IS DISTINCT FROM neroxa_preacceptance.contract_document(cid)
  THEN RAISE EXCEPTION 'DELIVERY_PACKET_DRIFT'; END IF;
  answer:=jsonb_build_object('document',packet,'signingAvailable',neroxa_preacceptance.signature_authorized(
   cid,packet,CASE WHEN owner_action THEN 'CUSTOMER' ELSE 'NEROXA' END,NULL,NULL,false));
 WHEN 'customer_sign','provider_sign' THEN
  IF input_payload-ARRAY['expected','name','signerRole','confirmed']<>'{}'::jsonb OR input_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb
  OR neroxa_preacceptance.signature_authorized(cid,input_payload->'expected',
    CASE WHEN owner_action THEN 'CUSTOMER' ELSE 'NEROXA' END,input_payload->>'name',input_payload->>'signerRole',true) IS DISTINCT FROM true
  THEN RAISE EXCEPTION 'DELIVERY_SIGNATURE_DENIED' USING ERRCODE='42501'; END IF;
  IF owner_action THEN
   PERFORM neroxa_preacceptance.customer_sign(cid,input_payload->'expected',input_payload->>'name',true);
  ELSE
   PERFORM neroxa_preacceptance.provider_sign(cid,input_payload->'expected',input_payload->>'name',input_payload->>'signerRole',true);
  END IF;
  answer:='{"ok":true}'::jsonb;
 WHEN 'prepare_instance' THEN
  doc:=neroxa_preacceptance.prepare_closed_environment(cid,c.organization_id,(input_payload->>'until')::timestamptz);
  answer:=neroxa_preacceptance.allocate_native_preparation(cid,(doc->>'preparation_id')::uuid);
 WHEN 'stage_setup' THEN
  answer:=neroxa_preacceptance.stage_closed_store_setup(cid,(input_payload->>'instance_id')::uuid,(input_payload->>'revision')::integer,input_payload->'setup');
 WHEN 'open_training' THEN
  PERFORM neroxa_preacceptance.open_training(cid,(input_payload->>'instance_id')::uuid,c.owner_id,(input_payload->>'until')::timestamptz);
  answer:='{"ok":true}'::jsonb;
 WHEN 'close_training' THEN
  PERFORM neroxa_preacceptance.close_training(cid);
  answer:='{"ok":true}'::jsonb;
 WHEN 'record_qualification' THEN
  IF NOT EXISTS(SELECT FROM neroxa_preacceptance.closed_store_setup s WHERE s.contract_id=cid
     AND s.instance_id=(input_payload->>'instance_id')::uuid)
  THEN RAISE EXCEPTION 'DELIVERY_SETUP_REQUIRED'; END IF;
  digest:=neroxa_preacceptance.record_qualification_report(cid,(input_payload->>'instance_id')::uuid,input_payload->'report');
  answer:=jsonb_build_object('sha256',digest);
 WHEN 'mark_ready' THEN
  IF EXISTS(SELECT FROM neroxa_preacceptance.training_windows WHERE contract_id=cid AND revoked_at IS NULL AND expires_at>clock_timestamp())
  THEN RAISE EXCEPTION 'DELIVERY_CLOSE_TRAINING_FIRST'; END IF;
  PERFORM neroxa_preacceptance.mark_ready(cid,input_payload->>'sha256');
  answer:='{"ok":true}'::jsonb;
 WHEN 'review_operational' THEN
  answer:=neroxa_preacceptance.operational_document(cid);
 WHEN 'accept_operational' THEN
  answer:=neroxa_preacceptance.confirm_operational_document(cid,input_payload->'expected',input_payload->'confirmed'='true'::jsonb);
  INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
  SELECT u,c.organization_id,'CUSTOM_OPERATIONAL_ACCEPTED','CONTRACT',cid,
   jsonb_build_object('evidence_sha256',answer->>'evidence_sha256','instrument_sha256',c.instrument_sha256)
  WHERE NOT EXISTS(SELECT FROM public.neroxa_audit_logs WHERE resource_id=cid AND action='CUSTOM_OPERATIONAL_ACCEPTED');
 WHEN 'inspect_admission' THEN
  answer:=neroxa_preacceptance.native_admission_preflight(cid,(input_payload->>'instance_id')::uuid);
 WHEN 'convert' THEN
  SELECT * INTO approvals FROM neroxa_promissao_delivery.provisioning_approvals WHERE contract_id=cid FOR SHARE;
  SELECT * INTO STRICT n FROM neroxa_preacceptance.native_preparations WHERE contract_id=cid;
  instance_id:=(input_payload->>'instance_id')::uuid;
  IF input_payload->'confirmed' IS DISTINCT FROM 'true'::jsonb OR approvals.contract_id IS NULL OR approvals.revoked_at IS NOT NULL OR approvals.expires_at<=clock_timestamp()
  OR approvals.delivered_at>clock_timestamp() OR approvals.instance_id IS DISTINCT FROM instance_id
  OR instance_id IS DISTINCT FROM n.instance_id OR approvals.instrument_sha256 IS DISTINCT FROM c.instrument_sha256
  OR NOT EXISTS(SELECT FROM neroxa_preacceptance.closed_store_setup s WHERE s.contract_id=cid
      AND s.instance_id=n.instance_id AND s.payload_sha256=approvals.setup_sha256)
  OR NOT EXISTS(SELECT FROM neroxa_preacceptance.reservations r WHERE r.contract_id=cid AND r.accepted_by=c.owner_id
      AND r.state IN ('ACCEPTED','BILLING_STARTED') AND r.evidence_sha256=approvals.evidence_sha256 AND r.accepted_at>=approvals.delivered_at)
  THEN RAISE EXCEPTION 'DELIVERY_CONVERSION_DENIED' USING ERRCODE='42501'; END IF;
  answer:=neroxa_preacceptance.convert_accepted_native(cid,instance_id);
  INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
  SELECT u,c.organization_id,'CUSTOM_DELIVERY_CONVERTED','CONTRACT',cid,
   jsonb_build_object('instance_id',instance_id,'evidence_sha256',approvals.evidence_sha256)
  WHERE NOT EXISTS(SELECT FROM public.neroxa_audit_logs WHERE resource_id=cid AND action='CUSTOM_DELIVERY_CONVERTED');
 WHEN 'training_snapshot','training_tv','training_quote','training_create','training_advance' THEN
  answer:=neroxa_preacceptance.training_dispatch(cid,a,input_payload);
 ELSE RAISE EXCEPTION 'DELIVERY_ACTION_DENIED' USING ERRCODE='42501';
 END CASE;
 PERFORM set_config('request.jwt.claims',coalesce(prior_claims,''),true);
 PERFORM set_config('neroxa.delivery_action',coalesce(prior_action,''),true);
 PERFORM set_config('neroxa.delivery_contract',coalesce(prior_contract,''),true);
 PERFORM set_config('neroxa.allow_contract_activation',coalesce(prior_activation,''),true);
 RETURN answer;
END $dispatch$;

CREATE FUNCTION neroxa_promissao_delivery.staff(a text,claims jsonb,cid uuid,payload jsonb) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $staff$
 SELECT neroxa_promissao_delivery.dispatch(a,claims,cid,payload)
 WHERE session_user='neroxa_promissao_runtime' AND current_setting('role',true)='none'
$staff$;
CREATE FUNCTION neroxa_promissao_delivery.owner(a text,claims jsonb,cid uuid,payload jsonb) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path='' AS $owner$
 SELECT neroxa_promissao_delivery.dispatch(a,claims,cid,payload)
 WHERE session_user='neroxa_promissao_owner_runtime' AND current_setting('role',true)='none'
$owner$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA neroxa_promissao_delivery FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;
