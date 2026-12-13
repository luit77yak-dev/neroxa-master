-- HOLD: private setup draft, never admission or qualification.
-- The existing commercial package stays frozen.
CREATE TABLE neroxa_preacceptance.closed_store_setup(
 contract_id uuid PRIMARY KEY REFERENCES neroxa_preacceptance.closed_preparations(contract_id) ON DELETE RESTRICT,
 instance_id uuid NOT NULL UNIQUE REFERENCES neroxa_preacceptance.native_preparations(instance_id) ON DELETE RESTRICT,
 revision integer NOT NULL CHECK(revision>0),
 payload jsonb NOT NULL CHECK(jsonb_typeof(payload)='object'),
 payload_sha256 text NOT NULL CHECK(payload_sha256 ~ '^[a-f0-9]{64}$'),
 prepared_by uuid NOT NULL,
 prepared_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE neroxa_preacceptance.closed_store_setup ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON neroxa_preacceptance.closed_store_setup FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION neroxa_preacceptance.stage_closed_store_setup(cid uuid, expected_instance uuid, expected_revision integer, input jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $setup$
DECLARE actor uuid:=neroxa_preacceptance.platform_actor(); m jsonb;
 r neroxa_preacceptance.reservations; n neroxa_preacceptance.native_preparations;
 i public.neroxa_system_instances; s neroxa_preacceptance.closed_store_setup;
 h jsonb; dayn integer; seen integer[]:=ARRAY[]::integer[];
 normalized jsonb; digest text;
 keys text[]:=ARRAY['timezone','street','number','neighborhood','city','state','zip','pickup_instructions','weekly_hours'];
BEGIN
 IF auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' THEN
  RAISE EXCEPTION 'SETUP_MFA_REQUIRED' USING ERRCODE='42501'; END IF;
 -- Serialize with qualification and conversion on the reservation; fail fast.
 SELECT * INTO r FROM neroxa_preacceptance.reservations WHERE contract_id=cid FOR UPDATE NOWAIT;
 IF NOT FOUND OR r.state IS DISTINCT FROM 'RESERVED' OR r.expires_at<=clock_timestamp()
 OR r.subscription_id IS NOT NULL THEN RAISE EXCEPTION 'SETUP_RESERVATION_DENIED' USING ERRCODE='42501'; END IF;
 m:=neroxa_preacceptance.review_closed_environment(cid);
 SELECT * INTO n FROM neroxa_preacceptance.native_preparations WHERE contract_id=cid;
 IF NOT FOUND OR expected_instance IS NULL OR n.instance_id IS DISTINCT FROM expected_instance
 THEN RAISE EXCEPTION 'SETUP_INSTANCE_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT i FROM public.neroxa_system_instances WHERE id=n.instance_id FOR SHARE NOWAIT;
 IF i.status IS DISTINCT FROM 'PROVISIONING' OR i.subscription_id IS NOT NULL
 OR i.organization_id IS DISTINCT FROM r.client_id OR i.plan_id IS DISTINCT FROM r.plan_id
 OR i.system_id IS DISTINCT FROM (m->>'system_id')::uuid
 OR i.system_type IS DISTINCT FROM 'FOOD' OR i.slug IS DISTINCT FROM 'promissao'
 OR m->>'host' IS DISTINCT FROM 'promissao.neroxa.ia.br'
 OR EXISTS(SELECT 1 FROM public.neroxa_instance_members WHERE instance_id=i.id)
 OR EXISTS(SELECT 1 FROM public.neroxa_system_domains WHERE system_instance_id=i.id)
 OR EXISTS(SELECT 1 FROM public.neroxa_provisioning_jobs WHERE system_instance_id=i.id)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.qualification_reviewers WHERE contract_id=cid)
 OR EXISTS(SELECT 1 FROM neroxa_preacceptance.qualification_reports WHERE contract_id=cid)
 THEN RAISE EXCEPTION 'SETUP_CLOSED_SCOPE_REQUIRED' USING ERRCODE='42501'; END IF;
 IF expected_revision IS NULL OR expected_revision<0
 OR jsonb_typeof(input) IS DISTINCT FROM 'object' OR octet_length(input::text)>8192
 OR NOT input ?& keys OR input-keys<>'{}'::jsonb
 OR input->>'timezone' IS DISTINCT FROM 'America/Sao_Paulo'
 OR EXISTS(SELECT 1 FROM jsonb_each(input-'weekly_hours') x WHERE jsonb_typeof(x.value) IS DISTINCT FROM 'string'
 OR length(btrim(x.value#>>'{}')) NOT BETWEEN 1 AND 300)
 OR (input->>'state') !~ '^[A-Z]{2}$' OR (input->>'zip') !~ '^[0-9]{5}-?[0-9]{3}$'
 OR jsonb_typeof(input->'weekly_hours') IS DISTINCT FROM 'array'
 THEN RAISE EXCEPTION 'SETUP_INVALID_INPUT' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(input->'weekly_hours') NOT BETWEEN 1 AND 7 THEN
  RAISE EXCEPTION 'SETUP_INVALID_HOURS' USING ERRCODE='22023'; END IF;
 FOR h IN SELECT value FROM jsonb_array_elements(input->'weekly_hours') LOOP
  IF jsonb_typeof(h) IS DISTINCT FROM 'object' OR NOT h ?& ARRAY['weekday','opens_at','closes_at']
  OR h-ARRAY['weekday','opens_at','closes_at']<>'{}'::jsonb
  OR jsonb_typeof(h->'weekday') IS DISTINCT FROM 'number' OR coalesce(h->>'weekday','') !~ '^[0-6]$'
  OR jsonb_typeof(h->'opens_at') IS DISTINCT FROM 'string' OR jsonb_typeof(h->'closes_at') IS DISTINCT FROM 'string'
  OR coalesce(h->>'opens_at','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
  OR coalesce(h->>'closes_at','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
  THEN RAISE EXCEPTION 'SETUP_INVALID_HOURS' USING ERRCODE='22023'; END IF;
  dayn:=(h->>'weekday')::integer;
  IF dayn=ANY(seen) OR (h->>'opens_at')::time >= (h->>'closes_at')::time THEN
   RAISE EXCEPTION 'SETUP_INVALID_HOURS' USING ERRCODE='22023'; END IF;
  seen:=array_append(seen,dayn);
 END LOOP;
 SELECT jsonb_object_agg(key,to_jsonb(btrim(value#>>'{}'))) INTO normalized FROM jsonb_each(input-'weekly_hours');
 normalized:=normalized||jsonb_build_object('weekly_hours',(SELECT jsonb_agg(value ORDER BY (value->>'weekday')::integer) FROM jsonb_array_elements(input->'weekly_hours')));
 digest:=encode(sha256(convert_to(normalized::text,'UTF8')),'hex');
 SELECT * INTO s FROM neroxa_preacceptance.closed_store_setup WHERE contract_id=cid FOR UPDATE;
 IF FOUND THEN
  IF s.instance_id IS DISTINCT FROM i.id THEN RAISE EXCEPTION 'SETUP_INSTANCE_DENIED' USING ERRCODE='42501'; END IF;
  IF s.payload IS DISTINCT FROM normalized THEN
   IF s.revision IS DISTINCT FROM expected_revision THEN RAISE EXCEPTION 'SETUP_STALE_REVISION' USING ERRCODE='PT409'; END IF;
   UPDATE neroxa_preacceptance.closed_store_setup SET revision=revision+1,payload=normalized,payload_sha256=digest,
    prepared_by=actor,prepared_at=clock_timestamp() WHERE contract_id=cid RETURNING * INTO s;
  ELSIF expected_revision NOT IN (s.revision,s.revision-1) THEN
   RAISE EXCEPTION 'SETUP_STALE_REVISION' USING ERRCODE='PT409';
  END IF;
 ELSE
  IF expected_revision<>0 THEN RAISE EXCEPTION 'SETUP_STALE_REVISION' USING ERRCODE='PT409'; END IF;
  INSERT INTO neroxa_preacceptance.closed_store_setup(contract_id,instance_id,revision,payload,payload_sha256,prepared_by)
  VALUES(cid,i.id,1,normalized,digest,actor) RETURNING * INTO s;
 END IF;
 RETURN jsonb_build_object('contract_id',cid,'instance_id',i.id,'revision',s.revision,'payload_sha256',s.payload_sha256,
  'mode','DRAFT_REVIEW_ONLY','native_settings_written',false,'admission','CLOSED','billing_started',false);
END $setup$;
REVOKE ALL ON FUNCTION neroxa_preacceptance.stage_closed_store_setup(uuid,uuid,integer,jsonb)
 FROM PUBLIC,anon,authenticated,service_role;
