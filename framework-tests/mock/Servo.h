// Minimal Servo library stand-in for syntax-checking arobj_servo.cpp,
// with call capture for the object tests (mock_arduino.cpp defines
// g_mock_servo; mock_reset() clears it).
#ifndef MOCK_SERVO_H
#define MOCK_SERVO_H
struct MockServoState {
    int attach_calls;
    int last_attach_pin;
    int last_attach_min;
    int last_attach_max;
    int detach_calls;
    int write_calls;
    int last_write;
    int read_value;
};
extern MockServoState g_mock_servo;
class Servo {
public:
    Servo() : attached_(false) {}
    void attach(int pin) { attach(pin, 544, 2400); }
    void attach(int pin, int min_us, int max_us) {
        g_mock_servo.attach_calls++;
        g_mock_servo.last_attach_pin = pin;
        g_mock_servo.last_attach_min = min_us;
        g_mock_servo.last_attach_max = max_us;
        attached_ = true;
    }
    void detach() { g_mock_servo.detach_calls++; attached_ = false; }
    void write(int value) {
        g_mock_servo.write_calls++;
        g_mock_servo.last_write = value;
    }
    void writeMicroseconds(int) {}
    int read() { return g_mock_servo.read_value; }
    bool attached() { return attached_; }
private:
    bool attached_;
};
#endif
