-- pc % fragment and postal_prefix(fragment) are computed at plan time when the fragment is a constant, and row by
-- row when it comes from a column. Both must mean the same, however untidily the fragment is typed: the plan-time
-- path once skipped the tidying, so 'US-90210 ' as a constant left out the ZIP+4 codes that it matched as a column.

CREATE TEMP TABLE codes AS SELECT t::postal_code AS pc FROM (VALUES
   ('US-90210'), ('US-90210-1234'), ('US-90211'), ('BR-01310'), ('BR-01310-100'), ('NL-1234'), ('NL-1234 AB'),
   ('PT-1000'), ('PT-1000-001'), ('LB-1107'), ('LB-1107 2020'), ('MT-VLT'), ('MT-VLT 1010'), ('GB-LS24'),
   ('GB-LS24 9JT'), ('CA-K1A'), ('CA-K1A 0B1'), ('IE-D6W'), ('FR-75001'), ('CZ-110 00')) v(t);

-- the reported case
CREATE TEMP TABLE one_fragment AS SELECT 'US-90210 '::text AS frag;
SELECT count(*) AS constant FROM codes WHERE pc % 'US-90210 ';
SELECT count(*) AS from_a_column FROM codes, one_fragment WHERE pc % frag;
SELECT count(*) AS constant FROM codes WHERE pc <@ postal_prefix('US-90210 ');
SELECT count(*) AS from_a_column FROM codes, one_fragment WHERE pc <@ postal_prefix(frag);

-- several countries, each fragment typed several ways
CREATE TEMP TABLE fragments AS
SELECT f AS clean, replace(w.pattern, '*', f) AS frag
FROM (VALUES ('US-90210'), ('US-902'), ('BR-01310'), ('NL-1234'), ('PT-1000'), ('LB-1107'), ('MT-VLT'),
             ('GB-LS24'), ('GB-LS24 9'), ('CA-K1A'), ('IE-D6W'), ('FR-75'), ('CZ-110')) v(f),
     (VALUES ('*'), ('* '), ('*   '), (E'*\t'), (E'*\n'), (E'*\r\n'), (' *'), ('  * ')) w(pattern)
UNION ALL
SELECT f, replace(f, '-', s) FROM (VALUES ('US-90210'), ('NL-1234'), ('GB-LS24')) v(f), (VALUES (' - '), ('- '), (' -')) w(s)
UNION ALL
SELECT 'GB-LS24 9', 'GB-LS24   9 '
UNION ALL
SELECT NULL, f FROM (VALUES (''), (' '), ('nonsense '), ('ZZ-1 '), ('US-9x ')) v(f);      -- not fragments

-- The fragment goes into the query text, so it really is a constant; EXECUTE ... USING hides a difference.
CREATE FUNCTION pg_temp.constant(condition text, fragment text) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
   EXECUTE 'SELECT count(*) FROM codes WHERE ' || replace(condition, 'FRAG', quote_literal(fragment)) INTO n;
   RETURN n;
END $$;

-- each of these lists the fragments that differ: none
SELECT quote_literal(frag) AS fragment, constant, from_a_column
FROM (SELECT frag, pg_temp.constant('pc % FRAG', frag) AS constant,
             (SELECT count(*) FROM codes WHERE pc % frag) AS from_a_column FROM fragments) x
WHERE constant <> from_a_column ORDER BY frag COLLATE "C";

SELECT quote_literal(frag) AS fragment, constant, from_a_column
FROM (SELECT frag, pg_temp.constant('pc !% FRAG', frag) AS constant,
             (SELECT count(*) FROM codes WHERE pc !% frag) AS from_a_column FROM fragments) x
WHERE constant <> from_a_column ORDER BY frag COLLATE "C";

SELECT quote_literal(frag) AS fragment, constant, from_a_column
FROM (SELECT frag, pg_temp.constant('pc <@ postal_prefix(FRAG)', frag) AS constant,
             (SELECT count(*) FROM codes WHERE pc <@ postal_prefix(frag)) AS from_a_column
      FROM fragments WHERE clean IS NOT NULL) x
WHERE constant <> from_a_column ORDER BY frag COLLATE "C";

-- and not merely the same: an untidy fragment matches what the tidy one does, which is never nothing
SELECT count(*) AS checked,
       count(*) FILTER (WHERE pg_temp.constant('pc % FRAG', frag) = 0) AS matched_nothing,
       count(*) FILTER (WHERE pg_temp.constant('pc % FRAG', frag) <> pg_temp.constant('pc % FRAG', clean)) AS differ_from_tidy
FROM fragments WHERE clean IS NOT NULL;

-- the untidy constant is folded into the plan, not left to run time
EXPLAIN (COSTS OFF) SELECT * FROM codes WHERE pc % 'US-90210 ';
