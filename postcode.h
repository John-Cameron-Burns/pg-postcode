#ifndef POSTCODE_H__
#define POSTCODE_H__

#include <stdbool.h>
#include <stdint.h>
#include "areas.h"

// Up to PG13, postgres.h transitively defined the uppercase TRUE/FALSE
// macros this file uses; PG14 removed them in favour of plain C99 bool.
// The Makefile also defines these via -DTRUE=true -DFALSE=false, but
// that only helps for builds that go through this exact Makefile --
// guarding it here too means the source still builds correctly under a
// different build wrapper (e.g. pgxn install) that doesn't pass those
// flags.
#ifndef TRUE
#define TRUE true
#endif
#ifndef FALSE
#define FALSE false
#endif

#define STR(macro) QUOTE(macro)
#define QUOTE(name) #name

#ifndef EXTVERSION
#error  EXTVERSION is not defined
#endif

#define N_ELEMS(arr) (sizeof(arr) / sizeof(arr[0]))

// unsigned throughout: shifting a signed int into its top bit is undefined
#define GET_BITS(var,pos,len)     ((var) >> (pos) & ((1u<<(len))-1))
#define CLR_BITS(var,pos,len)     ((var) &= ~(((1u<<(len))-1)<<(pos)))
#define SET_BITS(var,pos,len,set) ((var) = ((var) &~ (((1u<<(len))-1)<<(pos))) | ((uint32_t) (set)<<(pos)))

#define GET_WALK2(p)       GET_BITS(p,  0, 5)
#define GET_WALK1(p)       GET_BITS(p,  5, 5)
#define GET_SECTOR(p)      GET_BITS(p, 10, 4)
#define GET_DISTRICT2(p)   GET_BITS(p, 14, 6)
#define GET_DISTRICT1(p)   GET_BITS(p, 20, 4)
#define GET_AREA(p)        GET_BITS(p, 24, 8)

#define SET_WALK2(p,v)     SET_BITS(p,  0, 5, v)
#define SET_WALK1(p,v)     SET_BITS(p,  5, 5, v)
#define SET_SECTOR(p,v)    SET_BITS(p, 10, 4, v)
#define SET_DISTRICT2(p,v) SET_BITS(p, 14, 6, v)
#define SET_DISTRICT1(p,v) SET_BITS(p, 20, 4, v)
#define SET_AREA(p,v)      SET_BITS(p, 24, 8, v)

// each subsequent mask includes the preceeding range
#define MASK_WALK(p)       CLR_BITS(p, 0, 10)
#define MASK_SECTOR(p)	   CLR_BITS(p, 0, 14)
#define MASK_DISTRICT(p)   CLR_BITS(p, 0, 24)

// write 1 or 2 chars to buffer and advance pointer
// WRITE_AREA() may need prior call to postcode_binchk() to ensure index validity
#define WRITE_AREA(b,p) do { b = stpncpy(b, areas[GET_AREA(p)-1], 2); } while(0)

#define WRITE_DISTRICT(b,p) do { *(b++) = GET_DISTRICT1(p) + 47; \
           if (GET_DISTRICT2(p)) *(b++) = GET_DISTRICT2(p) + 47; } while(0)

#define WRITE_SECTOR(b,p) do { *(b++) = GET_SECTOR(p) + 47; } while(0)

#define WRITE_WALK(b,p) do { *(b++) = GET_WALK1(p) + 64; \
                             *(b++) = GET_WALK2(p) + 64; } while(0)

#endif
