// Compile/run checks for ArdestanPin.h against simulated board
// cores, selected with -DPIN_VARIANT=uno|nano_esp32|esp8266.
// Uno/Mega/Due define A-names as static const (not macros) and
// no D-names; Nano ESP32 defines D/A as constexpr under
// BOARD_HAS_PIN_REMAP; ESP8266 boards define D0-D10/A0 as
// static const.  #ifdef alone cannot see any of those.
#include <cassert>
#include <cstdint>
#include <cstdio>

#if PIN_VARIANT == 1
// Uno-like (AVR): A0-A5 static const, no D-names.
#define ARDUINO_ARCH_AVR
static const uint8_t A0 = 14;
static const uint8_t A1 = 15;
static const uint8_t A2 = 16;
static const uint8_t A3 = 17;
static const uint8_t A4 = 18;
static const uint8_t A5 = 19;
#elif PIN_VARIANT == 2
// Nano ESP32-like: constexpr D0-D13 / A0-A7, GPIO values.
#define BOARD_HAS_PIN_REMAP
static constexpr uint8_t D0 = 44;
static constexpr uint8_t D1 = 43;
static constexpr uint8_t D2 = 5;
static constexpr uint8_t D3 = 6;
static constexpr uint8_t D4 = 7;
static constexpr uint8_t D5 = 8;
static constexpr uint8_t D6 = 9;
static constexpr uint8_t D7 = 10;
static constexpr uint8_t D8 = 17;
static constexpr uint8_t D9 = 18;
static constexpr uint8_t D10 = 21;
static constexpr uint8_t D11 = 38;
static constexpr uint8_t D12 = 47;
static constexpr uint8_t D13 = 48;
static constexpr uint8_t A0 = 1;
static constexpr uint8_t A1 = 2;
static constexpr uint8_t A2 = 3;
static constexpr uint8_t A3 = 4;
static constexpr uint8_t A4 = 11;
static constexpr uint8_t A5 = 12;
static constexpr uint8_t A6 = 13;
static constexpr uint8_t A7 = 14;
#elif PIN_VARIANT == 3
// NodeMCU-like (ESP8266): static const D0-D10, A0 only.
#define ESP8266
#define ARDUINO_ESP8266_NODEMCU
static const uint8_t D0 = 16;
static const uint8_t D1 = 5;
static const uint8_t D2 = 4;
static const uint8_t D3 = 0;
static const uint8_t D4 = 2;
static const uint8_t D5 = 14;
static const uint8_t D6 = 12;
static const uint8_t D7 = 13;
static const uint8_t D8 = 15;
static const uint8_t D9 = 3;
static const uint8_t D10 = 1;
static const uint8_t A0 = 17;
#endif

#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "ArdestanPin.h"

static int32_t pin_of(ARSymID id) {
    ARValue v;
    v.sym_id = id;
    return ardestan_pin_argument(ARMessageType::SYM_ID, v, 127);
}

int main() {
#if PIN_VARIANT == 1
    assert(pin_of(ID_D13) == 13);   // numeric fallback
    assert(pin_of(ID_D69) == 69);
    assert(pin_of(ID_A1) == 15);    // static const, via arch guard
    assert(pin_of(ID_A6) == -1);    // not on an Uno: inert
#elif PIN_VARIANT == 2
    assert(pin_of(ID_D13) == 48);   // constexpr, via remap guard
    assert(pin_of(ID_D2) == 5);
    assert(pin_of(ID_A1) == 2);
    assert(pin_of(ID_A7) == 14);
    assert(pin_of(ID_D14) == 14);   // beyond board: numeric
#elif PIN_VARIANT == 3
    assert(pin_of(ID_D1) == 5);     // static const, via whitelist
    assert(pin_of(ID_D10) == 1);
    assert(pin_of(ID_A0) == 17);
    assert(pin_of(ID_A1) == -1);    // no A1 on ESP8266: inert
    assert(pin_of(ID_D13) == 13);   // beyond board: numeric
#endif
    printf("pin_variant_check %d OK\n", PIN_VARIANT);
    return 0;
}
