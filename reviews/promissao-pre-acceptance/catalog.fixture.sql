-- Disposable fixture extension only. Never install in production.
BEGIN;
ALTER TABLE public.neroxa_plans ADD COLUMN name text;
ALTER TABLE public.neroxa_plans ADD COLUMN description text;
ALTER TABLE public.neroxa_plans ADD COLUMN price_monthly numeric NOT NULL DEFAULT 0;
ALTER TABLE public.neroxa_plans ADD COLUMN setup_price numeric NOT NULL DEFAULT 0;
ALTER TABLE public.neroxa_plans ADD COLUMN billing_period text NOT NULL DEFAULT 'MONTHLY';
ALTER TABLE public.neroxa_plans ADD COLUMN commercial_model text NOT NULL DEFAULT 'SUBSCRIPTION';
ALTER TABLE public.neroxa_plans ADD COLUMN maintenance_price numeric;
ALTER TABLE public.neroxa_plans ADD COLUMN gateway_status text NOT NULL DEFAULT 'NOT_CONFIGURED';
ALTER TABLE public.neroxa_plans ADD COLUMN gateway_plan_id text;
ALTER TABLE public.neroxa_plans ADD COLUMN gateway_provider text;
ALTER TABLE public.neroxa_plans ALTER COLUMN id SET DEFAULT gen_random_uuid();
UPDATE public.neroxa_plans SET slug='fixture-custom-history' WHERE slug='food-personalizado';
UPDATE public.neroxa_plans SET name='Essencial',price_monthly=79.90,setup_price=149.90 WHERE slug='essencial-neroxa-food';
INSERT INTO public.neroxa_plans(id,slug,active,system_id,name,price_monthly,setup_price)
SELECT gen_random_uuid(),v.slug,true,s.id,v.name,v.monthly,v.setup FROM public.neroxa_systems s
CROSS JOIN (VALUES('profissional','Profissional',149.90,249.90),('premium','Premium',249.90,499.90)) v(slug,name,monthly,setup)
WHERE s.active AND s.system_type='FOOD';
CREATE TABLE public.neroxa_checkout_sessions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),plan_id uuid NOT NULL REFERENCES public.neroxa_plans(id),amount numeric NOT NULL,status text NOT NULL DEFAULT 'PENDING');
CREATE TEMP TABLE catalog_before AS SELECT to_jsonb(p) AS snapshot FROM public.neroxa_plans p;
