//
// arobj_range_counter.hpp
//
// AI-generated built-in object for Ardestan (2027-01-01).
// A Max style counter with a minimum/maximum range: a bang
// outputs the current value and then advances it by the step,
// wrapping around at the ends of the range. The right outlet
// bangs when the count wraps (carry).
//

#ifndef __arobj_range_counter_h__
#define __arobj_range_counter_h__

typedef struct {
	int32_t value;
	int32_t step;
	uint8_t pending_carry;
} ARObjRangeCounter;

void init_func_range_counter(ARObject* self, void* __fields__, uint_fast8_t argc, ARMessageType* argt, ARValue* argv);
void trigger_func_range_counter(ARObject* self, int32_t inlet_no, void* __fields__);
#endif
