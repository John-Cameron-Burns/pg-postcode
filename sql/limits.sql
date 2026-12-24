-- Only codes that exist: in binary input, as the bounds of a range, and in outcodes. Digits and letters used to be
-- allowed one past their last value, which made codes such as "AB1 :AA" that could be stored but not loaded back.
\set VERBOSITY terse

-- Binary input, with the bytes made by copying out numbers. postcode is 8 bits of area, 4 and 6 of district, 4 of sector and
-- 5 + 5 of walk; digits count from 1, letters from 1, and in the district's second character letters from 18.
CREATE FUNCTION pg_temp.uk(area int, d1 int, d2 int, sector int, w1 int, w2 int) RETURNS int LANGUAGE sql AS
   'SELECT (area << 24) | (d1 << 20) | (d2 << 14) | (sector << 10) | (w1 << 5) | w2';
CREATE TEMP TABLE uk (p postcode);
CREATE TEMP TABLE pc (p postal_code);

\copy (SELECT pg_temp.uk(1, 10, 10, 10, 26, 26)) TO 'results/limits.data' (FORMAT binary)
\copy uk FROM 'results/limits.data' (FORMAT binary)
\copy (SELECT pg_temp.uk(1, 2, 43, 1, 1, 1)) TO 'results/limits.data' (FORMAT binary)
\copy uk FROM 'results/limits.data' (FORMAT binary)
SELECT p, p::text::postcode = p AS reloads FROM uk ORDER BY p;
-- one too many in each field, and a leading zero
\copy (SELECT pg_temp.uk(1, 11, 0, 1, 1, 1)) TO 'results/limits.data' (FORMAT binary)
\copy uk FROM 'results/limits.data' (FORMAT binary)
\copy (SELECT pg_temp.uk(1, 2, 11, 1, 1, 1)) TO 'results/limits.data' (FORMAT binary)
\copy uk FROM 'results/limits.data' (FORMAT binary)
\copy (SELECT pg_temp.uk(1, 2, 0, 11, 1, 1)) TO 'results/limits.data' (FORMAT binary)
\copy uk FROM 'results/limits.data' (FORMAT binary)
\copy (SELECT pg_temp.uk(1, 2, 0, 1, 27, 1)) TO 'results/limits.data' (FORMAT binary)
\copy uk FROM 'results/limits.data' (FORMAT binary)
\copy (SELECT pg_temp.uk(1, 2, 0, 1, 1, 27)) TO 'results/limits.data' (FORMAT binary)
\copy uk FROM 'results/limits.data' (FORMAT binary)
\copy (SELECT pg_temp.uk(1, 1, 6, 1, 1, 1)) TO 'results/limits.data' (FORMAT binary)
\copy uk FROM 'results/limits.data' (FORMAT binary)

-- postal_code: 10 bits of country, 6 of format, 48 of code, which for GB is a postcode as above. Start from real values.
CREATE TEMP TABLE bits AS SELECT 0::bigint AS gb, 0::bigint AS us;
\copy (SELECT 'GB-AB1 1AA'::postal_code, 'US-90210'::postal_code) TO 'results/limits.data' (FORMAT binary)
\copy bits FROM 'results/limits.data' (FORMAT binary)
DELETE FROM bits WHERE gb = 0;
\copy (SELECT gb FROM bits) TO 'results/limits.data' (FORMAT binary)
\copy pc FROM 'results/limits.data' (FORMAT binary)
SELECT p FROM pc;
-- sector 11; then the country as 31, 31, and as 'U' and 26
\copy (SELECT gb + (9 << 10) FROM bits) TO 'results/limits.data' (FORMAT binary)
\copy pc FROM 'results/limits.data' (FORMAT binary)
\copy (SELECT us | (1023::bigint << 54) FROM bits) TO 'results/limits.data' (FORMAT binary)
\copy pc FROM 'results/limits.data' (FORMAT binary)
\copy (SELECT us & ~(31::bigint << 54) | (26::bigint << 54) FROM bits) TO 'results/limits.data' (FORMAT binary)
\copy pc FROM 'results/limits.data' (FORMAT binary)

-- a table may hold such codes from before: they are still shown, with a ? for what is wrong, but not as real ones
BEGIN;
CREATE CAST (int AS postcode) WITHOUT FUNCTION;
SELECT p, part(p, 'area') AS no_parts FROM (SELECT pg_temp.uk(1, 2, 0, 11, 1, 1)::postcode UNION ALL SELECT pg_temp.uk(1, 2, 0, 1, 1, 27)::postcode) v(p);
SELECT pg_temp.uk(200, 2, 0, 1, 1, 1)::postcode;
ROLLBACK;

-- range_upper() carries, instead of going one past the end of a field
SELECT f, range_lower(f), range_upper(f) FROM unnest(ARRAY['SW1A 1ZZ', 'SW1A 1AZ', 'LS1 9', 'LS1 9ZZ', 'LS99', 'LS9Z', 'LS9Z 9ZZ', 'LS0', 'LS0 9', 'ZE', 'GX', 'LS1', 'BA']) f;
-- Every bound but the last area's is a postcode, the next one there is: nothing lies between a fragment's last code and it
CREATE TEMP TABLE codes AS
SELECT (a || d || ' ' || s || w)::postcode AS p, a, d, s, w
FROM unnest(ARRAY['LS', 'M', 'ZE', 'GX']) a, unnest(ARRAY['0', '0A', '0Z', '1', '10', '19', '1A', '1Z', '9', '99', '9A', '9Z']) d,
     unnest(ARRAY['0', '9']) s, unnest(ARRAY['AA', 'AZ', 'ZA', 'ZZ']) w;
SELECT count(*) AS fragments,
       count(*) FILTER (WHERE range_upper(f)::text !~ '^[A-Z]{1,2}[0-9][0-9A-Z]? [0-9][A-Z]{2}$') AS not_a_postcode,
       count(*) FILTER (WHERE EXISTS (SELECT FROM codes WHERE (p % f) <> (p >= range_lower(f) AND p < range_upper(f)))) AS wrong
FROM (SELECT DISTINCT unnest(ARRAY[a, a || d, a || d || ' ' || s, p::text]) AS f FROM codes) x;
EXPLAIN (COSTS OFF) SELECT p FROM codes WHERE p % 'GX';

-- a leading zero is refused in an outcode, as in a full code; district 0 itself is real
SELECT t, is_valid_postal_code(t) FROM unnest(ARRAY['GB-M05', 'GB-LS01', 'GB-M00', 'JE-JE05', 'GB-M05 1AA', 'GB-M0', 'GB-M0A', 'GB-M50']) t;
SELECT count(*) AS none FROM codes WHERE p % 'M05';
SELECT range_lower('M05');
SELECT postal_prefix('GB-M0'), to_postal_prefix('GB-M05') AS none;
