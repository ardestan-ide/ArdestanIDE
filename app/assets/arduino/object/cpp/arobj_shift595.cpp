//
// arobj_shift595.cpp
//
// AI-generated built-in object for Ardestan (2027-01-01).
// shift595 dataPin latchPin clockPin: an integer 0-255 sets the
// eight 74HC595 outputs (bit 7 is shifted first, as Arduino
// MSBFIRST bit order). Values are clamped to 0-255.
//
#include <stdint.h>
#include <Arduino.h>
#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "ArdestanPin.h"
#include "arobj_shift595.hpp"

void init_func_shift595(ARObject* self, void* __fields__, uint_fast8_t argc, ARMessageType* argt, ARValue* argv)
{
    ARObjShift595* fields = (ARObjShift595*)__fields__;
    fields->data_pin = fields->latch_pin = fields->clock_pin = -1;
    if (argc < 3) return;
    int32_t pins[3];
    for (int i = 0; i < 3; i++) {
        pins[i] = ardestan_pin_argument(argt[i], argv[i], 127);
        if (pins[i] < 0) return;
    }
    fields->data_pin = (int8_t)pins[0];
    fields->latch_pin = (int8_t)pins[1];
    fields->clock_pin = (int8_t)pins[2];
    pinMode(fields->data_pin, OUTPUT);
    pinMode(fields->latch_pin, OUTPUT);
    pinMode(fields->clock_pin, OUTPUT);
    digitalWrite(fields->latch_pin, LOW);
    digitalWrite(fields->clock_pin, LOW);
    digitalWrite(fields->data_pin, LOW);
}

void trigger_func_shift595(ARObject* self, int32_t inlet_no, void* __fields__)
{
    ARObjShift595* fields = (ARObjShift595*)__fields__;
    if (fields->data_pin < 0 || fields->latch_pin < 0 || fields->clock_pin < 0) return;
    ARMessageType type = self->getInputType(0);
    if (type != ARMessageType::INT && type != ARMessageType::FLOAT) return;
    int32_t value = self->getInputInt(0);
    if (value < 0) value = 0;
    if (value > 255) value = 255;
    digitalWrite(fields->latch_pin, LOW);
    for (int bit = 7; bit >= 0; bit--) {
        digitalWrite(fields->data_pin, (value >> bit) & 1);
        digitalWrite(fields->clock_pin, HIGH);
        digitalWrite(fields->clock_pin, LOW);
    }
    digitalWrite(fields->latch_pin, HIGH);
}
