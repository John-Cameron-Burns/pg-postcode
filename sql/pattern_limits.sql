-- A pattern is parsed by recursive functions, so its nesting and its length are limited. Without the limits the
-- patterns below that are far too deep or too long ran out of stack and crashed the server, for any user.
-- Every function that takes a pattern must refuse them with an ordinary error.

-- The error a call raises, without the pattern it quotes (up to two million characters here); 'accepted' if none.
CREATE FUNCTION pg_temp.outcome(call text, pattern text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
   EXECUTE 'SELECT ' || call USING pattern;
   RETURN 'accepted';
EXCEPTION WHEN invalid_parameter_value THEN
   RETURN replace(SQLERRM, pattern, '...');
END $$;

-- [ ] in a template: 30 deep is allowed, 31 is not
SELECT d AS depth, pg_temp.outcome('postal_code_pattern_check($1)', 'N' || repeat('[', d) || 'N' || repeat(']', d))
FROM (VALUES (1), (30), (31), (1000)) v(d) ORDER BY d;

-- far too deep, or too long, for each function that takes a template or a /regular expression/
SELECT v.call, p.what, pg_temp.outcome(v.call, p.pattern)
FROM (VALUES (1, 'postal_code_pattern_check($1)'), (2, 'postal_code_pattern_size($1)'),
             (3, 'add_country_template(''XQ'', $1)')) v(c, call),
     (VALUES (1, '[ x 4000',   repeat('[', 4000)),
             (2, '[ x 100000', repeat('[', 100000)),
             (3, '/A???.../',  '/A' || repeat('?', 1000000) || '/'),
             (4, '/A|A|.../',  '/' || repeat('A|', 1000000) || 'A/')) p(n, what, pattern)
ORDER BY v.c, p.n;

-- and for each that takes a bare regular expression. Each ? wraps the one before it, and each | all those before it.
SELECT v.call, p.what, pg_temp.outcome(v.call, p.pattern)
FROM (VALUES (1, 'postal_code_pattern_part_names($1)'), (2, 'postal_code_parts_check($1)'),
             (3, 'postal_code_same_codes($1, ''A'')'), (4, 'postal_code_same_codes(''A'', $1)')) v(c, call),
     (VALUES (1, 'A???...',       'A' || repeat('?', 1000000)),
             (2, '(?<a>A)???...', '(?<a>A)' || repeat('?', 1000000)),
             (3, 'A|A|...',       repeat('A|', 1000000) || 'A')) p(n, what, pattern)
ORDER BY v.c, p.n;

-- the longest pattern allowed is 4095 characters (slashes not counted), and one that long and that deep is safe
SELECT n AS length,
       pg_temp.outcome('postal_code_pattern_check($1)', '/A' || repeat('?', n - 2) || 'B/') AS pattern_check,
       pg_temp.outcome('postal_code_same_codes($1, $1)', 'A' || repeat('?', n - 2) || 'B') AS same_codes,
       pg_temp.outcome('postal_code_parts_check($1)', '(?<a>A)' || repeat('?', n - 8) || 'B') AS parts_check
FROM (VALUES (4095), (4096)) v(n) ORDER BY n;

-- no pattern the extension ships comes anywhere near that
SELECT count(*) AS long_built_in_patterns FROM postal_code_languages WHERE builtin AND length(pattern) > 400;
