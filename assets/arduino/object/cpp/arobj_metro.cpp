//
//  arobj_metro.cpp
//  Ardestan
//
//  Created by Hiroki Nishino on 2018/11/25.
//  Copyright © 2018 Hiroki Nishino. All rights reserved.
//

#include <stdio.h>
#include <stdint.h>
#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "arobj_metro.h"

//----------------------------------------------------------------------------
// implementation
//----------------------------------------------------------------------------

void init_func_metro   (ARObject*           self        ,
                        void*               __fields__  ,
                        uint_fast8_t        argc        ,
                        ARMessageType*      argt        ,
                        ARValue*            argv        )
{	
	ARValue v;
	v.i = 1000;
	
    if (argc >= 1 && argt[0] == ARMessageType::INT && argv[0].i > 0){
		v.i = argv[0].i;
    }
    
    
    self->setInletValue(1, ARMessageType::INT, v);
    return;
}

void trigger_func_metro(ARObject* self        ,
                        int32_t   inlet_no    ,
                        void*     __fields__  )
{
    //--------------------------------------
    ARMessageType   t0 = self->getInputType(0);
    ARValue         v0 = self->getInput(0);
    
    //if the inlet #0 value is a symbol id.
    if (ARMessageType::SYM_ID == t0){
        
        //is this metro active? is it a timer callback event?
        if (ID_TIMER_CALLBACK == v0.sym_id){
            
            //send the bang message out!
            goto activate_metro;
        }
        
        //is it a bang/start or stop message?
        switch(v0.sym_id){
            case ID_BANG:
            case ID_START:
                goto activate_metro;
                
            case ID_STOP:
                goto deactivate_metro;
                
            default:
                break;
        }
        return;
    }
    
    //handle the numeric input 1/0 (a non-zero float also starts)
    if (t0 == ARMessageType::INT || t0 == ARMessageType::FLOAT){
        if (self->getInputFloat(0) != 0){
            goto activate_metro;
        }
        else {
            goto deactivate_metro;
        }
    }
    
    return;
    
    //--------------------------------------
deactivate_metro:
    
    self->stopScheduledTimerCallback();
    
    return;

    //--------------------------------------
activate_metro:
    
    //can we schedule the next? if the period is not valid,
    //just stop this metro.
    ARMessageType   t1 = self->getInputType(1);
    int32_t         v1 = self->getInputInt(1);
    if (!(t1 == ARMessageType::INT || t1 == ARMessageType::FLOAT) || v1 <= 0){
        goto deactivate_metro;
    }
    
    
    //schedule the next event before sending the bang out: if the
    //bang's destination sends 'stop' back to this metro, that stop
    //must win instead of being overwritten by the scheduling below.
    self->scheduleTimerCallback(v1,
                                ARTimerCallbackScheduleMode::OVERWRITE);

    self->outputSymbol(0, ID_BANG);
    return;

}
