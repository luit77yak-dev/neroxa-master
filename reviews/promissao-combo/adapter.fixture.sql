-- SYNTHETIC ONLY. Do not run against a production database.
-- The fixture models the exact columns used by the adapter, not all native tables.
CREATE ROLE promissao_combo_lab_pdv NOLOGIN NOINHERIT NOBYPASSRLS;
CREATE ROLE promissao_combo_lab_snapshot NOLOGIN NOINHERIT NOBYPASSRLS;
CREATE SCHEMA neroxa_promissao_ops;
REVOKE ALL ON SCHEMA neroxa_promissao_ops FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION neroxa_promissao_ops.promissao_pdv_scope() RETURNS uuid
LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS
'SELECT ''10000000-0000-4000-8000-000000000001''::uuid';
REVOKE ALL ON FUNCTION neroxa_promissao_ops.promissao_pdv_scope() FROM PUBLIC;
CREATE TABLE public.neroxa_storefront_categories(id uuid PRIMARY KEY,instance_id uuid NOT NULL,active boolean NOT NULL);
CREATE TABLE public.neroxa_storefront_products(id uuid PRIMARY KEY,instance_id uuid NOT NULL,category_id uuid NOT NULL REFERENCES public.neroxa_storefront_categories(id),name text NOT NULL,price numeric NOT NULL,active boolean NOT NULL,metadata jsonb NOT NULL);
ALTER TABLE public.neroxa_storefront_products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.neroxa_storefront_categories ENABLE ROW LEVEL SECURITY;
-- Not a native order table: narrow, synthetic persistence/readback of prepared line.
CREATE TABLE public.combo_lab_lines(instance_id uuid NOT NULL,product_id uuid NOT NULL,quantity integer NOT NULL,unit_price numeric NOT NULL,line_total numeric NOT NULL,selection_snapshot jsonb NOT NULL);
ALTER TABLE public.combo_lab_lines ENABLE ROW LEVEL SECURITY;
INSERT INTO public.neroxa_storefront_categories VALUES
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001',true),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002',true);
INSERT INTO public.neroxa_storefront_products VALUES
 ('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Combo sintético',109.99,true,'{"kind":"COMBO","available":true}'),
 ('30000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','Outro cliente',109.99,true,'{"kind":"COMBO"}');
INSERT INTO neroxa_promissao_combo_review.offers VALUES
 ('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','Combo sintético',1,10999,3,true,true),
 ('10000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000002','Outro cliente',1,10999,3,true,true);
INSERT INTO neroxa_promissao_combo_review.flavors VALUES
 ('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','A',true),
 ('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002','B',true);
