-- Short patterns can take a great deal of work to compile or check. That work is limited, and can be cancelled. Once
-- it was neither: the first two patterns here ran for minutes and for about a day, whatever statement_timeout said.

-- 'quick' if the call ends, with a result or an error, long before it would have; what it ends with otherwise
CREATE FUNCTION pg_temp.outcome(call text, OUT ended text, OUT quick boolean) LANGUAGE plpgsql AS $$
DECLARE began timestamptz := clock_timestamp();
BEGIN
   EXECUTE 'SELECT ' || call INTO ended;
   quick := clock_timestamp() - began < interval '60 s';
EXCEPTION WHEN invalid_parameter_value THEN
   ended := SQLERRM;
   quick := clock_timestamp() - began < interval '60 s';
END $$;

-- repeats of something that matches nothing: refused after a limited number of steps
SELECT * FROM pg_temp.outcome($$postal_code_pattern_check('/(){40}{40}{40}{40}{40}{40}{40}A/')$$);
SELECT * FROM pg_temp.outcome($$postal_code_same_codes('(){40}{40}{40}{40}{40}{40}{40}A', 'A')$$);
SELECT * FROM pg_temp.outcome($$postal_code_pattern_part_names('(){40}{40}{40}{40}{40}{40}{40}A')$$);
-- a few are harmless, and mean what they always did
SELECT postal_code_pattern_check('/A(){40}{40}/') AS allowed, postal_code_pattern_size('/A(){40}{40}/') AS codes;

-- twice as many routes through the pattern for each optional part: the check gives up on being exact, and says so
SELECT quick, ended LIKE 'the named parts could only be checked for ambiguity in part: checked % codes' AS in_part
FROM pg_temp.outcome($$postal_code_parts_check('(?<a>Z)(A?|B?){39}')$$);

-- work within the limits, but longer than the time allowed, stops when told to
SET statement_timeout = '50ms';
SELECT postal_code_parts_check('(?<a>Z)(A?|B?){39}');
SELECT postal_code_parts_check('(?<a>\d{4})(?<b>\d{3})');
SELECT postal_code_pattern_check('/([ -Z]' || repeat('(|||||||||||||||||||)', 90) || '){0,29}A[ -Z]{6}/');
RESET statement_timeout;
-- and leaves nothing behind that matters
SELECT postal_code_parts_check('(?<a>\d{2})(?<b>\d{3})') IS NULL AS fine, part('NL-1012 AB'::postal_code, 'digits');
