#include <postgres.h>
#include <executor/spi.h>
#include <utils/builtins.h>
#include <catalog/pg_type.h>
#include <access/htup_details.h>
#include <catalog/pg_extension.h>
#include <commands/extension.h>
#include <utils/syscache.h>
#include <utils/inval.h>
#include <utils/lsyscache.h>
#include <utils/typcache.h>

#include "postal_code_country.h"

static pc_saved_plan country_format_plan;

// The extension's schema, read from pg_extension (get_extension_schema() is not available before PostgreSQL 16).
Oid pc_extension_schema_oid (void) {
   Oid ext = get_extension_oid("postcode", false);
   HeapTuple tup = SearchSysCache1(EXTENSIONOID, ObjectIdGetDatum(ext));
   if (!HeapTupleIsValid(tup)) elog(ERROR, "cache lookup failed for extension %u", ext);
   Oid nsp = ((Form_pg_extension) GETSTRUCT(tup))->extnamespace;
   ReleaseSysCache(tup);
   return nsp;
}

const char *pc_schema_prefix (void) {
   return psprintf("%s.", quote_identifier(get_namespace_name(pc_extension_schema_oid())));
}

// ---- noticing changes ------------------------------------------------------------------------------------------------
// The lookups have the schema's name written into them, so they must be prepared again if the extension is moved
// (which changes the tables' own entries) or its schema renamed. Changes to other tables are ignored: any temporary
// table would otherwise cost a session all its compiled patterns.
static const char *const watched_names[] = { "postal_code_country_formats", "postal_code_languages", "postal_code_format_parts" };
#define N_WATCHED 3
static Oid    watched[N_WATCHED];
static uint32 watched_schema = 0;      // the schema's hash value in the system cache
static uint64 generation = 1;

static void relation_changed (Datum arg, Oid relid) {
   bool ours = !OidIsValid(relid);     // "anything may have changed"
   for (int i = 0; i < N_WATCHED; i++) if (relid == watched[i]) ours = true;
   if (ours) generation++;
}

static void schema_changed (Datum arg, int cacheid, uint32 hashvalue) {
   if (hashvalue == 0 || hashvalue == watched_schema) generation++;
}

uint64 pc_lookup_generation (void) { return generation; }

SPIPlanPtr pc_prepare_lookup (pc_saved_plan *saved, const char *query, int nargs, Oid *argtypes) {
   static bool registered = false;
   if (!registered) {
      CacheRegisterRelcacheCallback(relation_changed, (Datum) 0);
      CacheRegisterSyscacheCallback(NAMESPACEOID, schema_changed, (Datum) 0);
      registered = true;
   }
   if (saved->plan && saved->generation == generation) return saved->plan;
   if (saved->plan) {
      SPIPlanPtr old = saved->plan;
      saved->plan = NULL;
      SPI_freeplan(old);
   }

   // Watch first, then note the generation, then look: a change that arrives while preparing is then never missed
   Oid nsp = pc_extension_schema_oid();
   watched_schema = GetSysCacheHashValue1(NAMESPACEOID, ObjectIdGetDatum(nsp));
   for (int i = 0; i < N_WATCHED; i++) watched[i] = get_relname_relid(watched_names[i], nsp);
   uint64 as_of = generation;

   const char *schema = pc_schema_prefix();
   SPIPlanPtr plan = SPI_prepare(psprintf(query, schema, schema), nargs, argtypes);
   if (!plan)
      ereport(ERROR, (errmsg("postal_code: failed to prepare a lookup (SPI error %d)", SPI_result)));
   if (SPI_keepplan(plan) != 0)
      ereport(ERROR, (errmsg("postal_code: failed to save a lookup plan")));
   saved->plan = plan;
   saved->generation = as_of;
   return plan;
}

Oid pc_btree_operator (Oid type, int strategy) {
   TypeCacheEntry *t = lookup_type_cache(type, TYPECACHE_BTREE_OPFAMILY);
   if (!OidIsValid(t->btree_opf)) return InvalidOid;
   return get_opfamily_member(t->btree_opf, t->btree_opintype, t->btree_opintype, (int16) strategy);
}

char *pc_lookup_country_format (const char iso2[2], int *version) {
   *version = -1;
   MemoryContext caller_context = CurrentMemoryContext;
   char cc[3] = { iso2[0], iso2[1], '\0' };
   char *result = NULL;

   if (SPI_connect() != SPI_OK_CONNECT)
      ereport(ERROR, (errmsg("postal_code: SPI_connect failed looking up country '%s'", cc)));

   Oid argtypes[1] = { TEXTOID };
   SPIPlanPtr plan = pc_prepare_lookup(&country_format_plan,
      "SELECT cf.format_name, (SELECT max(l.version) FROM %spostal_code_languages l WHERE l.iso2 = cf.iso2) "
      "FROM %spostal_code_country_formats cf WHERE cf.iso2 = $1", 1, argtypes);

   Datum values[1] = { CStringGetTextDatum(cc) };
   int rc = SPI_execute_plan(plan, values, NULL, /* read_only */ true, 1);
   if (rc != SPI_OK_SELECT)
      ereport(ERROR, (errmsg("postal_code: country-format lookup failed (SPI error %d)", rc)));

   if (SPI_processed > 0) {
      bool isnull;
      Datum d = SPI_getbinval(SPI_tuptable->vals[0], SPI_tuptable->tupdesc, 1, &isnull);
      if (!isnull) {
         // Copy out into the CALLER's context before SPI_finish()
         // tears down the context this Datum's text data lives in.
         char *spi_str = TextDatumGetCString(d);
         result = MemoryContextStrdup(caller_context, spi_str);

         bool version_null;
         Datum vd = SPI_getbinval(SPI_tuptable->vals[0], SPI_tuptable->tupdesc, 2, &version_null);
         if (!version_null) *version = (int) DatumGetInt16(vd);
      }
   }

   SPI_finish();
   return result;
}
