//
//  ArdestanPin.h
//  Ardestan
//
//  Pin-argument resolution shared by the pin objects
//  (ain / din / din_change / dout / aout / pin_mode / servo /
//  tone / uln2003).
//
//  A pin argument may be a plain integer (13), a digital pin
//  name (D13) or an analog pin name (A1).  Supported names
//  are D0-D69 and A0-A15.
//
//  Resolution, in order: a board-core macro of the same name
//  (#ifdef D13); a board-core constant of the same name on
//  boards known to define one (constexpr/static const cannot
//  be detected with #ifdef, so these are whitelisted by
//  board/architecture macro: Nano ESP32 BOARD_HAS_PIN_REMAP
//  D0-D13/A0-A7, common ESP8266 boards D0-D10/A0, AVR/SAM/
//  SAMD A0-A5, Due A0-A11, Mega2560 A0-A15); then, for D
//  names, the plain number (D13 -> 13, correct on Uno/Mega/
//  Due).  An A-name with no known board definition (e.g. A6
//  on an Uno) resolves to -1, i.e. no pin, exactly like an
//  out-of-range integer.  Limitation: a board that defines
//  D/A constants but is not whitelisted above falls back to
//  the numeric D value / inert A value.
//  Copyright (c) 2027 Hiroki Nishino. All rights reserved.
//

#ifndef ArdestanPin_h
#define ArdestanPin_h

#include <stdint.h>
#include "ArdestanIDs.h"
#include "Ardestan.h"

// Returns the pin number for an init argument, or -1 when the
// argument is not an integer / D-name / A-name in 0..max_pin.
static inline int32_t ardestan_pin_argument(ARMessageType type,
                                            ARValue value,
                                            int32_t max_pin)
{
    int32_t pin = -1;
    if (type == ARMessageType::INT) {
        pin = value.i;
    } else if (type == ARMessageType::SYM_ID) {
        switch (value.sym_id) {
#ifdef D0
    case ID_D0: pin = D0; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D0: pin = D0; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D0: pin = D0; break;
#else
    case ID_D0: pin = 0; break;
#endif
#ifdef D1
    case ID_D1: pin = D1; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D1: pin = D1; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D1: pin = D1; break;
#else
    case ID_D1: pin = 1; break;
#endif
#ifdef D2
    case ID_D2: pin = D2; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D2: pin = D2; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D2: pin = D2; break;
#else
    case ID_D2: pin = 2; break;
#endif
#ifdef D3
    case ID_D3: pin = D3; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D3: pin = D3; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D3: pin = D3; break;
#else
    case ID_D3: pin = 3; break;
#endif
#ifdef D4
    case ID_D4: pin = D4; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D4: pin = D4; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D4: pin = D4; break;
#else
    case ID_D4: pin = 4; break;
#endif
#ifdef D5
    case ID_D5: pin = D5; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D5: pin = D5; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D5: pin = D5; break;
#else
    case ID_D5: pin = 5; break;
#endif
#ifdef D6
    case ID_D6: pin = D6; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D6: pin = D6; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D6: pin = D6; break;
#else
    case ID_D6: pin = 6; break;
#endif
#ifdef D7
    case ID_D7: pin = D7; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D7: pin = D7; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D7: pin = D7; break;
#else
    case ID_D7: pin = 7; break;
#endif
#ifdef D8
    case ID_D8: pin = D8; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D8: pin = D8; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D8: pin = D8; break;
#else
    case ID_D8: pin = 8; break;
#endif
#ifdef D9
    case ID_D9: pin = D9; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D9: pin = D9; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D9: pin = D9; break;
#else
    case ID_D9: pin = 9; break;
#endif
#ifdef D10
    case ID_D10: pin = D10; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D10: pin = D10; break;
#elif defined(ARDUINO_ESP8266_NODEMCU) || defined(ARDUINO_ESP8266_WEMOS_D1MINI) || defined(ARDUINO_ESP8266_WEMOS_D1MINILITE) || defined(ARDUINO_ESP8266_WEMOS_D1R1) || defined(ARDUINO_ESP8266_WEMOS_D1R2) || defined(ARDUINO_ESP8266_ESPDUINO) || defined(ARDUINO_ESP8266_THING) || defined(ARDUINO_ESP8266_THING_DEV)
    case ID_D10: pin = D10; break;
#else
    case ID_D10: pin = 10; break;
#endif
#ifdef D11
    case ID_D11: pin = D11; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D11: pin = D11; break;
#else
    case ID_D11: pin = 11; break;
#endif
#ifdef D12
    case ID_D12: pin = D12; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D12: pin = D12; break;
#else
    case ID_D12: pin = 12; break;
#endif
#ifdef D13
    case ID_D13: pin = D13; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_D13: pin = D13; break;
#else
    case ID_D13: pin = 13; break;
#endif
#ifdef D14
    case ID_D14: pin = D14; break;
#else
    case ID_D14: pin = 14; break;
#endif
#ifdef D15
    case ID_D15: pin = D15; break;
#else
    case ID_D15: pin = 15; break;
#endif
#ifdef D16
    case ID_D16: pin = D16; break;
#else
    case ID_D16: pin = 16; break;
#endif
#ifdef D17
    case ID_D17: pin = D17; break;
#else
    case ID_D17: pin = 17; break;
#endif
#ifdef D18
    case ID_D18: pin = D18; break;
#else
    case ID_D18: pin = 18; break;
#endif
#ifdef D19
    case ID_D19: pin = D19; break;
#else
    case ID_D19: pin = 19; break;
#endif
#ifdef D20
    case ID_D20: pin = D20; break;
#else
    case ID_D20: pin = 20; break;
#endif
#ifdef D21
    case ID_D21: pin = D21; break;
#else
    case ID_D21: pin = 21; break;
#endif
#ifdef D22
    case ID_D22: pin = D22; break;
#else
    case ID_D22: pin = 22; break;
#endif
#ifdef D23
    case ID_D23: pin = D23; break;
#else
    case ID_D23: pin = 23; break;
#endif
#ifdef D24
    case ID_D24: pin = D24; break;
#else
    case ID_D24: pin = 24; break;
#endif
#ifdef D25
    case ID_D25: pin = D25; break;
#else
    case ID_D25: pin = 25; break;
#endif
#ifdef D26
    case ID_D26: pin = D26; break;
#else
    case ID_D26: pin = 26; break;
#endif
#ifdef D27
    case ID_D27: pin = D27; break;
#else
    case ID_D27: pin = 27; break;
#endif
#ifdef D28
    case ID_D28: pin = D28; break;
#else
    case ID_D28: pin = 28; break;
#endif
#ifdef D29
    case ID_D29: pin = D29; break;
#else
    case ID_D29: pin = 29; break;
#endif
#ifdef D30
    case ID_D30: pin = D30; break;
#else
    case ID_D30: pin = 30; break;
#endif
#ifdef D31
    case ID_D31: pin = D31; break;
#else
    case ID_D31: pin = 31; break;
#endif
#ifdef D32
    case ID_D32: pin = D32; break;
#else
    case ID_D32: pin = 32; break;
#endif
#ifdef D33
    case ID_D33: pin = D33; break;
#else
    case ID_D33: pin = 33; break;
#endif
#ifdef D34
    case ID_D34: pin = D34; break;
#else
    case ID_D34: pin = 34; break;
#endif
#ifdef D35
    case ID_D35: pin = D35; break;
#else
    case ID_D35: pin = 35; break;
#endif
#ifdef D36
    case ID_D36: pin = D36; break;
#else
    case ID_D36: pin = 36; break;
#endif
#ifdef D37
    case ID_D37: pin = D37; break;
#else
    case ID_D37: pin = 37; break;
#endif
#ifdef D38
    case ID_D38: pin = D38; break;
#else
    case ID_D38: pin = 38; break;
#endif
#ifdef D39
    case ID_D39: pin = D39; break;
#else
    case ID_D39: pin = 39; break;
#endif
#ifdef D40
    case ID_D40: pin = D40; break;
#else
    case ID_D40: pin = 40; break;
#endif
#ifdef D41
    case ID_D41: pin = D41; break;
#else
    case ID_D41: pin = 41; break;
#endif
#ifdef D42
    case ID_D42: pin = D42; break;
#else
    case ID_D42: pin = 42; break;
#endif
#ifdef D43
    case ID_D43: pin = D43; break;
#else
    case ID_D43: pin = 43; break;
#endif
#ifdef D44
    case ID_D44: pin = D44; break;
#else
    case ID_D44: pin = 44; break;
#endif
#ifdef D45
    case ID_D45: pin = D45; break;
#else
    case ID_D45: pin = 45; break;
#endif
#ifdef D46
    case ID_D46: pin = D46; break;
#else
    case ID_D46: pin = 46; break;
#endif
#ifdef D47
    case ID_D47: pin = D47; break;
#else
    case ID_D47: pin = 47; break;
#endif
#ifdef D48
    case ID_D48: pin = D48; break;
#else
    case ID_D48: pin = 48; break;
#endif
#ifdef D49
    case ID_D49: pin = D49; break;
#else
    case ID_D49: pin = 49; break;
#endif
#ifdef D50
    case ID_D50: pin = D50; break;
#else
    case ID_D50: pin = 50; break;
#endif
#ifdef D51
    case ID_D51: pin = D51; break;
#else
    case ID_D51: pin = 51; break;
#endif
#ifdef D52
    case ID_D52: pin = D52; break;
#else
    case ID_D52: pin = 52; break;
#endif
#ifdef D53
    case ID_D53: pin = D53; break;
#else
    case ID_D53: pin = 53; break;
#endif
#ifdef D54
    case ID_D54: pin = D54; break;
#else
    case ID_D54: pin = 54; break;
#endif
#ifdef D55
    case ID_D55: pin = D55; break;
#else
    case ID_D55: pin = 55; break;
#endif
#ifdef D56
    case ID_D56: pin = D56; break;
#else
    case ID_D56: pin = 56; break;
#endif
#ifdef D57
    case ID_D57: pin = D57; break;
#else
    case ID_D57: pin = 57; break;
#endif
#ifdef D58
    case ID_D58: pin = D58; break;
#else
    case ID_D58: pin = 58; break;
#endif
#ifdef D59
    case ID_D59: pin = D59; break;
#else
    case ID_D59: pin = 59; break;
#endif
#ifdef D60
    case ID_D60: pin = D60; break;
#else
    case ID_D60: pin = 60; break;
#endif
#ifdef D61
    case ID_D61: pin = D61; break;
#else
    case ID_D61: pin = 61; break;
#endif
#ifdef D62
    case ID_D62: pin = D62; break;
#else
    case ID_D62: pin = 62; break;
#endif
#ifdef D63
    case ID_D63: pin = D63; break;
#else
    case ID_D63: pin = 63; break;
#endif
#ifdef D64
    case ID_D64: pin = D64; break;
#else
    case ID_D64: pin = 64; break;
#endif
#ifdef D65
    case ID_D65: pin = D65; break;
#else
    case ID_D65: pin = 65; break;
#endif
#ifdef D66
    case ID_D66: pin = D66; break;
#else
    case ID_D66: pin = 66; break;
#endif
#ifdef D67
    case ID_D67: pin = D67; break;
#else
    case ID_D67: pin = 67; break;
#endif
#ifdef D68
    case ID_D68: pin = D68; break;
#else
    case ID_D68: pin = 68; break;
#endif
#ifdef D69
    case ID_D69: pin = D69; break;
#else
    case ID_D69: pin = 69; break;
#endif
#ifdef A0
    case ID_A0: pin = A0; break;
#elif defined(ESP8266)
    case ID_A0: pin = A0; break;
#elif defined(ARDUINO_ARCH_AVR) || defined(ARDUINO_ARCH_SAM) || defined(ARDUINO_ARCH_SAMD)
    case ID_A0: pin = A0; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_A0: pin = A0; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A0: pin = A0; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A0: pin = A0; break;
#endif
#ifdef A1
    case ID_A1: pin = A1; break;
#elif defined(ARDUINO_ARCH_AVR) || defined(ARDUINO_ARCH_SAM) || defined(ARDUINO_ARCH_SAMD)
    case ID_A1: pin = A1; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_A1: pin = A1; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A1: pin = A1; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A1: pin = A1; break;
#endif
#ifdef A2
    case ID_A2: pin = A2; break;
#elif defined(ARDUINO_ARCH_AVR) || defined(ARDUINO_ARCH_SAM) || defined(ARDUINO_ARCH_SAMD)
    case ID_A2: pin = A2; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_A2: pin = A2; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A2: pin = A2; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A2: pin = A2; break;
#endif
#ifdef A3
    case ID_A3: pin = A3; break;
#elif defined(ARDUINO_ARCH_AVR) || defined(ARDUINO_ARCH_SAM) || defined(ARDUINO_ARCH_SAMD)
    case ID_A3: pin = A3; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_A3: pin = A3; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A3: pin = A3; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A3: pin = A3; break;
#endif
#ifdef A4
    case ID_A4: pin = A4; break;
#elif defined(ARDUINO_ARCH_AVR) || defined(ARDUINO_ARCH_SAM) || defined(ARDUINO_ARCH_SAMD)
    case ID_A4: pin = A4; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_A4: pin = A4; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A4: pin = A4; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A4: pin = A4; break;
#endif
#ifdef A5
    case ID_A5: pin = A5; break;
#elif defined(ARDUINO_ARCH_AVR) || defined(ARDUINO_ARCH_SAM) || defined(ARDUINO_ARCH_SAMD)
    case ID_A5: pin = A5; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_A5: pin = A5; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A5: pin = A5; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A5: pin = A5; break;
#endif
#ifdef A6
    case ID_A6: pin = A6; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_A6: pin = A6; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A6: pin = A6; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A6: pin = A6; break;
#endif
#ifdef A7
    case ID_A7: pin = A7; break;
#elif defined(BOARD_HAS_PIN_REMAP)
    case ID_A7: pin = A7; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A7: pin = A7; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A7: pin = A7; break;
#endif
#ifdef A8
    case ID_A8: pin = A8; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A8: pin = A8; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A8: pin = A8; break;
#endif
#ifdef A9
    case ID_A9: pin = A9; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A9: pin = A9; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A9: pin = A9; break;
#endif
#ifdef A10
    case ID_A10: pin = A10; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A10: pin = A10; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A10: pin = A10; break;
#endif
#ifdef A11
    case ID_A11: pin = A11; break;
#elif defined(ARDUINO_SAM_DUE)
    case ID_A11: pin = A11; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A11: pin = A11; break;
#endif
#ifdef A12
    case ID_A12: pin = A12; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A12: pin = A12; break;
#endif
#ifdef A13
    case ID_A13: pin = A13; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A13: pin = A13; break;
#endif
#ifdef A14
    case ID_A14: pin = A14; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A14: pin = A14; break;
#endif
#ifdef A15
    case ID_A15: pin = A15; break;
#elif defined(ARDUINO_AVR_MEGA2560)
    case ID_A15: pin = A15; break;
#endif
        default: break;
        }
    }
    if (pin < 0 || max_pin < pin) {
        return -1;
    }
    return pin;
}

#endif /* ArdestanPin_h */
