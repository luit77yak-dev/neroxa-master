-- Manifesto de pré-voo do Master QA. SOMENTE catálogos; nenhuma linha de cliente.
-- Não aplicar migrações se faltar baseline, RLS ou execução autenticada de staff.
begin transaction read only;

with tables(layer, schema_name, table_name) as (values
 ('BASE','auth','users'),
 ('BASE','public','neroxa_organizations'),
 ('BASE','public','neroxa_platform_members'),
 ('BASE','public','neroxa_systems'),
 ('BASE','public','neroxa_plans'),
 ('BASE','public','neroxa_subscriptions'),
 ('BASE','public','neroxa_system_instances'),
 ('BASE','public','neroxa_provisioning_jobs'),
 ('SERVICES','public','neroxa_services_system_profiles'),
 ('SERVICES','public','neroxa_services_provisioning_receipts')
)
select layer, tables.schema_name, tables.table_name,
       c.oid is not null as present, c.relrowsecurity as rls_enabled
from tables
left join pg_namespace n on n.nspname = tables.schema_name
left join pg_class c on c.relnamespace = n.oid and c.relname = tables.table_name and c.relkind in ('r','p')
order by layer, tables.schema_name, tables.table_name;

with expected(schema_name, type_name) as (values
 ('public','neroxa_platform_role'),('public','neroxa_instance_status'),('public','neroxa_provisioning_status')
)
select expected.schema_name, expected.type_name, t.oid is not null as present,
       (select array_agg(e.enumlabel::text order by e.enumsortorder) from pg_enum e where e.enumtypid=t.oid) as values
from expected left join pg_namespace n on n.nspname = expected.schema_name
left join pg_type t on t.typnamespace=n.oid and t.typname=expected.type_name and t.typtype='e'
order by expected.type_name;

with expected(layer, schema_name, function_name, arguments) as (values
 ('BASE','auth','uid',0), ('BASE','auth','jwt',0),
 ('LEGACY/COMPAT','public','is_neroxa_staff',null),
 ('BASE','public','get_neroxa_platform_access',0),
 ('BASE','public','neroxa_is_platform_member',0),
 ('BASE','public','neroxa_has_platform_role',1),
 ('BASE','public','prepare_neroxa_implementation_from_subscription',3),
 ('BASE','public','update_neroxa_provisioning_job_status',3),
 ('BASE','public','retry_neroxa_provisioning_job',1),
 ('BASE','public','transition_neroxa_instance_status',2),
 ('SERVICES','public','queue_neroxa_services_master_job',1),
 ('SERVICES','public','get_neroxa_services_dispatch',2),
 ('SERVICES','public','confirm_neroxa_services_dispatch',3),
 ('SERVICES','public','get_neroxa_services_release',2)
)
select layer, expected.schema_name, function_name, arguments,
       exists (
         select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
         where n.nspname = expected.schema_name and p.proname = function_name
           and (arguments is null or p.pronargs = arguments)
       ) as observed
from expected order by layer, function_name;

with expected(table_name, required_columns) as (values
 ('neroxa_systems',array['id','active']),
 ('neroxa_plans',array['id','system_id','active','commercial_model','slug']),
 ('neroxa_subscriptions',array['id','organization_id','plan_id','status']),
 ('neroxa_system_instances',array['id','organization_id','plan_id','subscription_id','system_id','name','slug','system_type','status','updated_at']),
 ('neroxa_provisioning_jobs',array['id','organization_id','system_instance_id','action','status','payload','error_message','created_at','started_at','completed_at']),
 ('neroxa_platform_members',array['user_id','active','role'])
)
select table_name, r.column_name as missing_column
from expected cross join lateral unnest(required_columns) r(column_name)
where not exists (
  select 1 from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname=expected.table_name and a.attname=r.column_name
    and a.attnum>0 and not a.attisdropped
)
order by table_name, missing_column;

rollback;
