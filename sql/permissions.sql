-- An ordinary user, with no privileges but those everyone has, can use both types. postal_code looks its formats up in
-- tables with the user's own privileges, and once nobody but the owner could read them.
\set VERBOSITY terse
CREATE ROLE regress_postcode_user;
CREATE TABLE permissions_test (pc postal_code, us postal_code('US'), uk postcode);
GRANT SELECT, INSERT ON permissions_test TO regress_postcode_user;

SET ROLE regress_postcode_user;
-- a compiled format, a pattern, and a country of neither
INSERT INTO permissions_test VALUES ('GB-SW1A 1AA', 'US-90210-1234', 'SW1A 1AA'), ('NL-1012 AB', 'US-90210', 'M1 2AA');
SELECT * FROM permissions_test ORDER BY pc;
SELECT 'ZZ-123'::postal_code;
SELECT postal_code('2226', 'LU') AS built, to_postal_code('US-9021') AS lenient, is_valid_postal_code('PL-00-950') AS valid;

-- searching, with a constant and with a column
SELECT pc FROM permissions_test WHERE pc % 'NL-1012';
SELECT pc FROM permissions_test, (VALUES ('GB-SW1A')) v(f) WHERE pc <@ postal_prefix(f);
SELECT outcode(pc) FROM permissions_test ORDER BY pc;

-- parts
SELECT part(pc, 'area') AS area, parts(pc), prefix_of(pc, 'district') FROM permissions_test WHERE pc % 'GB-SW';
SELECT parts(pc) FROM permissions_test WHERE pc % 'NL-1';

-- everything there is to look at
SELECT format, name, note FROM postal_code_world WHERE iso2 = 'GI';
SELECT name FROM postal_code_parts WHERE iso2 = 'GB' ORDER BY ord;
SELECT column_name, locked_to_country FROM postal_code_columns WHERE table_name = 'permissions_test' ORDER BY 1;
SELECT c.relname AS not_readable FROM pg_class c JOIN pg_depend d ON d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e'
     JOIN pg_extension e ON e.oid = d.refobjid AND e.extname = 'postcode'
WHERE c.relkind IN ('r', 'v') AND NOT has_table_privilege(c.oid, 'SELECT');

-- but not change the formats
SELECT add_country_template('XQ', 'NNN');
SELECT remove_country_format('US');
DELETE FROM postal_code_languages;
RESET ROLE;

DROP TABLE permissions_test;
DROP ROLE regress_postcode_user;
