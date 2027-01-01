import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:test/test.dart';

/// The 17 per-tutorial example projects under `assets/examples/`
/// (File > Examples), in menu order. Each directory holds a
/// same-named `.arp` and a single same-named `.ard` patch whose
/// PDF button embeds the circuit diagram.
const List<String> exampleDirs = <String>[
  '01_hello_serial',
  '02_led_on',
  '03_led_blink',
  '04_button_led',
  '05_button_toggle_debounce',
  '06_hold_to_blink_spigot',
  '07_potentiometer_serial',
  '08_pot_led_pwm',
  '09_light_sensor_threshold',
  '10_hysteresis',
  '11_servo_pot',
  '12_servo_sweep',
  '13_tone_melody',
  '14_random_blink',
  '15_three_leds_gate',
  '16_serial_control_led',
  '17_stepper_uln2003',
];

void main() {
  test('17 bundled tutorial examples, one patch + circuit PDF each', () async {
    for (final name in exampleDirs) {
      final dir = Directory('assets/examples/$name');
      expect(await dir.exists(), isTrue, reason: name);
      final project = await ArProject.load('${dir.path}/$name.arp');
      final patches = await project.listPatches();
      expect(patches, hasLength(1), reason: name);
      expect(patches.single, endsWith('$name.ard'), reason: name);
      final program = await ArProgram.loadFile(patches.single);
      expect(program.instances, isNotEmpty, reason: name);
      final pdfButtons = program.buttons.where((b) => b.isPdf).toList();
      expect(pdfButtons, hasLength(1), reason: name);
      expect(
        pdfButtons.single.label,
        'Show circuit diagram (PDF)',
        reason: name,
      );
      expect(
        program.attachmentData[pdfButtons.single.data]?.mime,
        'application/pdf',
        reason: name,
      );
      expect(
        program.attachmentData[pdfButtons.single.data]?.base64,
        isNotEmpty,
        reason: name,
      );
    }
  });

  test('read-only example project refuses to save', () async {
    final tmp = await Directory.systemTemp.createTemp('ardestan-example-');
    addTearDown(() => tmp.delete(recursive: true));
    final project = ArProject(dir: tmp, readOnly: true);
    await expectLater(project.save(), throwsA(isA<ArdestanException>()));
    expect(await tmp.list().isEmpty, isTrue);
  });
}
