-- pc % 'constant' is rewritten as a range, which uses an index. That must not change what is evaluated, nor depend on the
-- search_path.
CREATE TABLE planned AS SELECT ('LS' || 1 + i % 9 || ' ' || i / 9 % 10 || 'AB')::postcode AS uk,
                               ('US-' || 10000 + i)::postal_code AS pc FROM generate_series(0, 4999) i;
CREATE INDEX ON planned (uk);
CREATE INDEX ON planned (pc);
ANALYZE planned;

-- a volatile left-hand side is evaluated once
CREATE SEQUENCE calls;
CREATE FUNCTION next_uk() RETURNS postcode LANGUAGE sql VOLATILE AS $$ SELECT nextval('calls'); SELECT 'LS24 1AA'::postcode $$;
CREATE FUNCTION next_pc() RETURNS postal_code LANGUAGE sql VOLATILE AS $$ SELECT nextval('calls'); SELECT 'US-90210'::postal_code $$;
SELECT next_uk() % 'LS24' AS uk;
SELECT nextval('calls') - 1 AS calls;
SELECT next_pc() % 'US-902' AS pc;
SELECT nextval('calls') - 3 AS calls;

-- the index is used with the operator's schema on the search_path, and without
CREATE FUNCTION pg_temp.uses_index(q text) RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE plan json;
BEGIN
   EXECUTE 'EXPLAIN (FORMAT json) ' || q INTO plan;
   RETURN plan::text ~ 'Index Cond';
END $$;
SELECT pg_temp.uses_index($$SELECT * FROM public.planned WHERE uk OPERATOR(public.%) 'LS1 1'$$) AS uk,
       pg_temp.uses_index($$SELECT * FROM public.planned WHERE pc OPERATOR(public.%) 'US-1234'$$) AS pc;
SELECT set_config('search_path', '', false);
SELECT pg_temp.uses_index($$SELECT * FROM public.planned WHERE uk OPERATOR(public.%) 'LS1 1'$$) AS uk,
       pg_temp.uses_index($$SELECT * FROM public.planned WHERE pc OPERATOR(public.%) 'US-1234'$$) AS pc;
SELECT count(*) FROM public.planned WHERE pc OPERATOR(public.%) 'US-1234';
RESET search_path;

DROP TABLE planned;
DROP FUNCTION next_uk(), next_pc();
DROP SEQUENCE calls;
