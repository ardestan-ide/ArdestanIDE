//
// arobj_range_counter.cpp
//
// AI-generated built-in object for Ardestan (2027-01-01).
// range_counter [max | min max [step]]: a bang in the left inlet
// outputs the current value and then adds the step (default 1, may
// be negative; 0 holds the value), wrapping around inside
// [min, max] (default 0-255, so range_counter 7 counts 0..7).
// Counting starts at min, or at max when the step is negative.
// When the count wraps, the right outlet bangs (carry) together
// with the wrapped value on the next bang. An integer or float in
// the left inlet sets the current value, clamped to the range,
// without output. The middle and right inlets set min and max
// without output; if min > max the two are swapped.
//
#include <stdint.h>
#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "arobj_range_counter.hpp"

void init_func_range_counter(ARObject* self, void* __fields__, uint_fast8_t argc, ARMessageType* argt, ARValue* argv)
{
    ARObjRangeCounter* fields = (ARObjRangeCounter*)__fields__;
    int32_t min_value = 0;
    int32_t max_value = 255;
    fields->step = 1;
    if (argc == 1 && argt[0] == ARMessageType::INT) {
        max_value = argv[0].i;
    }
    if (argc >= 2) {
        if (argt[0] == ARMessageType::INT) min_value = argv[0].i;
        if (argt[1] == ARMessageType::INT) max_value = argv[1].i;
    }
    if (argc >= 3 && argt[2] == ARMessageType::INT) {
        fields->step = argv[2].i;
    }
    if (min_value > max_value) {
        int32_t tmp = min_value;
        min_value = max_value;
        max_value = tmp;
    }
    fields->value = (fields->step < 0) ? max_value : min_value;
    fields->pending_carry = 0;
    ARValue v;
    v.i = min_value;
    self->setInletValue(1, ARMessageType::INT, v);
    v.i = max_value;
    self->setInletValue(2, ARMessageType::INT, v);
}

void trigger_func_range_counter(ARObject* self, int32_t inlet_no, void* __fields__)
{
    if (inlet_no != 0) return; // middle/right inlets only store min/max
    ARObjRangeCounter* fields = (ARObjRangeCounter*)__fields__;
    int32_t min_value = self->getInputInt(1);
    int32_t max_value = self->getInputInt(2);
    if (min_value > max_value) {
        int32_t tmp = min_value;
        min_value = max_value;
        max_value = tmp;
    }
    if (fields->value < min_value) fields->value = min_value;
    if (fields->value > max_value) fields->value = max_value;

    ARMessageType type = self->getInputType(0);
    if (type == ARMessageType::INT || type == ARMessageType::FLOAT) {
        int32_t v = self->getInputInt(0); // set, clamped, no output
        if (v < min_value) v = min_value;
        if (v > max_value) v = max_value;
        fields->value = v;
        fields->pending_carry = 0;
        return;
    }
    if (type != ARMessageType::SYM_ID || self->getInputSymbol(0) != ID_BANG) {
        return;
    }
    if (fields->pending_carry) {
        self->outputSymbol(1, ID_BANG); // carry, right outlet first
        fields->pending_carry = 0;
    }
    self->outputInt(0, fields->value);
    if (fields->step == 0) return;
    int64_t span = (int64_t)max_value - (int64_t)min_value + 1;
    int64_t rel = (int64_t)fields->value - (int64_t)min_value + fields->step;
    fields->pending_carry = (rel < 0 || rel >= span) ? 1 : 0;
    rel %= span;
    if (rel < 0) rel += span;
    fields->value = (int32_t)((int64_t)min_value + rel);
}
