-- Equality joins can be hashed or merged, and queries that use the types can run in parallel. Once an equality join with
-- no index compared every pair of rows, and one use of the types kept a whole query to a single process.

CREATE TEMP TABLE j1 AS
SELECT ('M' || 1 + i % 9 || ' ' || i / 9 % 10 || substr('ABDEF', 1 + i / 90 % 5, 1) || 'A')::postcode AS uk,
       ('GB-M' || 1 + i % 9 || ' ' || i / 9 % 10 || substr('ABDEF', 1 + i / 90 % 5, 1) || 'A')::postal_code AS pc,
       (1 + i % 9 || 'A')::dps AS dp
FROM generate_series(0, 449) i;
CREATE TEMP TABLE j2 AS SELECT * FROM j1;
ANALYZE j1; ANALYZE j2;

-- the kinds of plan step that match a pattern
CREATE FUNCTION pg_temp.steps(q text, what text) RETURNS SETOF text LANGUAGE plpgsql AS $$
DECLARE l text;
BEGIN
   FOR l IN EXECUTE 'EXPLAIN (COSTS OFF) ' || q LOOP
      IF l ~ what THEN RETURN NEXT regexp_replace(l, '^[ >-]*', ''); END IF;
   END LOOP;
END $$;

SET enable_nestloop = off;
SET enable_mergejoin = off;
SELECT pg_temp.steps('SELECT * FROM j1 JOIN j2 USING (uk)', 'Join|Loop') AS uk,
       pg_temp.steps('SELECT * FROM j1 JOIN j2 USING (pc)', 'Join|Loop') AS pc,
       pg_temp.steps('SELECT * FROM j1 JOIN j2 USING (dp)', 'Join|Loop') AS dp;
SELECT (SELECT count(*) FROM j1 JOIN j2 USING (uk)) AS uk, (SELECT count(*) FROM j1 JOIN j2 USING (pc)) AS pc,
       (SELECT count(*) FROM j1 JOIN j2 USING (dp)) AS dp;
RESET enable_mergejoin;
SET enable_hashjoin = off;
SELECT pg_temp.steps('SELECT * FROM j1 JOIN j2 USING (uk)', 'Join|Loop') AS uk,
       pg_temp.steps('SELECT * FROM j1 JOIN j2 USING (pc)', 'Join|Loop') AS pc,
       pg_temp.steps('SELECT * FROM j1 JOIN j2 USING (dp)', 'Join|Loop') AS dp;
SELECT (SELECT count(*) FROM j1 JOIN j2 USING (uk)) AS uk, (SELECT count(*) FROM j1 JOIN j2 USING (pc)) AS pc,
       (SELECT count(*) FROM j1 JOIN j2 USING (dp)) AS dp;
RESET enable_hashjoin;
RESET enable_nestloop;

-- hash indexes, and hash partitions, which use the extended functions
CREATE INDEX j1_hash ON j1 USING hash (pc);
SET enable_seqscan = off;
SELECT count(*) FROM j1 WHERE pc = 'GB-M1 0AA';
RESET enable_seqscan;
CREATE TEMP TABLE hp (uk postcode, pc postal_code, dp dps) PARTITION BY HASH (uk, pc, dp);
CREATE TEMP TABLE hp0 PARTITION OF hp FOR VALUES WITH (MODULUS 2, REMAINDER 0);
CREATE TEMP TABLE hp1 PARTITION OF hp FOR VALUES WITH (MODULUS 2, REMAINDER 1);
INSERT INTO hp SELECT uk, pc, dp FROM j1;
SELECT count(*), count(*) FILTER (WHERE tableoid = 'hp0'::regclass) BETWEEN 100 AND 350 AS spread FROM hp;
SELECT opcname, amvalidate(o.oid) FROM pg_opclass o JOIN pg_type t ON t.oid = opcintype
WHERE typname IN ('postcode', 'postal_code', 'dps') ORDER BY 1;

-- Every function is safe in parallel but the ones here. (A new one that is not marked shows up in this list.)
SELECT p.oid::regprocedure AS not_safe
FROM pg_proc p JOIN pg_depend d ON d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e'
     JOIN pg_extension e ON e.oid = d.refobjid AND e.extname = 'postcode'
WHERE p.proparallel <> 's' ORDER BY p.proname COLLATE "C";

CREATE TABLE par AS SELECT uk, pc, pc::text AS t FROM j1;
ANALYZE par;
SET parallel_setup_cost = 0;
SET parallel_tuple_cost = 0;
SET min_parallel_table_scan_size = 0;
SELECT pg_temp.steps($$SELECT count(*) FROM par WHERE uk % 'M1' AND pc % 'GB-M1' AND part(pc, 'area') = 'M' AND t::postal_code = pc$$, 'Parallel');
SELECT count(*) FROM par WHERE uk % 'M1' AND pc % 'GB-M1' AND part(pc, 'area') = 'M' AND t::postal_code = pc;
DROP TABLE par;
