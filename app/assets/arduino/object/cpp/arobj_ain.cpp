//
//  arobj_ain.cpp
//  Ardestan
//
//  Created by Hiroki Nishino on 2019/03/15.
//  Copyright © 2019 Hiroki Nishino. All rights reserved.
//

#include <stdio.h>
#include <stdint.h>

#include "ArdestanIDs.h"
#include "Ardestan.h"
#include "ArdestanPin.h"
#include "arobj_ain.h"

//----------------------------------------------------------------------------
// implementation
//----------------------------------------------------------------------------

void init_func_ain (ARObject*       self        ,
                    void*           __fields__  ,
                    uint_fast8_t    argc        ,
                    ARMessageType*  argt        ,
                    ARValue*        argv        )
{
	ARObjAin* fields = (ARObjAin*)__fields__;
	fields->pin_no = -127;

	if (argc < 1){
		return;
	}
	//integer, D-name (D13) or A-name (A1); see ArdestanPin.h.
	fields->pin_no = (int8_t)ardestan_pin_argument(argt[0], argv[0], 127);

    return;
}


void trigger_func_ain  (ARObject* self        ,
                        int32_t   inlet_no    ,
                        void*     __fields__  )
{
    //any message at inlet #0 triggers a read, as with din.

    //if the pin no is invalid, just return.
	ARObjAin* fields = (ARObjAin*)__fields__;
	if (fields->pin_no < 0){
		return;
	}

    //now, just read the analog input and send it out.
    int32_t v = analogRead(fields->pin_no);
    self->outputInt(0, v);
    
    return;
}

