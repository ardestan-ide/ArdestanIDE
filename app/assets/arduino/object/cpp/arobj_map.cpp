//
//  arobj_map.cpp
//  Ardestan
//
//  Created by Hiroki Nishino on 2019/03/24.
//  Copyright © 2019 Hiroki Nishino. All rights reserved.
//


#include <stdio.h>
#include <stdint.h>

#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "arobj_map.h"


//----------------------------------------------------------------------------
// implementation
//----------------------------------------------------------------------------

void init_func_map  (ARObject*       self        ,
                     void*           __fields__  ,
                     uint_fast8_t    argc        ,
                     ARMessageType*  argt        ,
                     ARValue*        argv        )
{
    ARObjMap* fields = (ARObjMap*)__fields__;
    
    fields->from_low    = 0;
    fields->from_high   = 0;
    fields->to_low      = 0;
    fields->to_high     = 0;
    
    if (argc != 4){
        return;
    }
    
    if (argt[0] != ARMessageType::INT || argt[1] != ARMessageType::INT ||
        argt[2] != ARMessageType::INT || argt[3] != ARMessageType::INT ){
        return;
    }
    
    fields->from_low    = argv[0].i;
    fields->from_high   = argv[1].i;
    fields->to_low      = argv[2].i;
    fields->to_high     = argv[3].i;

    return;
}

void trigger_func_map   (ARObject*  self        ,
                         int32_t    inlet_no    ,
                         void*      __fields__  )
{
    ARObjMap* fields = (ARObjMap*)__fields__;

    ARMessageType t = self->getInputType(0);
    if (t != ARMessageType::INT){
        return;
    }
    
    int32_t v0 = self->getInputInt(0);

    ARValue v;
    //Arduino map() divides by (from_high - from_low) in long
    //arithmetic: a degenerate input range divides by zero, and
    //wide ranges overflow 32-bit long on AVR. Compute in 64 bit
    //here and clamp the result to int32.
    int64_t denom = (int64_t)fields->from_high - fields->from_low;
    if (denom == 0){
        v.i = fields->to_low;
    }
    else {
        // (v0 - from_low) * (to_high - to_low) / denom, computed
        // on magnitudes: each factor is at most 2^32-1, so the
        // product fits in uint64 even for full int32 ranges
        // (where the signed 64-bit product would overflow).
        int64_t a = (int64_t)v0 - fields->from_low;
        int64_t b = (int64_t)fields->to_high - fields->to_low;
        int sign = ((a < 0) != (b < 0)) != (denom < 0) ? -1 : 1;
        uint64_t ua = a < 0 ? (uint64_t)-a : (uint64_t)a;
        uint64_t ub = b < 0 ? (uint64_t)-b : (uint64_t)b;
        uint64_t ud = denom < 0 ? (uint64_t)-denom : (uint64_t)denom;
        uint64_t q = ua * ub / ud;
        int64_t r;
        if (q > (uint64_t)INT32_MAX + 1){
            r = sign < 0 ? INT32_MIN : INT32_MAX;
            v.i = (int32_t)r;
        }
        else {
            r = sign * (int64_t)q + fields->to_low;
            if (r > INT32_MAX){
                r = INT32_MAX;
            }
            if (r < INT32_MIN){
                r = INT32_MIN;
            }
            v.i = (int32_t)r;
        }
    }
    
    self->output(0, ARMessageType::INT, v);
    
    return;
}
