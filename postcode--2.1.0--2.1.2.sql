-- postcode 2.1.0 -> 2.1.2: any user can use postal_code.
--
-- (There is no 2.1.1 of the extension: that release changed only its documentation.)
--
-- Reading or writing a postal_code looks up the country's format, and the parts of a code are looked up too, with the
-- privileges of the user running the query. Nobody but the extension's owner and superusers could read these, so
-- for everyone else even 'US-90210'::postal_code failed with "permission denied". They hold reference data
-- only. Changing them (add_country_template() and the like) still takes privileges of its own.
GRANT SELECT ON postal_code_country_formats, postal_code_languages, postal_code_format_parts TO PUBLIC;
