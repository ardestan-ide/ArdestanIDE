//
// arobj_counter.cpp
//
// AI-generated built-in object for Ardestan (2027-01-01).
// counter [initialValue [step]]: a bang in the left inlet outputs
// the current value and then adds the step (default 1, may be
// negative; 0 holds the value). An integer or float in the left
// inlet sets the current value without output (a reset). The right
// inlet sets the step without output. The value saturates at the
// int32 limits instead of overflowing.
//
#include <stdint.h>
#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "arobj_counter.hpp"

void init_func_counter(ARObject* self, void* __fields__, uint_fast8_t argc, ARMessageType* argt, ARValue* argv)
{
    ARObjCounter* fields = (ARObjCounter*)__fields__;
    fields->value = 0;
    int32_t step = 1;
    if (argc >= 1 && argt[0] == ARMessageType::INT) {
        fields->value = argv[0].i;
    }
    if (argc >= 2 && argt[1] == ARMessageType::INT) {
        step = argv[1].i;
    }
    ARValue v;
    v.i = step;
    self->setInletValue(1, ARMessageType::INT, v);
}

void trigger_func_counter(ARObject* self, int32_t inlet_no, void* __fields__)
{
    if (inlet_no != 0) return; // right inlet only stores the step
    ARObjCounter* fields = (ARObjCounter*)__fields__;
    ARMessageType type = self->getInputType(0);
    if (type == ARMessageType::INT || type == ARMessageType::FLOAT) {
        fields->value = self->getInputInt(0); // set / reset, no output
        return;
    }
    if (type != ARMessageType::SYM_ID || self->getInputSymbol(0) != ID_BANG) {
        return;
    }
    self->outputInt(0, fields->value);
    int64_t next = (int64_t)fields->value + (int64_t)self->getInputInt(1);
    if (next > INT32_MAX) next = INT32_MAX;
    if (next < INT32_MIN) next = INT32_MIN;
    fields->value = (int32_t)next;
}
