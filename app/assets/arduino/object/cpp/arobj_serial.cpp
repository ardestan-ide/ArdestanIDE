
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>

#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "arobj_serial.h"



//----------------------------------------------------------------------------
// implementation
//----------------------------------------------------------------------------

void init_func_serial   (ARObject*       self        ,
                         void*           __fields__  ,
                         uint_fast8_t    argc        ,
                         ARMessageType*  argt        ,
                         ARValue*        argv        )
{

    ARValue v;
    v.i = 9600;

    if (argc >= 1 && argt[0] == ARMessageType::INT && argv[0].i > 0){
        v = argv[0];
    }
    
    self->setInletValue(1, ARMessageType::INT, v);
    Serial.begin(self->getInputInt(1));
    
    return;
}



void trigger_func_serial    (ARObject*  self        ,
                             int32_t    inlet_no    ,
                             void*      __fields__  )
{
    ARMessageType t = self->getInputType(0);

    //received the message.
    if (t == ARMessageType::SYM_ID){
        ARSymID v = self->getInputSymbol(0);
        if (v == ARSymID::ID_STOP){
            Serial.end();
        }
        else if (v == ARSymID::ID_START){
            ARMessageType t1 = self->getInputType(1);
            int32_t baud = self->getInputInt(1);
            if ((t1 == ARMessageType::INT ||
                 t1 == ARMessageType::FLOAT) && baud > 0){
                Serial.begin(baud);
            }
        }
        return;
    }
    
    
    return;
}
