DO $readback$
BEGIN
 IF EXISTS(SELECT FROM neroxa_promissao_delivery.cases)
 OR EXISTS(SELECT FROM neroxa_promissao_delivery.leases)
 OR EXISTS(SELECT FROM neroxa_promissao_delivery.provisioning_approvals)
 OR EXISTS(SELECT FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
  WHERE (p.pronamespace='neroxa_promissao_delivery'::regnamespace
   OR p.oid IN ('neroxa_preacceptance.stage_closed_store_setup(uuid,uuid,integer,jsonb)'::regprocedure,
     'neroxa_preacceptance.native_admission_preflight(uuid,uuid)'::regprocedure))
  AND (p.proowner<>'postgres'::regrole OR a.grantee<>p.proowner OR a.grantor<>p.proowner))
 OR EXISTS(SELECT FROM pg_class c CROSS JOIN LATERAL aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a
  WHERE c.relkind='r' AND (c.relnamespace='neroxa_promissao_delivery'::regnamespace
   OR c.oid='neroxa_preacceptance.closed_store_setup'::regclass)
  AND (NOT c.relrowsecurity OR c.relowner<>'postgres'::regrole OR a.grantee<>c.relowner OR a.grantor<>c.relowner))
 OR EXISTS(SELECT FROM pg_namespace n CROSS JOIN LATERAL aclexplode(coalesce(n.nspacl,acldefault('n',n.nspowner))) a
    WHERE n.nspname='neroxa_promissao_delivery' AND
    (n.nspowner<>'postgres'::regrole OR a.grantee<>n.nspowner OR a.grantor<>n.nspowner))
 OR has_function_privilege('neroxa_promissao_runtime','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 OR has_function_privilege('neroxa_promissao_owner_runtime','public.neroxa_custom_commercial_dispatch_v1(jsonb,text,uuid,jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'DELIVERY_NOT_CLOSED'; END IF;
END $readback$;
COMMIT;
