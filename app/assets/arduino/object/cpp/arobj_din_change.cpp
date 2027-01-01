//
//  arobj_din_change.cpp
//  Ardestan
//
//  Created by Hiroki Nishino on 2019/03/25.
//  Copyright © 2019 Hiroki Nishino. All rights reserved.
//



#include <stdio.h>
#include <stdint.h>

#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "ArdestanPin.h"
#include "arobj_din_change.h"

//----------------------------------------------------------------------------
// implementation
//----------------------------------------------------------------------------

void init_func_din_change (ARObject*       self        ,
                            void*           __fields__  ,
                            uint_fast8_t    argc        ,
                            ARMessageType*  argt        ,
                            ARValue*        argv        )
{
    ARObjDinChange* fields = (ARObjDinChange*)__fields__;
    
    ARValue v;
    v.i = -1;
    if (argc > 0){
        v.i = ardestan_pin_argument(argt[0], argv[0], 255);
        if (v.i >= 0){
            pinMode(v.i, INPUT_PULLUP);
            fields->prev_value = digitalRead(v.i) != 0 ? 1 : 0;
        }
    }
    
    fields->pin_no = v.i;
    if (v.i < 0){
        fields->prev_value = 0;
    }

    return;
}


void trigger_func_din_change  (ARObject* self        ,
                               int32_t   inlet_no    ,
                               void*     __fields__  )
{
    ARObjDinChange* fields = (ARObjDinChange*)__fields__;

    if (fields->pin_no < 0){
        return;
    }
    
    uint8_t v = digitalRead(fields->pin_no) != 0 ? 1 : 0;
    if (v != fields->prev_value){
        fields->prev_value = v;
        self->outputInt(0, v);
    }
    
    return;
}

