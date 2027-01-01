//
// arobj_counter.hpp
//
// AI-generated built-in object for Ardestan (2027-01-01).
// A simple Pure Data style counter: a bang outputs the current
// value and then advances it by the step (default 1).
//

#ifndef __arobj_counter_h__
#define __arobj_counter_h__

typedef struct {
	int32_t value;
} ARObjCounter;

void init_func_counter(ARObject* self, void* __fields__, uint_fast8_t argc, ARMessageType* argt, ARValue* argv);
void trigger_func_counter(ARObject* self, int32_t inlet_no, void* __fields__);
#endif
