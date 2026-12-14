LOCK TABLE neroxa_promissao_delivery.cases,neroxa_promissao_delivery.leases,
 neroxa_promissao_delivery.provisioning_approvals,neroxa_preacceptance.closed_store_setup IN ACCESS EXCLUSIVE MODE;
DO $unused$
BEGIN
 IF EXISTS(SELECT FROM neroxa_promissao_delivery.cases)
 OR EXISTS(SELECT FROM neroxa_promissao_delivery.leases)
 OR EXISTS(SELECT FROM neroxa_promissao_delivery.provisioning_approvals)
 OR EXISTS(SELECT FROM neroxa_preacceptance.closed_store_setup)
 OR EXISTS(SELECT FROM pg_roles r WHERE r.rolname IN ('neroxa_promissao_runtime','neroxa_promissao_owner_runtime','anon','authenticated','service_role')
    AND has_schema_privilege(r.oid,'neroxa_promissao_delivery','USAGE,CREATE'))
 THEN RAISE EXCEPTION 'DELIVERY_REVERSE_HISTORY_OR_OPEN'; END IF;
END $unused$;
