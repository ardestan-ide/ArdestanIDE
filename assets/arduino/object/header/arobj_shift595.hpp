//
// arobj_shift595.hpp
//
// AI-generated built-in object for Ardestan (2027-01-01).
// Controls one 74HC595 shift register.
//

#ifndef __arobj_shift595_h__
#define __arobj_shift595_h__

typedef struct {
	int8_t data_pin;
	int8_t latch_pin;
	int8_t clock_pin;
} ARObjShift595;

void init_func_shift595(ARObject* self, void* __fields__, uint_fast8_t argc, ARMessageType* argt, ARValue* argv);
void trigger_func_shift595(ARObject* self, int32_t inlet_no, void* __fields__);
#endif
