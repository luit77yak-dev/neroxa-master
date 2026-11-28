-- Synthetic schema only; this is not a copy of commercial records.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE ROLE neroxa_commercial_runtime NOLOGIN;
CREATE ROLE neroxa_commercial_admin_runtime NOLOGIN;
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE SCHEMA neroxa_private;
CREATE TYPE public.neroxa_platform_role AS ENUM ('SUPER_ADMIN','ADMIN','FINANCE','SUPPORT');
CREATE TYPE public.neroxa_organization_role AS ENUM ('OWNER','ADMIN','MANAGER','OPERATOR');
CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid NOT NULL);
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS
  'SELECT coalesce(nullif(current_setting(''request.jwt.claims'',true),''''),''{}'')::jsonb';
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS 'SELECT (auth.jwt()->>''sub'')::uuid';
CREATE TABLE public.neroxa_platform_members(user_id uuid PRIMARY KEY,role public.neroxa_platform_role,active boolean);
CREATE TABLE public.neroxa_system_instances(id uuid PRIMARY KEY,organization_id uuid NOT NULL,name text,slug text,status text);
CREATE TABLE public.fixture_members(instance_id uuid,user_id uuid,role public.neroxa_organization_role,active boolean);
CREATE FUNCTION neroxa_private.has_delivery_instance_role(i uuid,roles public.neroxa_organization_role[] DEFAULT NULL)
RETURNS boolean LANGUAGE sql STABLE AS
 'SELECT EXISTS(SELECT 1 FROM public.fixture_members m WHERE m.instance_id=i AND m.user_id=auth.uid() AND m.active AND (roles IS NULL OR m.role=ANY(roles)))';
CREATE TABLE public.neroxa_storefront_categories(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),instance_id uuid NOT NULL REFERENCES public.neroxa_system_instances(id),name text,slug text,description text,image_url text,sort_order int,active boolean,updated_at timestamptz DEFAULT now(),UNIQUE(instance_id,slug));
CREATE TABLE public.neroxa_storefront_products(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),instance_id uuid NOT NULL REFERENCES public.neroxa_system_instances(id),category_id uuid REFERENCES public.neroxa_storefront_categories(id) ON DELETE SET NULL,name text,slug text,description text,image_url text,price numeric,sort_order int,active boolean,metadata jsonb NOT NULL DEFAULT '{}',updated_at timestamptz DEFAULT now(),UNIQUE(instance_id,slug));
CREATE TABLE public.neroxa_storefront_settings(instance_id uuid PRIMARY KEY REFERENCES public.neroxa_system_instances(id),organization_id uuid NOT NULL,storefront_theme text,updated_at timestamptz DEFAULT now());
CREATE TABLE public.neroxa_storefront_addon_groups(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),instance_id uuid NOT NULL REFERENCES public.neroxa_system_instances(id),name text,required boolean,min_selections int,max_selections int,active boolean,sort_order int,updated_at timestamptz DEFAULT now(),CHECK(min_selections>=0 AND max_selections>0 AND max_selections>=min_selections));
CREATE TABLE public.neroxa_storefront_addons(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),group_id uuid NOT NULL REFERENCES public.neroxa_storefront_addon_groups(id),name text,price_delta numeric CHECK(price_delta>=0),active boolean,sort_order int,updated_at timestamptz DEFAULT now());
CREATE TABLE public.neroxa_storefront_product_addon_groups(product_id uuid REFERENCES public.neroxa_storefront_products(id) ON DELETE CASCADE,group_id uuid REFERENCES public.neroxa_storefront_addon_groups(id),sort_order int,PRIMARY KEY(product_id,group_id));
CREATE TABLE public.neroxa_audit_logs(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),actor_id uuid,organization_id uuid,action text,resource_type text,resource_id uuid,details jsonb);
CREATE FUNCTION public.record_neroxa_audit(a text,r text,i uuid,o uuid,d jsonb) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE result uuid;
BEGIN
 IF current_setting('fixture.audit_failure',true)='yes' THEN RAISE EXCEPTION 'Synthetic audit failure'; END IF;
 INSERT INTO public.neroxa_audit_logs(actor_id,organization_id,action,resource_type,resource_id,details)
 VALUES(auth.uid(),o,a,r,i,d) RETURNING id INTO result;
 RETURN result;
END $$;
INSERT INTO auth.sessions VALUES ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
INSERT INTO public.neroxa_platform_members VALUES ('20000000-0000-4000-8000-000000000001','ADMIN',true);
INSERT INTO public.neroxa_system_instances VALUES
 ('30000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','A','a','ACTIVE'),
 ('30000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000001','B','b','ACTIVE');
INSERT INTO public.fixture_members VALUES ('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','MANAGER',true);
INSERT INTO public.neroxa_storefront_products(id,instance_id,name,slug,price,active) VALUES
 ('50000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','Acai','acai',15,true),
 ('50000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000002','Coffee','coffee',8,true);
