-- HOLD: candidate for review; not a production migration.
-- Requires the scope and deferred-billing guards, and separate release approval.
-- Zero catalog prices are placeholders, never a free offer or checkout amount.
-- The plan starts inactive until the customized signing path is approved.
CREATE FUNCTION neroxa_preacceptance.guard_custom_checkout() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE plan_slug text;
BEGIN
 SELECT p.slug INTO plan_slug FROM public.neroxa_plans p WHERE p.id=NEW.plan_id;
 IF NOT FOUND THEN
  RAISE EXCEPTION 'CHECKOUT_PLAN_NOT_VISIBLE' USING ERRCODE='23514';
 END IF;
 IF plan_slug='food-personalizado' THEN
  RAISE EXCEPTION 'CUSTOM_CHECKOUT_REQUIRES_NEGOTIATION' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER promissao_custom_checkout_guard BEFORE INSERT OR UPDATE OF plan_id
 ON public.neroxa_checkout_sessions FOR EACH ROW EXECUTE FUNCTION neroxa_preacceptance.guard_custom_checkout();
REVOKE ALL ON FUNCTION neroxa_preacceptance.guard_custom_checkout() FROM PUBLIC,anon,authenticated,service_role;

DO $$
DECLARE sys uuid; p public.neroxa_plans;
BEGIN
 IF (SELECT count(*) FROM public.neroxa_systems WHERE active AND system_type='FOOD')<>1 THEN
  RAISE EXCEPTION 'FOOD_SYSTEM_REVIEW_REQUIRED';
 END IF;
 SELECT id INTO STRICT sys FROM public.neroxa_systems WHERE active AND system_type='FOOD' FOR SHARE;
 INSERT INTO public.neroxa_plans(slug,name,description,system_id,active,commercial_model,billing_period,
  price_monthly,setup_price,maintenance_price,gateway_status)
 VALUES('food-personalizado','Food Personalizado','Somente proposta negociada. Mensalidade após aceite operacional.',
  sys,false,'SUBSCRIPTION','MONTHLY',0,0,NULL,'NOT_CONFIGURED')
 ON CONFLICT(slug) DO NOTHING;
 SELECT * INTO STRICT p FROM public.neroxa_plans WHERE slug='food-personalizado' FOR UPDATE;
 IF p.system_id IS DISTINCT FROM sys OR p.active IS DISTINCT FROM false
 OR p.commercial_model IS DISTINCT FROM 'SUBSCRIPTION' OR p.billing_period::text IS DISTINCT FROM 'MONTHLY'
 OR p.price_monthly IS DISTINCT FROM 0::numeric OR p.setup_price IS DISTINCT FROM 0::numeric
 OR p.maintenance_price IS NOT NULL OR p.gateway_plan_id IS NOT NULL OR p.gateway_provider IS NOT NULL
 OR p.gateway_status IS DISTINCT FROM 'NOT_CONFIGURED' THEN
  RAISE EXCEPTION 'CUSTOM_PLAN_EXISTING_CONFLICT';
 END IF;
END $$;
-- No COMMIT, no runtime permission, no active commercial offer.
