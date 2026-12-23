-- A negated class does not take in the lower-case letters. [^A] used to have 26 codes that were written in lower case and so
-- could not be read back.
SELECT postal_code_pattern_check('/[^A]\d/') AS stored, postal_code_pattern_size('/[^A]/') AS size;
SELECT postal_code_pattern_check(p) = p AS as_written FROM (SELECT '/' || postal_code_pattern_check('/[^A]\d/') || '/' AS s) x, LATERAL (SELECT postal_code_pattern_check(s) AS p) y;
SELECT postal_code_pattern_check('/[!-~]/');
SELECT add_country_template('XG', '/[^A-Y][^0]/');
SELECT 'XG-Z1'::postal_code, 'XG-z1'::postal_code = 'XG-Z1' AS folded, is_valid_postal_code('XG-Z0'), is_valid_postal_code('XG-A1');
SELECT upper_bound('XG-Z')::text::postal_code = upper_bound('XG-Z') AS bound_reads_back;

-- One stored before means what it did: Z is still the 59th character from the space, and { still the 92nd
INSERT INTO postal_code_languages (iso2, version, source, pattern) VALUES ('XH', 1, '/[^A]/', '[^A]');
SELECT add_country_format('XH', 'pattern');
CREATE TEMP TABLE old AS SELECT v::postal_code AS pc FROM unnest(ARRAY['XH-Z', 'XH-{']) v;
SELECT postal_code_same_codes('[^A]', '[^a-zA]') AS same;
-- giving it again corrects it, as a new version, and what was stored before still reads the same
SELECT add_country_template('XH', '/[^A]/');
SELECT version, pattern FROM postal_code_languages WHERE iso2 = 'XH' ORDER BY version;
SELECT pc, pc = pc::text::postal_code AS current FROM old ORDER BY pc;

-- an escaped backslash does not escape the $ or / after it
SELECT postal_code_pattern_check('/A\\$/'), postal_code_pattern_check('/A\\/'), postal_code_pattern_size('/A\\$/');
SELECT postal_code_pattern_check('/A\/');
