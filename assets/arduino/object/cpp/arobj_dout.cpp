//
//  arobj_dout.cpp
//  Ardestan
//
//  Created by Hiroki Nishino on 2018/12/14.
//  Copyright © 2018 Hiroki Nishino. All rights reserved.
//

#include <stdio.h>
#include <stdint.h>

#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "ArdestanPin.h"
#include "arobj_dout.h"

//----------------------------------------------------------------------------
// implementation
//----------------------------------------------------------------------------

void init_func_dout (ARObject*       self        ,
                     void*           __fields__  ,
                     uint_fast8_t    argc        ,
                     ARMessageType*  argt          ,
                     ARValue*        argv        )
{
	ARObjDout* fields = (ARObjDout*)__fields__;

    ARValue v;
    v.i = -1;

    if (argc > 0){
        v.i = ardestan_pin_argument(argt[0], argv[0], 127);
        if (v.i >= 0){
            pinMode(v.i, OUTPUT);
        }
	}

    fields->pin_no = (int8_t)v.i;

    return;
}


void trigger_func_dout  (ARObject* self        ,
                         int32_t   inlet_no    ,
                         void*     __fields__  )
{
	ARObjDout* fields = (ARObjDout*)__fields__;

    ARSymID s;

    //get the pin no.
    int32_t pin_no = fields->pin_no;
    if (pin_no < 0 || 127 < pin_no){
        return;
    }
    

    //set pin high/low (or init the pin, if init is requested).
    ARMessageType t0 = self->getInputType(0);
    switch (t0)
    {
        case ARMessageType::FLOAT:
        case ARMessageType::INT:
            digitalWrite(pin_no,
                         self->getInputFloat(0) == 0 ? 0 : 1);
            break;
            
        case ARMessageType::SYM_ID:
            s = self->getInputSymbol(0);
            if (s == ID_HIGH){
                digitalWrite(pin_no, 1);
            }
            else if (s == ID_LOW){
                digitalWrite(pin_no, 0);
            }
            break;

        default:
            break;
    }
    
    return;
}
