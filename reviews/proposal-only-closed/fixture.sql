-- Synthetic additions to the existing captured-function baseline. Disposable only.
CREATE ROLE neroxa_commercial_master_runtime NOLOGIN;
CREATE ROLE fixture_checkout_writer NOLOGIN;
CREATE TABLE private.neroxa_customer_links_v1 (
 kind text NOT NULL, resource_id uuid NOT NULL, organization_id uuid NOT NULL,
 resource_version integer NOT NULL, token_hash bytea UNIQUE NOT NULL,
 expires_at timestamptz NOT NULL, consumed_at timestamptz,
 issued_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(kind,resource_id)
);
CREATE FUNCTION public.record_neroxa_audit(text,text,uuid,uuid,jsonb) RETURNS uuid
LANGUAGE sql SET search_path='' AS $$
 INSERT INTO public.neroxa_audit_logs(action,resource_type,resource_id,organization_id,details)
 VALUES ($1,$2,$3,$4,$5) RETURNING id
$$;
REVOKE EXECUTE ON FUNCTION public.get_neroxa_public_proposal(uuid),public.respond_neroxa_public_proposal(uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_neroxa_public_proposal(uuid),public.respond_neroxa_public_proposal(uuid,text) TO service_role;
REVOKE EXECUTE ON FUNCTION private.neroxa_issue_customer_link_v1(text,jsonb),private.neroxa_customer_link_v1(text,jsonb) FROM PUBLIC;
GRANT USAGE ON SCHEMA private TO neroxa_commercial_master_runtime;
GRANT EXECUTE ON FUNCTION private.neroxa_issue_customer_link_v1(text,jsonb),private.neroxa_customer_link_v1(text,jsonb) TO neroxa_commercial_master_runtime;
REVOKE EXECUTE ON FUNCTION private.neroxa_food_guard_instance_activation_v1() FROM PUBLIC;

ALTER TABLE public.neroxa_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.neroxa_proposals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.neroxa_contracts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.neroxa_checkout_sessions ENABLE ROW LEVEL SECURITY;
GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT SELECT ON public.neroxa_platform_members,public.neroxa_plans TO authenticated;
GRANT SELECT,UPDATE ON public.neroxa_proposals,public.neroxa_contracts TO authenticated;
GRANT INSERT ON public.neroxa_checkout_sessions TO fixture_checkout_writer;
CREATE POLICY plans_staff ON public.neroxa_plans FOR SELECT TO authenticated
USING (auth.jwt()->>'aal'='aal2' AND EXISTS(SELECT 1 FROM public.neroxa_platform_members WHERE active AND user_id=auth.uid()));
CREATE POLICY proposals_staff ON public.neroxa_proposals TO authenticated
USING (public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN','ADMIN','SUPPORT']::public.neroxa_platform_role[]));
CREATE POLICY contracts_staff ON public.neroxa_contracts TO authenticated
USING (public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN','ADMIN','SUPPORT']::public.neroxa_platform_role[]));
CREATE POLICY checkout_writer ON public.neroxa_checkout_sessions FOR INSERT TO fixture_checkout_writer
WITH CHECK (true);
