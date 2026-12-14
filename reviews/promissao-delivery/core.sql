CREATE SCHEMA neroxa_promissao_delivery AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA neroxa_promissao_delivery FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;
CREATE TABLE neroxa_promissao_delivery.cases (
 contract_id uuid PRIMARY KEY, proposal_id uuid UNIQUE NOT NULL REFERENCES public.neroxa_proposals(id) ON DELETE RESTRICT,
 organization_id uuid NOT NULL REFERENCES public.neroxa_organizations(id) ON DELETE RESTRICT,
 owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 provider_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 accepted_sha256 text NOT NULL CHECK(accepted_sha256 ~ '^[a-f0-9]{64}$'),
 instrument_sha256 text NOT NULL CHECK(instrument_sha256 ~ '^[a-f0-9]{64}$'),
 review_reference text NOT NULL CHECK(length(btrim(review_reference)) BETWEEN 3 AND 300),
 signature_deadline timestamptz NOT NULL,
 customer_name text NOT NULL CHECK(length(btrim(customer_name)) BETWEEN 3 AND 300),
 provider_name text NOT NULL CHECK(length(btrim(provider_name)) BETWEEN 3 AND 300),
 provider_role text NOT NULL CHECK(length(btrim(provider_role)) BETWEEN 2 AND 100),
 CHECK (owner_id<>provider_id)
);
CREATE TABLE neroxa_promissao_delivery.leases (
 contract_id uuid REFERENCES neroxa_promissao_delivery.cases ON DELETE RESTRICT,
 action text NOT NULL CHECK(action IN (
  'issue_contract','review_contract','review_provider_contract','customer_sign','provider_sign',
  'prepare_instance','stage_setup','open_training','close_training','record_qualification','mark_ready','inspect_admission',
  'review_operational','accept_operational','training','convert')),
 subject_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 session_id uuid NOT NULL,
 starts_at timestamptz NOT NULL, expires_at timestamptz NOT NULL, revoked_at timestamptz,
 CHECK(expires_at>starts_at AND expires_at<=starts_at+interval '24 hours'),
 PRIMARY KEY(contract_id,action)
);
CREATE TABLE neroxa_promissao_delivery.provisioning_approvals (
 contract_id uuid PRIMARY KEY REFERENCES neroxa_promissao_delivery.cases ON DELETE RESTRICT,
 instance_id uuid NOT NULL REFERENCES public.neroxa_system_instances(id) ON DELETE RESTRICT,
 instrument_sha256 text NOT NULL CHECK(instrument_sha256 ~ '^[a-f0-9]{64}$'),
 setup_sha256 text NOT NULL CHECK(setup_sha256 ~ '^[a-f0-9]{64}$'),
 evidence_sha256 text NOT NULL CHECK(evidence_sha256 ~ '^[a-f0-9]{64}$'),
 delivery_reference text NOT NULL CHECK(length(btrim(delivery_reference)) BETWEEN 8 AND 300),
 delivered_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL, revoked_at timestamptz,
 CHECK(expires_at>delivered_at)
);
ALTER TABLE neroxa_promissao_delivery.cases ENABLE ROW LEVEL SECURITY;
ALTER TABLE neroxa_promissao_delivery.leases ENABLE ROW LEVEL SECURITY;
ALTER TABLE neroxa_promissao_delivery.provisioning_approvals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA neroxa_promissao_delivery FROM PUBLIC,anon,authenticated,service_role,neroxa_promissao_runtime,neroxa_promissao_owner_runtime;

-- Transaction-local context is accepted only for the two dedicated, unprivileged logins.
-- The logins have no direct writes or access to the underlying routines.
CREATE FUNCTION neroxa_promissao_delivery.in_context(cid uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $scope$
 SELECT current_setting('role',true)='none'
 AND session_user IN ('neroxa_promissao_runtime','neroxa_promissao_owner_runtime')
 AND cid::text=current_setting('neroxa.delivery_contract',true)
 AND EXISTS(SELECT FROM neroxa_promissao_delivery.leases l WHERE l.contract_id=cid
  AND l.action=current_setting('neroxa.delivery_action',true)
  AND l.subject_id=auth.uid() AND l.revoked_at IS NULL
  AND clock_timestamp()>=l.starts_at AND clock_timestamp()<l.expires_at)
$scope$;

CREATE FUNCTION neroxa_promissao_delivery.allows_write(rel text,op text,after_row jsonb,before_row jsonb) RETURNS boolean
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $gate$
DECLARE c neroxa_promissao_delivery.cases; a text:=current_setting('neroxa.delivery_action',true); cid uuid;
BEGIN
 IF current_setting('role',true)<>'none' OR session_user NOT IN ('neroxa_promissao_runtime','neroxa_promissao_owner_runtime')
 OR op NOT IN ('INSERT','UPDATE') OR coalesce(current_setting('neroxa.delivery_contract',true),'')=''
 THEN RETURN false; END IF;
 cid:=current_setting('neroxa.delivery_contract',true)::uuid;
 IF neroxa_promissao_delivery.in_context(cid) IS DISTINCT FROM true THEN RETURN false; END IF;
 SELECT * INTO STRICT c FROM neroxa_promissao_delivery.cases WHERE contract_id=cid;
 IF rel='neroxa_contracts' THEN
  IF after_row->>'proposal_id' IS DISTINCT FROM c.proposal_id::text
  OR after_row->>'client_id' IS DISTINCT FROM c.organization_id::text
  OR after_row->>'id' IS DISTINCT FROM cid::text
  OR (op='UPDATE' AND before_row->>'id' IS DISTINCT FROM cid::text)
  THEN RETURN false; END IF;
  RETURN CASE a
   WHEN 'issue_contract' THEN session_user='neroxa_promissao_runtime' AND after_row->>'status'='DRAFT'
       AND ((op='INSERT' AND after_row->>'signature_status'='NOT_SENT')
        OR (op='UPDATE' AND before_row->>'signature_status'='NOT_SENT' AND after_row->>'signature_status'='PENDING_CUSTOMER'))
   WHEN 'customer_sign' THEN session_user='neroxa_promissao_owner_runtime' AND op='UPDATE' AND after_row->>'status'='DRAFT'
       AND before_row->>'signature_status'='PENDING_CUSTOMER' AND after_row->>'signature_status'='PENDING_NEROXA'
   WHEN 'provider_sign' THEN session_user='neroxa_promissao_runtime' AND op='UPDATE' AND after_row->>'status'='DRAFT'
       AND before_row->>'signature_status'='PENDING_NEROXA' AND after_row->>'signature_status'='SIGNED'
   WHEN 'convert' THEN session_user='neroxa_promissao_runtime' AND op='UPDATE'
       AND before_row->>'status'='DRAFT' AND after_row->>'status'='ACTIVE' AND after_row->>'signature_status'='SIGNED'
   ELSE false END;
 END IF;
 IF session_user<>'neroxa_promissao_runtime' OR after_row->>'organization_id' IS DISTINCT FROM c.organization_id::text
 THEN RETURN false; END IF;
 IF rel='neroxa_subscriptions' THEN
  RETURN a='convert' AND op='INSERT' AND after_row->>'contract_id'=cid::text AND after_row->>'status'='TRIAL';
 END IF;
 IF rel='neroxa_system_instances' THEN
  RETURN EXISTS(SELECT FROM neroxa_preacceptance.native_preparations n WHERE n.contract_id=cid AND n.instance_id::text=after_row->>'id')
   AND after_row->>'status'='PROVISIONING'
   AND ((a='prepare_instance' AND op='INSERT' AND after_row->>'subscription_id' IS NULL)
    OR (a='convert' AND op='UPDATE' AND before_row->>'id'=after_row->>'id'
      AND before_row->>'subscription_id' IS NULL AND after_row->>'subscription_id' IS NOT NULL));
 END IF;
 RETURN false;
END $gate$;
