//
//  arobj_bop.cpp
//  Ardestan
//
//  Created by Hiroki Nishino on 2019/03/15.
//  Copyright © 2019 Hiroki Nishino. All rights reserved.
//

#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <math.h>

#include "ArdestanIDs.h"
#include "Ardestan.h"

#include "arobj_bop.h"



//----------------------------------------------------------------------------
// implementation
//----------------------------------------------------------------------------

void init_func_bop   (ARObject*       self        ,
                      void*           __fields__  ,
                      uint_fast8_t    argc        ,
                      ARMessageType*  argt        ,
                      ARValue*        argv        )
{
    ARObjBop* fields = (ARObjBop*)__fields__;

    fields->bop = BINOP_ID_EQ;

    if (argc >= 1 && argt[0] == ARMessageType::INT){
        //the generator rewrites operator objects (+, ==, ...) to
        //bop with the operator id prepended as an int argument.
        if (BINOP_ID_EQ <= argv[0].i && argv[0].i <= BINOP_ID_MOD){
            fields->bop = (int8_t)(argv[0].i);
        }
    }
    else if (argc >= 1 && argt[0] == ARMessageType::SYM_ID){
        //a directly written bop takes a symbol argument, as the
        //class database declares (argTypes "s"): bop add 5, etc.
        switch(argv[0].sym_id){
            case ID_EQ:   fields->bop = BINOP_ID_EQ;   break;
            case ID_NEQ:  fields->bop = BINOP_ID_NEQ;  break;
            case ID_LT:   fields->bop = BINOP_ID_LT;   break;
            case ID_LTEQ: fields->bop = BINOP_ID_LTEQ; break;
            case ID_GT:   fields->bop = BINOP_ID_GT;   break;
            case ID_GTEQ: fields->bop = BINOP_ID_GTEQ; break;
            case ID_LAND: fields->bop = BINOP_ID_LAND; break;
            case ID_LOR:  fields->bop = BINOP_ID_LOR;  break;
            case ID_ADD:  fields->bop = BINOP_ID_ADD;  break;
            case ID_SUB:  fields->bop = BINOP_ID_SUB;  break;
            case ID_MUL:  fields->bop = BINOP_ID_MUL;  break;
            case ID_DIV:  fields->bop = BINOP_ID_DIV;  break;
            case ID_MOD:  fields->bop = BINOP_ID_MOD;  break;
            default:      break;
        }
    }
    

    
    if (argc < 2 || (argt[1] != ARMessageType::INT && argt[1] != ARMessageType::FLOAT)){
        ARValue v;
        v.i = 0;
        self->setInletValue(1, ARMessageType::INT, v);
        return;
    }
    
    self->setInletValue(1, argt[1], argv[1]);
    
    return;
}

void trigger_func_bop_int_int(ARObject*    self          ,
                              void*        __fields__    ,
                              int32_t      lhs           ,
                              int32_t      rhs           )
{
    ARObjBop* fields = (ARObjBop*)__fields__;
    
    
    ARValue v;
    switch(fields->bop){
        case BINOP_ID_EQ:
            v.i = (lhs == rhs ? 1 : 0);
            break;
        case BINOP_ID_NEQ:
            v.i = (lhs != rhs ? 1 : 0);
            break;
        case BINOP_ID_LT:
            v.i = (lhs < rhs ? 1 : 0);
            break;
        case BINOP_ID_LTEQ:
            v.i = (lhs <= rhs ? 1 : 0);
            break;
        case BINOP_ID_GT:
            v.i = (lhs > rhs ? 1 : 0);
            break;
        case BINOP_ID_GTEQ:
            v.i = (lhs >= rhs ? 1 : 0);
            break;
        case BINOP_ID_LAND:
            v.i = (lhs && rhs ? 1 : 0);
            break;
        case BINOP_ID_LOR:
            v.i = (lhs || rhs ? 1 : 0);
            break;
            
        //arithmetic wraps modulo 2^32 (computed unsigned, so
        //overflow is defined instead of signed-overflow UB).
        case BINOP_ID_ADD:
            v.i = (int32_t)((uint32_t)lhs + (uint32_t)rhs);
            break;
        case BINOP_ID_SUB:
            v.i = (int32_t)((uint32_t)lhs - (uint32_t)rhs);
            break;
        case BINOP_ID_MUL:
            v.i = (int32_t)((uint32_t)lhs * (uint32_t)rhs);
            break;

        case BINOP_ID_DIV:
            if (rhs == 0){
                return;
            }
            //INT32_MIN / -1 overflows int32 (and traps on some
            //CPUs); wrap to INT32_MIN like the other operators.
            v.i = (lhs == INT32_MIN && rhs == -1)
                      ? INT32_MIN : lhs / rhs;
            break;

        case BINOP_ID_MOD:
            if (rhs == 0){
                return;
            }
            v.i = (lhs == INT32_MIN && rhs == -1)
                      ? 0 : lhs % rhs;
            break;
            
        default:
            return;
    }

    self->output(0, ARMessageType::INT, v);

    return;
}

void trigger_func_bop_float_float(ARObject*    self          ,
                                  void*        __fields__    ,
                                  float        lhs           ,
                                  float        rhs           )
{
    ARObjBop* fields = (ARObjBop*)__fields__;
    

    ARValue v;
    switch(fields->bop){
        case BINOP_ID_EQ:
            v.i = (lhs == rhs ? 1 : 0);
            self->output(0, ARMessageType::INT, v);
            return;
        case BINOP_ID_NEQ:
            v.i = (lhs != rhs ? 1 : 0);
            self->output(0, ARMessageType::INT, v);
            return;
        case BINOP_ID_LT:
            v.i = (lhs < rhs ? 1 : 0);
            self->output(0, ARMessageType::INT, v);
            return;
        case BINOP_ID_LTEQ:
            v.i = (lhs <= rhs ? 1 : 0);
            self->output(0, ARMessageType::INT, v);
            return;
        case BINOP_ID_GT:
            v.i = (lhs > rhs ? 1 : 0);
            self->output(0, ARMessageType::INT, v);
            return;
        case BINOP_ID_GTEQ:
            v.i = (lhs >= rhs ? 1 : 0);
            self->output(0, ARMessageType::INT, v);
            return;
        case BINOP_ID_LAND:
            v.i = (lhs && rhs ? 1 : 0);
            self->output(0, ARMessageType::INT, v);
            return;
        case BINOP_ID_LOR:
            v.i = (lhs || rhs ? 1 : 0);
            self->output(0, ARMessageType::INT, v);
            return;

        case BINOP_ID_ADD:
            v.f = lhs + rhs;
            break;
            
        case BINOP_ID_SUB:
            v.f = lhs - rhs;
            break;
        case BINOP_ID_MUL:
            v.f = lhs * rhs;
            break;
            
        case BINOP_ID_DIV:
            if (rhs == 0){
                return;
            }
            v.f =  lhs / rhs;
            break;
            
        case BINOP_ID_MOD:
            if (rhs == 0){
                return;
            }
            v.f =  fmodf(lhs, rhs);
            break;
            
        default:
        	return;
    }
    
    self->output(0, ARMessageType::FLOAT, v);
    
    return;
}

void trigger_func_bop    (ARObject*    self        ,
                          int32_t       inlet_no   ,
                          void*        __fields__  )
{
    ARMessageType   t0 = self->getInputType(0);
    ARMessageType   t1 = self->getInputType(1) ;

    if (t0 == ARMessageType::INT){
        if (t1 == ARMessageType::INT){
            trigger_func_bop_int_int(self, __fields__, self->getInputInt(0), self->getInputInt(1));
        }
        else if (t1 == ARMessageType::FLOAT){
            trigger_func_bop_float_float(self, __fields__, self->getInputInt(0), self->getInputFloat(1));
        }
    }
    else if (t0 == ARMessageType::FLOAT){
        if (t1 == ARMessageType::INT){
            trigger_func_bop_float_float(self, __fields__, self->getInputFloat(0), self->getInputInt(1));
        }
        else if (t1 == ARMessageType::FLOAT){
            trigger_func_bop_float_float(self, __fields__, self->getInputFloat(0), self->getInputFloat(1));}
    }
    
    return;
}
