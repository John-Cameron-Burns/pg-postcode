-- postcode 2.1.0 -> 2.1.2: privileges, joins, parallel queries, and restoring a dump.
--
-- (There is no 2.1.1 of the extension: that release changed only its documentation.)

-- ---- any user can use postal_code -------------------------------------------------------------------------
-- Reading or writing a postal_code looks up the country's format, and the parts of a code are looked up too, with the
-- privileges of the user running the query. Nobody but the extension's owner and superusers could read these, so
-- for everyone else even 'US-90210'::postal_code failed with "permission denied". All of them hold reference data
-- only. Changing them (add_country_template() and the like) still takes privileges of its own.
GRANT SELECT ON
   postal_code_country_formats, postal_code_languages, postal_code_format_parts, postal_code_formats,
   postal_code_builtin_countries, postal_code_user_countries, postal_code_iso_countries,
   postal_code_world, postal_code_parts, postal_code_columns
   TO PUBLIC;

-- (Every name in this table was shipped with a line break at its end, which postal_code_world showed.)
UPDATE postal_code_iso_countries SET name = rtrim(name, E'\n') WHERE name LIKE E'%\n';

-- ---- hash and merge joins, hash aggregation, hash indexes and partitions -----------------------------------
-- Without these, an equality join that had no index to use compared every row of one table with every row of the other.
CREATE FUNCTION postcode_hash(postcode)
   RETURNS integer
   AS 'MODULE_PATHNAME'
   LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION postcode_hash_extended(postcode, bigint)
   RETURNS bigint
   AS 'MODULE_PATHNAME'
   LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE OPERATOR CLASS postcode_hash_ops
DEFAULT FOR TYPE postcode USING hash AS
   OPERATOR 1 =,
   FUNCTION 1 postcode_hash(postcode),
   FUNCTION 2 postcode_hash_extended(postcode, bigint);

CREATE FUNCTION dps_hash(dps)
   RETURNS integer
   AS 'MODULE_PATHNAME'
   LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION dps_hash_extended(dps, bigint)
   RETURNS bigint
   AS 'MODULE_PATHNAME'
   LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE OPERATOR CLASS dps_hash_ops
DEFAULT FOR TYPE dps USING hash AS
   OPERATOR 1 =,
   FUNCTION 1 dps_hash(dps),
   FUNCTION 2 dps_hash_extended(dps, bigint);

CREATE FUNCTION postal_code_hash(postal_code)
   RETURNS integer
   AS 'MODULE_PATHNAME'
   LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE FUNCTION postal_code_hash_extended(postal_code, bigint)
   RETURNS bigint
   AS 'MODULE_PATHNAME'
   LANGUAGE C IMMUTABLE STRICT PARALLEL SAFE;

CREATE OPERATOR CLASS postal_code_hash_ops
DEFAULT FOR TYPE postal_code USING hash AS
   OPERATOR 1 =,
   FUNCTION 1 postal_code_hash(postal_code),
   FUNCTION 2 postal_code_hash_extended(postal_code, bigint);

-- ALTER OPERATOR can set these only from PostgreSQL 17
UPDATE pg_catalog.pg_operator SET oprcanhash = true, oprcanmerge = true
   WHERE oid IN ('=(postcode,postcode)'::regoperator, '=(dps,dps)'::regoperator, '=(postal_code,postal_code)'::regoperator);

-- ---- found without the search_path ---------------------------------------------------------------------------
-- These two called the extension's other functions by bare name, so they failed when its schema was not on the
-- search_path -- as while pg_restore runs, which then lost the rows of any table with one in a CHECK. A body
-- written this way is bound to the functions themselves, and still follows ALTER EXTENSION ... SET SCHEMA.
CREATE OR REPLACE FUNCTION is_valid_postal_code(postcode text, cc text DEFAULT NULL)
   RETURNS boolean
   LANGUAGE sql STABLE PARALLEL SAFE
   BEGIN ATOMIC
      SELECT CASE WHEN $1 IS NULL THEN NULL ELSE to_postal_code($1, $2) IS NOT NULL END;
   END;

CREATE OR REPLACE FUNCTION prefix_of(postal_code, text)
   RETURNS postal_code_range
   LANGUAGE sql STABLE STRICT PARALLEL SAFE
   BEGIN ATOMIC
      SELECT postal_prefix(left($1::text, 3 + postal_code_part_end($1, $2)));
   END;

-- ---- changing the formats without the search_path -----------------------------------------------------------
-- These too found the extension's tables and functions by bare name. Their search_path is now the extension's
-- schema, found as they start so that it follows the extension when it is moved; the SET clause is what limits the
-- change to the call.
CREATE OR REPLACE FUNCTION add_country_format(cc text, format_name text)
   RETURNS void
   LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE
   norm_cc text := upper(cc);
BEGIN
   PERFORM set_config('search_path', (SELECT quote_ident(n.nspname) FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace
                                      WHERE e.extname = 'postcode') || ', pg_temp', true);
   IF norm_cc !~ '^[A-Z]{2}$' THEN
      RAISE EXCEPTION 'country code must be exactly two letters, got %', cc;
   END IF;
   IF NOT EXISTS (SELECT 1 FROM postal_code_formats WHERE name = format_name) THEN
      RAISE EXCEPTION 'unknown postal_code format %, must be one of: % (or use add_country_template() to define a new one)',
         format_name, (SELECT string_agg(name, ', ' ORDER BY name COLLATE "C") FROM postal_code_formats);
   END IF;
   IF format_name = 'pattern' AND NOT EXISTS (SELECT 1 FROM postal_code_languages WHERE iso2 = norm_cc) THEN
      RAISE EXCEPTION 'country % has no pattern yet: define one with add_country_template(%, ''...'')', norm_cc, quote_literal(norm_cc);
   END IF;
   INSERT INTO postal_code_user_countries (iso2, format_name)
   VALUES (norm_cc, format_name)
   ON CONFLICT (iso2) DO UPDATE SET format_name = EXCLUDED.format_name, assigned_at = now();
END;
$$;

CREATE OR REPLACE FUNCTION remove_country_format(cc text)
   RETURNS void
   LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE
   norm_cc text := upper(cc);
BEGIN
   PERFORM set_config('search_path', (SELECT quote_ident(n.nspname) FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace
                                      WHERE e.extname = 'postcode') || ', pg_temp', true);
   IF EXISTS (SELECT 1 FROM postal_code_builtin_countries WHERE iso2 = norm_cc) THEN
      -- a shipped assignment can't be deleted, only overridden: leave a tombstone
      INSERT INTO postal_code_user_countries (iso2, format_name) VALUES (norm_cc, NULL)
      ON CONFLICT (iso2) DO UPDATE SET format_name = NULL, assigned_at = now();
   ELSE
      DELETE FROM postal_code_user_countries WHERE iso2 = norm_cc;
   END IF;
END;
$$;

CREATE OR REPLACE FUNCTION postal_code_languages_are_permanent()
   RETURNS trigger
   LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
BEGIN
   PERFORM set_config('search_path', (SELECT quote_ident(n.nspname) FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace
                                      WHERE e.extname = 'postcode') || ', pg_temp', true);
   IF TG_OP = 'UPDATE'
      AND NEW.iso2 = OLD.iso2 AND NEW.version = OLD.version AND NEW.builtin = OLD.builtin
      AND NEW.created_at = OLD.created_at
      AND NEW.pattern <> OLD.pattern
      AND postal_code_same_codes(NEW.pattern, OLD.pattern) THEN
      RETURN NEW;
   END IF;
   RAISE EXCEPTION 'postal_code_languages rows are permanent: stored postal_code values are decoded with them'
      USING HINT = 'to change a country''s rules, add a new language with add_country_template(); a pattern can only be rewritten in place to one that denotes exactly the same codes, as when naming its parts';
END;
$$;

CREATE OR REPLACE FUNCTION add_country_template(cc text, spec text)
   RETURNS void
   LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE
   norm_cc text := upper(cc);
   re      text;
   cur     record;
   v       smallint;
   note    text;
BEGIN
   PERFORM set_config('search_path', (SELECT quote_ident(n.nspname) FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace
                                      WHERE e.extname = 'postcode') || ', pg_temp', true);
   IF norm_cc !~ '^[A-Z]{2}$' THEN
      RAISE EXCEPTION 'country code must be exactly two letters, got %', cc;
   END IF;
   re := postal_code_pattern_check(spec);
   note := postal_code_parts_check(re);          -- an error if some code could be split into its parts two ways
   IF note IS NOT NULL THEN
      RAISE NOTICE '%', note;
   END IF;

   -- one writer at a time, so two sessions cannot be given the same version
   LOCK TABLE postal_code_languages IN SHARE ROW EXCLUSIVE MODE;

   SELECT l.version, l.source, l.pattern, l.builtin INTO cur FROM postal_code_languages l WHERE l.iso2 = norm_cc ORDER BY l.version DESC LIMIT 1;
   IF cur.version IS NOT NULL AND postal_code_same_codes(cur.pattern, re) THEN
      -- the same codes, however written or named: never a new version (which would make different values)
      IF cur.pattern <> re AND cur.source <> spec THEN      -- (the very spec it was made from: nothing to say, as in 2.0.x)
         IF cur.builtin THEN
            -- a built-in language comes back with the extension, so it is never edited
            RAISE NOTICE 'the built-in language of % already denotes these codes and is kept as it is, with its own part names', norm_cc;
         ELSE
            UPDATE postal_code_languages SET source = spec, pattern = re WHERE iso2 = norm_cc AND version = cur.version;
         END IF;
      END IF;
   ELSE
      -- a different set of codes: the country's next language
      v := coalesce(cur.version, 0) + 1;
      IF v > 51 THEN
         RAISE EXCEPTION 'country % already has 51 postal_code languages, the most there is room for', norm_cc;
      END IF;
      INSERT INTO postal_code_languages (iso2, version, source, pattern) VALUES (norm_cc, v, spec, re);
   END IF;

   PERFORM add_country_format(norm_cc, 'pattern');
END;
$$;

-- ---- parallel queries -------------------------------------------------------------------------------------
-- Everything but the functions that change the formats, triggers, and planner support functions. (A query that uses
-- one function not marked safe is never run in parallel.)
ALTER FUNCTION postcode_in(cstring) PARALLEL SAFE;
ALTER FUNCTION postcode_out(postcode) PARALLEL SAFE;
ALTER FUNCTION postcode_recv(internal) PARALLEL SAFE;
ALTER FUNCTION postcode_send(postcode) PARALLEL SAFE;
ALTER FUNCTION postcode_validate(text) PARALLEL SAFE;
ALTER FUNCTION postcode_cmp(postcode,postcode) PARALLEL SAFE;
ALTER FUNCTION postcode_eq(postcode,postcode) PARALLEL SAFE;
ALTER FUNCTION postcode_ne(postcode,postcode) PARALLEL SAFE;
ALTER FUNCTION postcode_lt(postcode,postcode) PARALLEL SAFE;
ALTER FUNCTION postcode_gt(postcode,postcode) PARALLEL SAFE;
ALTER FUNCTION postcode_lte(postcode,postcode) PARALLEL SAFE;
ALTER FUNCTION postcode_gte(postcode,postcode) PARALLEL SAFE;
ALTER FUNCTION postcode_cmp_partial(postcode,text) PARALLEL SAFE;
ALTER FUNCTION postcode_eq_partial(postcode,text) PARALLEL SAFE;
ALTER FUNCTION postcode_ne_partial(postcode,text) PARALLEL SAFE;
ALTER FUNCTION range_lower(text) PARALLEL SAFE;
ALTER FUNCTION range_upper(text) PARALLEL SAFE;
ALTER FUNCTION to_char(postcode,text) PARALLEL SAFE;
ALTER FUNCTION postcode_to_text(postcode) PARALLEL SAFE;
ALTER FUNCTION text_to_postcode(text) PARALLEL SAFE;
ALTER FUNCTION dps_in(cstring) PARALLEL SAFE;
ALTER FUNCTION dps_out(dps) PARALLEL SAFE;
ALTER FUNCTION dps_recv(internal) PARALLEL SAFE;
ALTER FUNCTION dps_send(dps) PARALLEL SAFE;
ALTER FUNCTION dps_validate(text) PARALLEL SAFE;
ALTER FUNCTION dps_cmp(dps,dps) PARALLEL SAFE;
ALTER FUNCTION dps_eq(dps,dps) PARALLEL SAFE;
ALTER FUNCTION dps_ne(dps,dps) PARALLEL SAFE;
ALTER FUNCTION dps_lt(dps,dps) PARALLEL SAFE;
ALTER FUNCTION dps_gt(dps,dps) PARALLEL SAFE;
ALTER FUNCTION dps_lte(dps,dps) PARALLEL SAFE;
ALTER FUNCTION dps_gte(dps,dps) PARALLEL SAFE;
ALTER FUNCTION dps_to_text(dps) PARALLEL SAFE;
ALTER FUNCTION text_to_dps(text) PARALLEL SAFE;
ALTER FUNCTION postal_code_in(cstring,oid,integer) PARALLEL SAFE;
ALTER FUNCTION postal_code_out(postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_recv(internal,oid,integer) PARALLEL SAFE;
ALTER FUNCTION postal_code_send(postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_typmod_in(cstring[]) PARALLEL SAFE;
ALTER FUNCTION postal_code_typmod_out(integer) PARALLEL SAFE;
ALTER FUNCTION postal_code_enforce(postal_code,integer,boolean) PARALLEL SAFE;
ALTER FUNCTION postal_code_cmp(postal_code,postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_eq(postal_code,postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_ne(postal_code,postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_lt(postal_code,postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_gt(postal_code,postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_lte(postal_code,postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_gte(postal_code,postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code(text,text) PARALLEL SAFE;
ALTER FUNCTION to_postal_code(text) PARALLEL SAFE;
ALTER FUNCTION to_postal_code(text,text) PARALLEL SAFE;
ALTER FUNCTION lower_bound(text) PARALLEL SAFE;
ALTER FUNCTION upper_bound(text) PARALLEL SAFE;
ALTER FUNCTION outcode(postal_code) PARALLEL SAFE;
ALTER FUNCTION district(postal_code) PARALLEL SAFE;
ALTER FUNCTION country(postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_pattern_check(text) PARALLEL SAFE;
ALTER FUNCTION postal_code_pattern_size(text) PARALLEL SAFE;
ALTER FUNCTION postal_code_range(postal_code,postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_range(postal_code,postal_code,text) PARALLEL SAFE;
ALTER FUNCTION postal_code_multirange() PARALLEL SAFE;
ALTER FUNCTION postal_code_multirange(postal_code_range) PARALLEL SAFE;
ALTER FUNCTION postal_code_multirange(postal_code_range[]) PARALLEL SAFE;
ALTER FUNCTION postal_prefix(text) PARALLEL SAFE;
ALTER FUNCTION to_postal_prefix(text) PARALLEL SAFE;
ALTER FUNCTION postal_code_partial(postal_code,text) PARALLEL SAFE;
ALTER FUNCTION postal_code_not_partial(postal_code,text) PARALLEL SAFE;
ALTER FUNCTION postal_code_pattern_part_names(text) PARALLEL SAFE;
ALTER FUNCTION postal_code_same_codes(text,text) PARALLEL SAFE;
ALTER FUNCTION postal_code_parts_check(text) PARALLEL SAFE;
ALTER FUNCTION part(postal_code,text) PARALLEL SAFE;
ALTER FUNCTION parts(postal_code) PARALLEL SAFE;
ALTER FUNCTION postal_code_part_end(postal_code,text) PARALLEL SAFE;
ALTER FUNCTION part(postcode,text) PARALLEL SAFE;
ALTER FUNCTION parts(postcode) PARALLEL SAFE;
ALTER FUNCTION prefix_of(postcode,text) PARALLEL SAFE;
