//
//  arobj_servo.cpp
//  Ardestan
//
//  Created by Hiroki Nishino on 2019/03/17.
//  Copyright © 2019 Hiroki Nishino. All rights reserved.
//

#include <stdio.h>
#include <stdint.h>
#include <Servo.h>

#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "ArdestanPin.h"

#include "arobj_servo.h"


//----------------------------------------------------------------------------
// implementation
//----------------------------------------------------------------------------

void init_func_servo(ARObject*       self        ,
                     void*           __fields__  ,
                     uint_fast8_t    argc        ,
                     ARMessageType*  argt        ,
                     ARValue*        argv        )
{
    ARObjServo* fields = (ARObjServo*)__fields__;

    //TODO: don't know how to handle memory allocation failure on Arduino.
    fields->servo = NULL;
    fields->servo = new Servo();
    
    int32_t pin_no = (argc < 1) ? -1 :
        ardestan_pin_argument(argt[0], argv[0], 127);
    if (fields->servo == NULL || pin_no < 0){
        return;
    }

    //servo pin [min-pulse-us [max-pulse-us]]; with two arguments
    //the default maximum pulse width is kept.
    if (argc >= 2 && argt[1] == ARMessageType::INT &&
        argv[1].i > 0){
        int32_t max_us = 2400;
        if (argc >= 3 && argt[2] == ARMessageType::INT &&
            argv[2].i > argv[1].i){
            max_us = argv[2].i;
        }
        fields->servo->attach(pin_no, argv[1].i, max_us);
        return;
    }

    fields->servo->attach(pin_no);
    return;
}


void trigger_func_servo (ARObject* self        ,
                         int32_t   inlet_no    ,
                         void*     __fields__  )
{
    ARObjServo* fields = (ARObjServo*)__fields__;
    
    ARMessageType t0 = self->getInputType(0);
    if (t0 == ARMessageType::INT || t0 == ARMessageType::FLOAT){
        if (fields->servo == NULL){
            return;
        }
        fields->servo->write(self->getInputInt(0));
        return;
    }
    
    if (t0 == ARMessageType::SYM_ID){
        if (fields->servo == NULL){
            return;
        }
        ARSymID sym = self->getInputSymbol(0);
        ARValue v;
        switch(sym)
        {
            case ID_READ:
                v.i = fields->servo->read();
                self->output(0, ARMessageType::INT, v);
                break;
                
            case ID_ATTACHED:
                v.i = fields->servo->attached() ? 1 : 0;
                self->output(0, ARMessageType::INT, v);
                break;
                
            case ID_DETACH:
                fields->servo->detach();
                break;

            default:
                break;
        }
    }
    
    return;
}
