-- A session that has used postal_code carries on when the extension is moved to another schema or that schema is renamed, and
-- the formats can be changed whatever the search_path.
\set SHOW_CONTEXT never
SELECT 'PL-00-950'::postal_code, part('GB-M1 1AA'::postal_code, 'area'), 'US-90210'::postal_code;
CREATE SCHEMA "Other one";
ALTER EXTENSION postcode SET SCHEMA "Other one";
SELECT 'PL-00-951'::"Other one".postal_code, "Other one".part('GB-M1 1AA'::"Other one".postal_code, 'area');
ALTER SCHEMA "Other one" RENAME TO "100% other";
SELECT 'PL-00-952'::"100% other".postal_code, "100% other".part('GB-M2 1AA'::"100% other".postal_code, 'area');

SELECT set_config('search_path', '', false);
SELECT "100% other".add_country_template('XM', 'NN-NN');
SELECT 'XM-1234'::"100% other".postal_code;
SELECT "100% other".add_country_template('XM', '/\d{2}-\d{3}/');
SELECT "100% other".add_country_format('XN', 'FR');
SELECT 'XM-12345'::"100% other".postal_code, 'XN-75001'::"100% other".postal_code;
SELECT "100% other".remove_country_format('XN');
SELECT "100% other".add_country_format('XN', 'nonsense');
DELETE FROM "100% other".postal_code_languages WHERE iso2 = 'XM';
-- renaming a part goes through the trigger as well
UPDATE "100% other".postal_code_languages SET pattern = '(?<a>\d{2})-\d{3}' WHERE iso2 = 'XM' AND version = 2;
SELECT "100% other".part('XM-12-345'::"100% other".postal_code, 'a');
-- the caller's own setting is left alone
SELECT current_setting('search_path') = '' AS unchanged;
RESET search_path;

-- moved and rolled back
BEGIN;
ALTER EXTENSION postcode SET SCHEMA public;
SELECT 'PL-00-953'::postal_code;
ROLLBACK;
SELECT 'PL-00-954'::"100% other".postal_code;

ALTER EXTENSION postcode SET SCHEMA public;
SELECT 'PL-00-955'::postal_code, part('XM-12-345'::postal_code, 'a');
DROP SCHEMA "100% other";
