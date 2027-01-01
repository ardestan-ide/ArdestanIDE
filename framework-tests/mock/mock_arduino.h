// Host mock of the Arduino core API surface used by Ardestan.cpp.
//
// Force-included (-include) into every translation unit, mirroring how
// the Arduino builder prepends Arduino.h to each .ino file (the
// framework source itself includes neither Arduino.h nor <stdint.h>).
#ifndef MOCK_ARDUINO_H
#define MOCK_ARDUINO_H

#include <stdint.h>
#include <stddef.h>

// Deliberately NOT 13: catches code that hard-codes the Uno LED pin
// instead of using LED_BUILTIN (boards differ).
#define LED_BUILTIN 99
#define HIGH 1
#define LOW 0
#define OUTPUT 1
#define INPUT 0
#define INPUT_PULLUP 2
#define ARDUINO_ARCH_AVR
// AVR-style analog constants: static const, NOT macros.
static const uint8_t A0 = 14;
static const uint8_t A1 = 15;
static const uint8_t A2 = 16;
static const uint8_t A3 = 17;
static const uint8_t A4 = 18;
static const uint8_t A5 = 19;
// Board-style D-name macro that is NOT the GPIO number
// (Nano ESP32 / ESP8266 style): D5 must resolve to 42.
#define D5 42

#ifndef PROGMEM
#define PROGMEM
#endif

#ifdef __cplusplus
extern "C" {
#endif
unsigned long millis(void);
void delay(unsigned long ms);
void pinMode(int pin, int mode);
void digitalWrite(int pin, int value);
int digitalRead(int pin);
int analogRead(int pin);
void analogWrite(int pin, int value);
void noTone(int pin);
long map(long x, long in_min, long in_max, long out_min, long out_max);
#ifdef __cplusplus
}
#endif

#ifdef __cplusplus
void tone(int pin, unsigned int frequency);
void tone(int pin, unsigned int frequency, unsigned long duration);
struct MockSerial {
    void begin(unsigned long baud);
    void end(void);
    void println(const char* message);
    void print(const char* message);
    void println(int value);
    void println(long value);
    void println(unsigned long value);
    void println(double value);
    void println(double value, int digits);
    void println(void);
    void print(int value);
    void print(long value);
    void print(unsigned long value);
    void print(double value);
    void print(double value, int digits);
    int available(void);
    int read(void);
    size_t write(uint8_t value);
    size_t write(const char* s);
};
extern MockSerial Serial;
#endif

// Test-side control / inspection of the mocks (implemented in
// mock_arduino.cpp). Not part of the Arduino API.
struct MockState {
    unsigned long millis_value;
    int delay_calls;
    unsigned long last_delay_ms;
    int delay_throw_after;  // throw MockPanicEscape on the Nth delay(); 0 = never
    int pin_mode_calls;
    int last_pin_mode_pin;
    int last_pin_mode_mode;
    int digital_write_calls;
    int digital_write_pins[16];
    int digital_write_values[16];
    int serial_begin_calls;
    unsigned long last_serial_baud;
    int serial_println_calls;
    char last_serial_message[128];
    // Object-test extensions (2026-12-31): pin/analog/tone capture
    // and a scriptable Serial input queue + output capture.
    int digital_read_value;      // returned by digitalRead()
    int digital_read_calls;
    int last_digital_read_pin;
    int analog_read_value;       // returned by analogRead()
    int last_analog_read_pin;
    int analog_write_calls;
    int last_analog_write_pin;
    int last_analog_write_value;
    int analog_write_pins[16];
    int analog_write_values[16];
    int tone_calls;
    int last_tone_pin;
    unsigned int last_tone_freq;
    unsigned long last_tone_duration;
    int no_tone_calls;
    int last_no_tone_pin;
    int serial_end_calls;
    unsigned char serial_input[512];
    int serial_input_len;
    int serial_input_pos;
    char serial_output[1024];
    int serial_output_len;
    int last_serial_float_digits;  // digits arg of print/println(double,int)
};
void mock_serial_feed(const void* data, int len);
extern MockState g_mock;
void mock_reset(void);

// Thrown by the delay() mock to escape panic()'s infinite loop.
struct MockPanicEscape {};

#endif /* MOCK_ARDUINO_H */
