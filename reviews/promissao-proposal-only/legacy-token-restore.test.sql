-- Disposable database only: verify the original public endpoints were restored.
DO $restore$
BEGIN
 IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=to_regprocedure('public.get_neroxa_public_proposal(uuid)')) IS DISTINCT FROM 'f3fd7732de79a87660a55137b57346cd'
 OR (SELECT md5(prosrc) FROM pg_proc WHERE oid=to_regprocedure('public.respond_neroxa_public_proposal(uuid,text)')) IS DISTINCT FROM 'e8de7059cc32c4ba6045063ddcf44dba'
 THEN RAISE EXCEPTION 'LEGACY_TOKEN_RESTORE_MISMATCH'; END IF;
END $restore$;
\echo LEGACY_TOKEN_RESTORE_PASS
