#include <postgres.h>
#include <miscadmin.h>
#include <executor/spi.h>
#include <utils/builtins.h>
#include <utils/memutils.h>
#include <catalog/pg_type.h>

#include "postal_code_fmt.h"
#include "postal_code_country.h"
#include "postal_code_lang.h"

#define CACHE_SLOTS 256

typedef struct { char iso2[2]; int version; pc_pattern *pat; } entry;
typedef struct { char iso2[2]; int fmt; pc_parts *parts; } pentry;

static MemoryContext langctx = NULL;           // everything compiled lives here; emptied on invalidation
static entry          cache[CACHE_SLOTS];
static int            ncached = 0;
static pentry         pcache[CACHE_SLOTS];            // parts patterns, in the same memory context and emptied with it
static int            npcached = 0;
static uint64         cached_generation = 0;           // the pc_lookup_generation() it was all read under
static pc_saved_plan  lang_plan;
static pc_saved_plan  parts_plan;

#define LANG_QUERY  "SELECT pattern FROM %spostal_code_languages WHERE iso2 = $1 AND version = $2"
#define PARTS_QUERY "SELECT pattern FROM %spostal_code_format_parts WHERE format_name = $1"

// Tells the pattern engine to stop once this statement has been cancelled or the session terminated. Only then: the
// CHECK_FOR_INTERRUPTS() that follows every call into the engine must be certain to raise the error, since a stopped
// call has no useful result.
static bool cancel_pending (void) {
   return InterruptPending && InterruptHoldoffCount == 0 && CritSectionCount == 0 &&
          (ProcDiePending || (QueryCancelPending && QueryCancelHoldoffCount == 0));
}

void _PG_init (void);
void _PG_init (void) { pc_pattern_set_stop(cancel_pending); }

static void *ctx_alloc (size_t n) { return MemoryContextAlloc(langctx, n); }

static void lang_begin (void) {
   if (!langctx)
      langctx = AllocSetContextCreate(CacheMemoryContext, "postal_code languages", ALLOCSET_DEFAULT_SIZES);
   if (cached_generation != pc_lookup_generation()) {      // emptied here, never under a caller's feet
      MemoryContextReset(langctx);
      ncached = 0;
      npcached = 0;
      cached_generation = pc_lookup_generation();
   }
}

const pc_pattern *pc_language_for (const char iso2[2], int version) {
   if (version < 1 || version > PC_FMT_LANG_LAST - PC_FMT_LANG_BASE) return NULL;

   lang_begin();
   for (int i = 0; i < ncached; i++)
      if (cache[i].version == version && cache[i].iso2[0] == iso2[0] && cache[i].iso2[1] == iso2[1]) return cache[i].pat;

   char cc[3] = { iso2[0], iso2[1], '\0' };
   if (SPI_connect() != SPI_OK_CONNECT)
      ereport(ERROR, (errmsg("postal_code: SPI_connect failed looking up the language of %s", cc)));

   Oid argtypes[2] = { TEXTOID, INT4OID };
   SPIPlanPtr plan = pc_prepare_lookup(&lang_plan, LANG_QUERY, 2, argtypes);

   Datum values[2] = { CStringGetTextDatum(cc), Int32GetDatum(version) };
   int rc = SPI_execute_plan(plan, values, NULL, true, 1);
   if (rc != SPI_OK_SELECT)
      ereport(ERROR, (errmsg("postal_code: language lookup failed (SPI error %d)", rc)));

   pc_pattern *pat = NULL;
   if (SPI_processed > 0) {
      bool isnull;
      Datum d = SPI_getbinval(SPI_tuptable->vals[0], SPI_tuptable->tupdesc, 1, &isnull);
      char *regex = TextDatumGetCString(d);
      char err[200];
      if (ncached == CACHE_SLOTS) { MemoryContextReset(langctx); ncached = 0; npcached = 0; }
      pat = pc_pattern_compile(regex, ctx_alloc, err, sizeof err);
      CHECK_FOR_INTERRUPTS();
      if (!pat)
         ereport(ERROR, (errcode(ERRCODE_DATA_CORRUPTED),
                         errmsg("postal_code_languages holds an invalid pattern for %s version %d: %s", cc, version, err)));
      cache[ncached].iso2[0] = iso2[0];
      cache[ncached].iso2[1] = iso2[1];
      cache[ncached].version = version;
      cache[ncached].pat = pat;
      ncached++;
   }

   SPI_finish();
   return pat;
}

// The parts pattern for a value's format tag: a language's own pattern (its names are part of it), or, for a
// compiled format, the row in postal_code_format_parts. NULL if there is none.
const pc_parts *pc_parts_for (const char iso2[2], int fmt) {
   bool is_lang = fmt >= PC_FMT_LANG_FIRST && fmt <= PC_FMT_LANG_LAST;
   if (!is_lang && !(fmt > PC_FMT_UNKNOWN && fmt < PC_FMT_MAX && pc_formats[fmt])) return NULL;

   lang_begin();
   char key0 = is_lang ? iso2[0] : ' ', key1 = is_lang ? iso2[1] : ' ';   // a compiled format does not depend on the country
   for (int i = 0; i < npcached; i++)
      if (pcache[i].fmt == fmt && pcache[i].iso2[0] == key0 && pcache[i].iso2[1] == key1) return pcache[i].parts;

   if (SPI_connect() != SPI_OK_CONNECT)
      ereport(ERROR, (errmsg("postal_code: SPI_connect failed looking up the parts of format %d", fmt)));

   Oid langtypes[2] = { TEXTOID, INT4OID };
   Oid fmttypes[1] = { TEXTOID };
   SPIPlanPtr plan = is_lang ? pc_prepare_lookup(&lang_plan, LANG_QUERY, 2, langtypes)
                             : pc_prepare_lookup(&parts_plan, PARTS_QUERY, 1, fmttypes);

   char cc[3] = { iso2[0], iso2[1], '\0' };
   Datum values[2];
   if (is_lang) {
      values[0] = CStringGetTextDatum(cc);
      values[1] = Int32GetDatum(fmt - PC_FMT_LANG_BASE);
   } else {
      values[0] = CStringGetTextDatum(pc_formats[fmt]->name);
   }
   int rc = SPI_execute_plan(plan, values, NULL, true, 1);
   if (rc != SPI_OK_SELECT)
      ereport(ERROR, (errmsg("postal_code: parts lookup failed (SPI error %d)", rc)));

   pc_parts *parts = NULL;
   if (SPI_processed > 0) {
      bool isnull;
      Datum d = SPI_getbinval(SPI_tuptable->vals[0], SPI_tuptable->tupdesc, 1, &isnull);
      char *regex = TextDatumGetCString(d);
      char err[200];
      if (npcached == CACHE_SLOTS) { MemoryContextReset(langctx); ncached = 0; npcached = 0; }
      parts = pc_parts_compile(regex, ctx_alloc, err, sizeof err);
      CHECK_FOR_INTERRUPTS();
      if (!parts)
         ereport(ERROR, (errcode(ERRCODE_DATA_CORRUPTED),
                         errmsg("the parts pattern of postal_code format %d is invalid: %s", fmt, err)));
      pcache[npcached].iso2[0] = key0;
      pcache[npcached].iso2[1] = key1;
      pcache[npcached].fmt = fmt;
      pcache[npcached].parts = parts;
      npcached++;
   }

   SPI_finish();
   return parts;
}
