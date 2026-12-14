-- Synthetic only: these rules are not Anderson's approval or live catalog.
DO $test$
DECLARE i uuid:=gen_random_uuid(); other uuid:=gen_random_uuid(); o uuid; a uuid; b uuid; c uuid; disabled uuid;
 offer record; j jsonb; q jsonb; n integer:=0;
BEGIN
 FOR offer IN SELECT * FROM (VALUES ('Combo 1',10999,3),('Combo 2',13999,3),('12 esfihas',7999,12),('18 esfihas',9999,18),('24 esfihas',10999,24)) v(name,price,slots) LOOP
  o:=gen_random_uuid(); a:=gen_random_uuid(); b:=gen_random_uuid(); c:=gen_random_uuid(); disabled:=gen_random_uuid();
  INSERT INTO neroxa_promissao_combo_review.offers VALUES(i,o,offer.name,1,offer.price,offer.slots,true,true);
  INSERT INTO neroxa_promissao_combo_review.flavors VALUES(i,o,a,'A',true),(i,o,b,'B',true),(i,o,c,'C',true),(i,o,disabled,'Disabled',false);
  j:=jsonb_build_object('selection_contract','PDV_COMBO_V1','offer_id',o,'revision',1,'quantity',2,'expected_unit_price_cents',offer.price,
   'choices',jsonb_build_array(jsonb_build_object('flavor_id',a,'quantity',offer.slots-1),jsonb_build_object('flavor_id',b,'quantity',1)));
  q:=neroxa_promissao_combo_review.prepare_combo(i,j);
  IF q->>'line_total_cents' IS DISTINCT FROM (2*offer.price)::text OR q->>'selection_count' IS DISTINCT FROM offer.slots::text
  OR q IS DISTINCT FROM neroxa_promissao_combo_review.prepare_combo(i,j) THEN RAISE EXCEPTION 'quote mismatch'; END IF;
  IF q IS DISTINCT FROM neroxa_promissao_combo_review.prepare_combo(i,jsonb_set(j,'{choices}',jsonb_build_array(j->'choices'->1,j->'choices'->0))) THEN RAISE EXCEPTION 'noncanonical selection'; END IF;
  BEGIN PERFORM neroxa_promissao_combo_review.prepare_combo(other,j); RAISE EXCEPTION 'foreign instance passed' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM neroxa_promissao_combo_review.prepare_combo(i,j||'{"expected_unit_price_cents":1}'); RAISE EXCEPTION 'price accepted' USING ERRCODE='P0002'; EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  BEGIN PERFORM neroxa_promissao_combo_review.prepare_combo(i,j||'{"revision":2}'); RAISE EXCEPTION 'stale revision accepted' USING ERRCODE='P0002'; EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  BEGIN PERFORM neroxa_promissao_combo_review.prepare_combo(i,j||'{"payment":"PIX"}'); RAISE EXCEPTION 'extra field accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM neroxa_promissao_combo_review.prepare_combo(i,jsonb_set(j,'{choices,1,flavor_id}',to_jsonb(disabled))); RAISE EXCEPTION 'disabled flavor accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM neroxa_promissao_combo_review.prepare_combo(i,jsonb_set(j,'{choices,1,quantity}','2')); RAISE EXCEPTION 'wrong count accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM neroxa_promissao_combo_review.prepare_combo(i,jsonb_set(j,'{choices,1,flavor_id}',to_jsonb(a))); RAISE EXCEPTION 'duplicate row accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  UPDATE neroxa_promissao_combo_review.offers SET repetition_allowed=false,revision=2 WHERE instance_id=i AND offer_id=o;
  BEGIN PERFORM neroxa_promissao_combo_review.prepare_combo(i,j||'{"revision":2}'); RAISE EXCEPTION 'repetition accepted' USING ERRCODE='P0002'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  IF offer.slots=3 THEN
   q:=neroxa_promissao_combo_review.prepare_combo(i,j||jsonb_build_object('revision',2,'choices',jsonb_build_array(jsonb_build_object('flavor_id',a,'quantity',1),jsonb_build_object('flavor_id',b,'quantity',1),jsonb_build_object('flavor_id',c,'quantity',1))));
   IF q->>'line_total_cents' IS DISTINCT FROM (2*offer.price)::text THEN RAISE EXCEPTION 'distinct quote mismatch'; END IF;
  END IF;
  UPDATE neroxa_promissao_combo_review.offers SET enabled=false,repetition_allowed=NULL WHERE instance_id=i AND offer_id=o;
  BEGIN PERFORM neroxa_promissao_combo_review.prepare_combo(i,j||'{"revision":2}'); RAISE EXCEPTION 'unconfirmed offer accepted' USING ERRCODE='P0002'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  n:=n+1;
 END LOOP;
 IF n<>5 OR has_function_privilege('anon','neroxa_promissao_combo_review.prepare_combo(uuid,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','neroxa_promissao_combo_review.prepare_combo(uuid,jsonb)','EXECUTE')
 OR has_function_privilege('service_role','neroxa_promissao_combo_review.prepare_combo(uuid,jsonb)','EXECUTE')
 OR has_table_privilege('authenticated','neroxa_promissao_combo_review.offers','SELECT')
 THEN RAISE EXCEPTION 'combo review boundary failed'; END IF;
END $test$;
ROLLBACK;
\echo PROMISSAO_COMBO_QUOTE_REVIEW_PASS
