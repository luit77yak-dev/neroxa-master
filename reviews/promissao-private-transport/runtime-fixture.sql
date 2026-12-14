\set ON_ERROR_STOP on
CREATE DATABASE neroxa_worker_lab;
\connect neroxa_worker_lab
CREATE ROLE neroxa_runtime LOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD :'lab_password';
CREATE SCHEMA neroxa_promissao_transport;
REVOKE ALL ON SCHEMA neroxa_promissao_transport FROM PUBLIC;
CREATE FUNCTION neroxa_promissao_transport.send_proposal(claims jsonb,pid uuid,org uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF session_user <> 'neroxa_runtime'
 OR pid IS DISTINCT FROM '75000000-0000-4000-8000-000000000001'::uuid
 OR org IS DISTINCT FROM '30000000-0000-4000-8000-000000000001'::uuid
 OR claims->>'sub' IS DISTINCT FROM '10000000-0000-4000-8000-000000000001'
 OR claims->>'session_id' IS DISTINCT FROM '20000000-0000-4000-8000-000000000001'
 OR claims->>'aal' IS DISTINCT FROM 'aal2'
 THEN RAISE EXCEPTION 'fixture denied' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('id',pid,'status','SENT','billing_started',false);
END;
$$;
REVOKE ALL ON FUNCTION neroxa_promissao_transport.send_proposal(jsonb,uuid,uuid) FROM PUBLIC;
GRANT USAGE ON SCHEMA neroxa_promissao_transport TO neroxa_runtime;
GRANT EXECUTE ON FUNCTION neroxa_promissao_transport.send_proposal(jsonb,uuid,uuid) TO neroxa_runtime;
