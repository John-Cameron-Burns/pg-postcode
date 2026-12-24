-- A full postcode ends in a digit and two letters, so if what comes before that is a valid outcode there is only
-- one way to read it, wherever the spaces were typed. Both types must read it that way.

CREATE FUNCTION pg_temp.uk(t text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN RETURN t::postcode::text; EXCEPTION WHEN invalid_text_representation THEN RETURN 'invalid'; END $$;
CREATE FUNCTION pg_temp.gb(t text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN RETURN ('GB-' || t)::postal_code::text; EXCEPTION WHEN invalid_text_representation THEN RETURN 'invalid'; END $$;

SELECT t AS typed, pg_temp.uk(t) AS postcode, pg_temp.gb(t) AS postal_code
FROM unnest(ARRAY['M12 AA', 'M1 2AA', 'M12AA', 'M 12AA', 'M12A A', 'M1 2 AA', 'm123 aa', 'M12 3AA', 'SW1A1 AA', 'SW1 A1AA',
                  'S W 1 A 1 A A', 'EC1A1 BB']) WITH ORDINALITY u(t, n) ORDER BY n;

-- the outcode must still be a valid one, and all three of the last characters must be there
SELECT t AS typed, pg_temp.uk(t) AS postcode, pg_temp.gb(t) AS postal_code
FROM unnest(ARRAY['Q12 AA', 'M012 AA', 'M 012AA', 'M001 AA', 'M1234 AA', 'M 2AA', '1 2AA', 'M12 A', 'M1 2', 'M12', 'M1-2AA', 'M12 AAA']) WITH ORDINALITY u(t, n)
ORDER BY n;

-- spaces around it are a different matter: postal_code trims them, postcode has always refused them
SELECT pg_temp.uk(' M1 2AA') AS before, pg_temp.uk('M1 2AA ') AS after, pg_temp.uk('M12 AA ') AS both_faults, pg_temp.gb('M12 AA ') AS postal_code;

-- Cut short after the sector, a code could be in M1 or be the district M12, so postal_code refuses it, however the two
-- digits are kept apart. A space anywhere else in an outcode leaves one reading.
SELECT t AS typed, pg_temp.gb(t) AS postal_code
FROM unnest(ARRAY['M1 2', 'm1  2', 'M1-2', 'M1.2', 'M 1 2', 'GB M1 2', 'LS1 9', 'LS24 9', 'SW1A 1', 'M12', 'M 12', 'SW 1A', 'SW1 A'])
     WITH ORDINALITY u(t, n) ORDER BY n;
SELECT is_valid_postal_code('GB-M1 2') AS valid, to_postal_code('GB-M1 2') AS lenient, is_valid_postal_code('IM-IM1 2') AS isle_of_man;
SELECT postal_code('M1 2', 'GB');

-- a space at every place in every shape of postcode
CREATE TEMP TABLE spellings AS
SELECT oc || ' ' || ic AS code, overlay(oc || ic PLACING ' ' FROM p FOR 0) AS typed
FROM unnest(ARRAY['M1', 'M0', 'M25', 'M60', 'LS1', 'LS24', 'GU10', 'W1A', 'EC1A', 'SW1W']) oc,
     unnest(ARRAY['1AA', '2AB', '0ZZ', '9XY']) ic, LATERAL generate_series(2, length(oc || ic)) p;
SELECT count(*) AS spellings, count(*) FILTER (WHERE pg_temp.uk(typed) <> code) AS postcode_wrong,
       count(*) FILTER (WHERE pg_temp.gb(typed) <> 'GB-' || code) AS postal_code_wrong FROM spellings;

-- Fragments keep their meaning, because in them the space matters: LS1 9 is a sector of LS1, LS19 is a district.
CREATE TEMP TABLE uk AS SELECT t::postcode AS pc FROM unnest(ARRAY['LS1 9AA', 'LS19 1AA', 'M12 3AA', 'M1 2AA']) t;
SELECT f AS fragment, (SELECT array_agg(pc::text ORDER BY pc) FROM uk WHERE pc % f) AS matches
FROM unnest(ARRAY['LS1 9', 'LS19', 'LS1', 'M1 2', 'M12', 'M 12', 'M1 23']) WITH ORDINALITY u(f, n) ORDER BY n;
-- and a full postcode as the fragment follows the same rule as input, as a constant and from a column
SELECT pc FROM uk WHERE pc % 'M123 AA';
SELECT pc FROM uk, (VALUES ('M123 AA')) v(f) WHERE pc % f;
