-- pg_restore runs with an empty search_path, so nothing it runs may depend on finding the extension's functions by bare
-- name. Two did: a table with is_valid_postal_code() in a CHECK came back from a dump with no rows.
CREATE TABLE feed (raw text CHECK (is_valid_postal_code(raw)), pc postal_code);
CREATE MATERIALIZED VIEW areas AS SELECT prefix_of(pc, 'district') AS r, part(pc, 'area') AS a, parts(pc) AS p FROM feed;

SELECT set_config('search_path', '', false);
COPY public.feed FROM stdin;
US-90210	GB-M1 1AA
GB-M1 1AA	GB-SW1A 1AA
\.
COPY public.feed FROM stdin;
US-9021	\N
\.
REFRESH MATERIALIZED VIEW public.areas;
SELECT * FROM public.areas ORDER BY a;
SELECT public.is_valid_postal_code('90210', 'US'), public.is_valid_postal_code(NULL), public.to_postal_code('90210', 'US');
RESET search_path;

DROP MATERIALIZED VIEW areas;
DROP TABLE feed;

-- and it still follows the extension to another schema
BEGIN;
CREATE SCHEMA elsewhere;
ALTER EXTENSION postcode SET SCHEMA elsewhere;
SELECT pg_get_functiondef('elsewhere.is_valid_postal_code'::regproc) LIKE '%elsewhere.to_postal_code%' AS follows;
ROLLBACK;
