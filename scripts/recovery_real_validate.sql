\echo MG_VALIDACAO_CONTAGENS
DO $audit$
DECLARE r record; actual bigint;
BEGIN
  IF current_setting('session_replication_role') <> 'origin' THEN RAISE EXCEPTION 'MG_REPLICATION_ROLE'; END IF;
  FOR r IN SELECT * FROM pg_temp.mg_expected LOOP
    EXECUTE format('SELECT count(*) FROM %s',r.rel) INTO actual;
    IF actual <> r.baseline+r.additional THEN RAISE EXCEPTION 'MG_ROW_COUNT'; END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM pg_temp.mg_rls_expected e JOIN pg_class c ON c.oid=e.rel WHERE NOT c.relrowsecurity) THEN RAISE EXCEPTION 'MG_RLS'; END IF;
  IF EXISTS (SELECT 1 FROM pg_index i WHERE NOT i.indisvalid AND (i.indrelid IN (SELECT rel FROM pg_temp.mg_expected) OR i.indrelid IN (SELECT rel FROM pg_temp.mg_rls_expected))) THEN RAISE EXCEPTION 'MG_INDEX'; END IF;
END $audit$;
\echo MG_VALIDACAO_FK
DO $audit$
DECLARE r record; matches text; allnull text; allnotnull text; missing boolean;
BEGIN
  FOR r IN SELECT c.* FROM pg_constraint c WHERE c.contype='f' AND (c.conrelid IN (SELECT rel FROM pg_temp.mg_expected) OR c.conrelid IN (SELECT rel FROM pg_temp.mg_rls_expected)) LOOP
    SELECT string_agg(format('p.%I OPERATOR(%I.%s) c.%I',pa.attname,ns.nspname,o.oprname,ca.attname),' AND ' ORDER BY k.pos),
      string_agg(format('c.%I IS NULL',ca.attname),' AND ' ORDER BY k.pos),
      string_agg(format('c.%I IS NOT NULL',ca.attname),' AND ' ORDER BY k.pos)
    INTO matches,allnull,allnotnull FROM unnest(r.conkey,r.confkey,r.conpfeqop) WITH ORDINALITY k(child,parent,op,pos)
      JOIN pg_attribute ca ON ca.attrelid=r.conrelid AND ca.attnum=k.child
      JOIN pg_attribute pa ON pa.attrelid=r.confrelid AND pa.attnum=k.parent
      JOIN pg_operator o ON o.oid=k.op JOIN pg_namespace ns ON ns.oid=o.oprnamespace
      WHERE o.oprname='=';
    IF matches IS NULL OR cardinality(r.conkey) <> (SELECT count(*) FROM unnest(r.conpfeqop) u(op) JOIN pg_operator o ON o.oid=u.op WHERE o.oprname='=') OR r.confmatchtype NOT IN ('s','f') THEN RAISE EXCEPTION 'MG_UNSUPPORTED_FK'; END IF;
    EXECUTE format('SELECT EXISTS(SELECT 1 FROM %s c WHERE (%s) AND NOT EXISTS(SELECT 1 FROM %s p WHERE %s))',r.conrelid::regclass,CASE WHEN r.confmatchtype='f' THEN 'NOT ('||allnull||')' ELSE allnotnull END,r.confrelid::regclass,matches) INTO missing;
    IF missing THEN RAISE EXCEPTION 'MG_FOREIGN_KEY'; END IF;
  END LOOP;
END $audit$;
\echo MG_VALIDACAO_CONCLUIDA
