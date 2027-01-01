// Stand-in for the generated ArdestanIDs.h, shaped exactly like the
// generator output (ID_INVALID_SYMBOL=-1, ID_BANG=0, then sorted ids;
// the framework symbols ID_LOADBANG/ID_POLL/ID_TIMER_CALLBACK are
// always emitted). Extra ids are for the tests' own messages.
#ifndef __ARDESTAN_SYM_IDS__
#define __ARDESTAN_SYM_IDS__

enum ARSymID: int32_t
{
    ID_INVALID_SYMBOL=-1,
    ID_BANG=0,
    ID_ALPHA,
    ID_BETA,
    ID_HIGH,
    ID_LOADBANG,
    ID_LOW,
    ID_POLL,
    ID_A,
    ID_A0,
    ID_A1,
    ID_A2,
    ID_A3,
    ID_A4,
    ID_A5,
    ID_ADD,
    ID_ANYTHING,
    ID_ATTACHED,
    ID_B,
    ID_DETACH,
    ID_DIV,
    ID_EQ,
    ID_F,
    ID_FLOAT,
    ID_GT,
    ID_GTEQ,
    ID_I,
    ID_INPUT,
    ID_INPUT_PULLUP,
    ID_INT,
    ID_INTEGER,
    ID_LAND,
    ID_LEFT,
    ID_LOR,
    ID_LT,
    ID_LTEQ,
    ID_MOD,
    ID_MUL,
    ID_NEQ,
    ID_OUTPUT,
    ID_READ,
    ID_RESET,
    ID_RIGHT,
    ID_S,
    ID_START,
    ID_STOP,
    ID_STRING,
    ID_SUB,
    ID_SYMBOL,
    ID_TIMER_CALLBACK,
};

#define MAX_ARSYMID ARSymID::ID_TIMER_CALLBACK

#endif
