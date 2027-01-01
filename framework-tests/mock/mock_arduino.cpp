#include "mock_arduino.h"
#include "Servo.h"
#include <stdio.h>
#include <string.h>

MockState g_mock;
MockSerial Serial;
MockServoState g_mock_servo;

void mock_reset(void)
{
    memset(&g_mock, 0, sizeof(g_mock));
    memset(&g_mock_servo, 0, sizeof(g_mock_servo));
    g_mock.last_serial_float_digits = -1;
}

void mock_serial_feed(const void* data, int len)
{
    const unsigned char* p = (const unsigned char*)data;
    for (int i = 0; i < len; i++) {
        if (g_mock.serial_input_len <
            (int)sizeof(g_mock.serial_input)) {
            g_mock.serial_input[g_mock.serial_input_len++] = p[i];
        }
    }
}

static void serial_capture(const char* s)
{
    if (s == NULL) {
        s = "(null)";
    }
    size_t n = strlen(s);
    size_t room = sizeof(g_mock.serial_output) - 1 -
                  (size_t)g_mock.serial_output_len;
    if (n > room) {
        n = room;
    }
    memcpy(g_mock.serial_output + g_mock.serial_output_len, s, n);
    g_mock.serial_output_len += (int)n;
    g_mock.serial_output[g_mock.serial_output_len] = '\0';
}

extern "C" unsigned long millis(void)
{
    return g_mock.millis_value;
}

extern "C" void delay(unsigned long ms)
{
    g_mock.delay_calls++;
    g_mock.last_delay_ms = ms;
    if (g_mock.delay_throw_after > 0 &&
        g_mock.delay_calls >= g_mock.delay_throw_after) {
        throw MockPanicEscape();
    }
}

extern "C" void pinMode(int pin, int mode)
{
    g_mock.pin_mode_calls++;
    g_mock.last_pin_mode_pin = pin;
    g_mock.last_pin_mode_mode = mode;
}

extern "C" void digitalWrite(int pin, int value)
{
    if (g_mock.digital_write_calls < 16) {
        g_mock.digital_write_pins[g_mock.digital_write_calls] = pin;
        g_mock.digital_write_values[g_mock.digital_write_calls] = value;
    }
    g_mock.digital_write_calls++;
}

void MockSerial::begin(unsigned long baud)
{
    g_mock.serial_begin_calls++;
    g_mock.last_serial_baud = baud;
}

void MockSerial::end(void)
{
    g_mock.serial_end_calls++;
}

void MockSerial::println(const char* message)
{
    g_mock.serial_println_calls++;
    strncpy(g_mock.last_serial_message, message ? message : "",
            sizeof(g_mock.last_serial_message) - 1);
    g_mock.last_serial_message[sizeof(g_mock.last_serial_message) - 1] = '\0';
    serial_capture(message);
    serial_capture("\n");
}

void MockSerial::print(const char* message)
{
    // Preserve the historical behaviour (print counted as a println
    // for last_serial_message) while also capturing the output.
    g_mock.serial_println_calls++;
    strncpy(g_mock.last_serial_message, message ? message : "",
            sizeof(g_mock.last_serial_message) - 1);
    g_mock.last_serial_message[sizeof(g_mock.last_serial_message) - 1] = '\0';
    serial_capture(message);
}

extern "C" int digitalRead(int pin)
{
    g_mock.digital_read_calls++;
    g_mock.last_digital_read_pin = pin;
    return g_mock.digital_read_value;
}

extern "C" int analogRead(int pin)
{
    g_mock.last_analog_read_pin = pin;
    return g_mock.analog_read_value;
}

extern "C" void analogWrite(int pin, int value)
{
    if (g_mock.analog_write_calls < 16){
        g_mock.analog_write_pins[g_mock.analog_write_calls] = pin;
        g_mock.analog_write_values[g_mock.analog_write_calls] = value;
    }
    g_mock.analog_write_calls++;
    g_mock.last_analog_write_pin = pin;
    g_mock.last_analog_write_value = value;
}

void tone(int pin, unsigned int frequency)
{
    tone(pin, frequency, 0);
}

void tone(int pin, unsigned int frequency, unsigned long duration)
{
    g_mock.tone_calls++;
    g_mock.last_tone_pin = pin;
    g_mock.last_tone_freq = frequency;
    g_mock.last_tone_duration = duration;
}

extern "C" void noTone(int pin)
{
    g_mock.no_tone_calls++;
    g_mock.last_no_tone_pin = pin;
}

static void print_long(long value, bool newline)
{
    char buf[32];
    snprintf(buf, sizeof(buf), "%ld%s", value, newline ? "\n" : "");
    serial_capture(buf);
}

static void print_double(double value, int digits, bool newline)
{
    g_mock.last_serial_float_digits = digits;
    char buf[64];
    snprintf(buf, sizeof(buf), "%.*f%s", digits, value,
             newline ? "\n" : "");
    serial_capture(buf);
}

void MockSerial::println(int value) { print_long(value, true); }
void MockSerial::println(long value) { print_long(value, true); }
void MockSerial::println(unsigned long value)
{
    print_long((long)value, true);
}
void MockSerial::println(double value) { print_double(value, 2, true); }
void MockSerial::println(double value, int digits)
{
    print_double(value, digits, true);
}
void MockSerial::println(void) { serial_capture("\n"); }
void MockSerial::print(int value) { print_long(value, false); }
void MockSerial::print(long value) { print_long(value, false); }
void MockSerial::print(unsigned long value)
{
    print_long((long)value, false);
}
void MockSerial::print(double value) { print_double(value, 2, false); }
void MockSerial::print(double value, int digits)
{
    print_double(value, digits, false);
}

int MockSerial::available(void)
{
    return g_mock.serial_input_len - g_mock.serial_input_pos;
}

int MockSerial::read(void)
{
    if (g_mock.serial_input_pos >= g_mock.serial_input_len) {
        return -1;
    }
    return g_mock.serial_input[g_mock.serial_input_pos++];
}

size_t MockSerial::write(uint8_t value)
{
    char buf[2] = { (char)value, '\0' };
    serial_capture(buf);
    return 1;
}

size_t MockSerial::write(const char* s)
{
    serial_capture(s);
    return s ? strlen(s) : 0;
}

extern "C" long map(long x, long a, long b, long c, long d) {
    return (x - a) * (d - c) / (b - a) + c;
}
