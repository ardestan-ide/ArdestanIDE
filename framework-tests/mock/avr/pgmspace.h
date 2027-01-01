// Host stand-in for <avr/pgmspace.h>: PROGMEM data lives in ordinary
// memory, so pgm_read_word is a plain dereference.
#ifndef MOCK_AVR_PGMSPACE_H
#define MOCK_AVR_PGMSPACE_H

#include <stdint.h>

#ifndef PROGMEM
#define PROGMEM
#endif

static inline uint16_t pgm_read_word(const uint16_t* p)
{
    return *p;
}

#endif
