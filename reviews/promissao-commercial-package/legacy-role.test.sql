-- Disposable PostgreSQL only. Real role boundary, representative captured RLS.
-- The closed install has been committed. All fixture privileges/data roll back.
BEGIN;
GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT SELECT ON public.neroxa_platform_members TO authenticated;
GRANT SELECT,UPDATE ON public.neroxa_plans,public.neroxa_proposals,public.neroxa_contracts TO authenticated;
GRANT SELECT,INSERT ON public.neroxa_checkout_sessions TO service_role;
GRANT SELECT ON public.neroxa_plans TO service_role;
ALTER ROLE service_role BYPASSRLS;
ALTER TABLE public.neroxa_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.neroxa_proposals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.neroxa_contracts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.neroxa_checkout_sessions ENABLE ROW LEVEL SECURITY;
-- The captured platform admin policies are narrower here to exercise exactly
-- the SUPER_ADMIN path. No grant on the private schema or private functions.
CREATE POLICY fixture_platform_plans ON public.neroxa_plans FOR ALL TO authenticated
 USING (public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role]))
 WITH CHECK (public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role]));
CREATE POLICY fixture_platform_proposals ON public.neroxa_proposals FOR ALL TO authenticated
 USING (public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role,'SUPPORT'::public.neroxa_platform_role]))
 WITH CHECK (public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role,'SUPPORT'::public.neroxa_platform_role]));
CREATE POLICY fixture_platform_contracts ON public.neroxa_contracts FOR ALL TO authenticated
 USING (public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role,'SUPPORT'::public.neroxa_platform_role]))
 WITH CHECK (public.neroxa_has_platform_role(ARRAY['SUPER_ADMIN'::public.neroxa_platform_role,'ADMIN'::public.neroxa_platform_role,'SUPPORT'::public.neroxa_platform_role]));
SET LOCAL ROLE authenticated;
SELECT set_config('fixture.actor','10000000-0000-4000-8000-000000000001',true);
SELECT set_config('fixture.aal','aal2',true);
DO $legacy$
DECLARE affected integer;
BEGIN
 IF current_user<>'authenticated' OR has_schema_privilege(current_user,'neroxa_preacceptance','USAGE')
 THEN RAISE EXCEPTION 'LEGACY_ROLE_BOUNDARY_INVALID'; END IF;
 UPDATE public.neroxa_plans SET description='synthetic edit' WHERE slug='essencial-neroxa-food';
 GET DIAGNOSTICS affected=ROW_COUNT;
 IF affected<>1 THEN RAISE EXCEPTION 'LEGACY_PLAN_WRITE_FAILED'; END IF;
 UPDATE public.neroxa_proposals SET notes='synthetic edit' WHERE id='60000000-0000-4000-8000-000000000002';
 GET DIAGNOSTICS affected=ROW_COUNT;
 IF affected<>1 THEN RAISE EXCEPTION 'LEGACY_PROPOSAL_WRITE_FAILED'; END IF;
 UPDATE public.neroxa_contracts SET customer_signer_name='Synthetic test only' WHERE id='70000000-0000-4000-8000-000000000002';
 GET DIAGNOSTICS affected=ROW_COUNT;
 IF affected<>1 THEN RAISE EXCEPTION 'LEGACY_CONTRACT_WRITE_FAILED'; END IF;
 IF has_schema_privilege(current_user,'neroxa_preacceptance','USAGE') OR
    has_function_privilege(current_user,'public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'LEGACY_ROLE_UNEXPECTED_DISPATCH'; END IF;
END $legacy$;
RESET ROLE;
SET LOCAL ROLE service_role;
DO $checkout$
DECLARE affected integer;
BEGIN
 IF current_user<>'service_role' OR has_schema_privilege(current_user,'neroxa_preacceptance','USAGE')
 THEN RAISE EXCEPTION 'CHECKOUT_ROLE_BOUNDARY_INVALID'; END IF;
 INSERT INTO public.neroxa_checkout_sessions(plan_id,amount)
 SELECT id,229.80 FROM public.neroxa_plans WHERE slug='essencial-neroxa-food';
 GET DIAGNOSTICS affected=ROW_COUNT;
 IF affected<>1 THEN RAISE EXCEPTION 'LEGACY_CHECKOUT_WRITE_FAILED'; END IF;
 BEGIN
  INSERT INTO public.neroxa_checkout_sessions(plan_id,amount)
  SELECT id,0 FROM public.neroxa_plans WHERE slug='food-personalizado';
  RAISE EXCEPTION 'CUSTOM_CHECKOUT_NOT_BLOCKED' USING ERRCODE='P0002';
 EXCEPTION WHEN check_violation THEN
  IF SQLERRM<>'CUSTOM_CHECKOUT_REQUIRES_NEGOTIATION' THEN RAISE; END IF;
 END;
END $checkout$;
RESET ROLE;
ROLLBACK;
\echo PROMISSAO_LEGACY_ROLE_BOUNDARY_PASS
