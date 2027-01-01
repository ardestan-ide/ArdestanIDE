import 'package:test/test.dart';

import '../lib/src/class_database.dart';
import '../lib/src/generator.dart';
import '../lib/src/model.dart';

/// Pin names (2027-01-01): D0-D69 / A0-A15 as pin arguments of
/// ain, din, din_change, dout, aout, pin_mode, servo, tone and
/// uln2003, resolved at init in ArdestanPin.h (D13 -> pin 13,
/// A1 -> the board core's A1 macro). Numeric arguments and $n
/// parameters keep working; other symbols are rejected.
ArInstance inst(String name, String className,
        {List<String> argValues = const [], int inlets = 1, int outlets = 1}) =>
    ArInstance(
      instanceName: name,
      className: className,
      numOfInlets: inlets,
      numOfOutlets: outlets,
      args: [
        for (final v in argValues) ArArg(ArgType.getArgumentTypeString(v), v),
      ],
      valid: true,
      boxText: [className, ...argValues].join(' '),
    );

void main() {
  late ArClassDatabase classDb;
  late ArduinoSourceCodeGenerator gen;

  setUpAll(() async {
    classDb = await ArClassDatabase.loadDefault();
    gen = ArduinoSourceCodeGenerator(
        classDb: classDb, assetsDir: 'assets/arduino');
  });

  test('pin names accepted in every pin object, others rejected', () {
    final ok = <String, List<String>>{
      'ain': ['A1'],
      'din': ['D2'],
      'din_change': ['d2'],
      'dout': ['D13'],
      'aout': ['D9'],
      'pin_mode': ['D13', 'output'],
      'servo': ['D9'],
      'tone': ['D8'],
      'uln2003': ['D11', 'D10', 'D9', 'D8'],
      'shift595': ['D11', 'D8', 'D12'],
    };
    ok.forEach((cls, args) {
      expect(classDb[cls]!.checkArguments(args), isTrue, reason: '$cls $args');
      expect(classDb[cls]!.checkArguments([r'$1', ...args.skip(1)]), isTrue,
          reason: '$cls \$1');
    });
    // Numeric arguments unchanged, incl. historic out-of-range.
    expect(classDb['dout']!.checkArguments(['13']), isTrue);
    expect(classDb['dout']!.checkArguments(['999']), isTrue);
    expect(classDb['ain']!.checkArguments(['A15']), isTrue);
    expect(classDb['dout']!.checkArguments(['D69']), isTrue);
    for (final bad in ['D70', 'A16', 'foo', 'D', 'D01', 'LED']) {
      expect(classDb['dout']!.checkArguments([bad]), isFalse, reason: bad);
      expect(classDb['dout']!.errorFor([bad]), contains('D0-D69'),
          reason: bad);
    }
    expect(classDb['uln2003']!.checkArguments(['D11', 'D10', 'D9', 'x']),
        isFalse);
    expect(classDb['shift595']!.checkArguments(['D11', 'D8', 'x']), isFalse);
    expect(classDb['pin_mode']!.checkArguments(['D13', 'outpu']), isFalse);
  });

  test('generated sketch carries pin-name symbol ids and ArdestanPin.h',
      () async {
    final sketch = await gen.generate(
      ArProgram(
        instances: [
          inst('loadbang_0', 'loadbang', outlets: 1),
          inst('pin_mode_0', 'pin_mode',
              argValues: ['D13', 'output'], inlets: 2, outlets: 0),
          inst('dout_0', 'dout', argValues: ['D13'], outlets: 0),
          inst('din_0', 'din', argValues: ['D2']),
          inst('ain_0', 'ain', argValues: ['A1']),
        ],
        connections: [
          ArConnection('loadbang_0', 0, 'pin_mode_0', 0),
          ArConnection('loadbang_0', 0, 'dout_0', 0),
          ArConnection('loadbang_0', 0, 'din_0', 0),
          ArConnection('loadbang_0', 0, 'ain_0', 0),
        ],
        comments: const [],
      ),
      sketchName: 'probe',
    );
    expect(sketch.files['probe.ino'], contains('sym_id = ID_D13'));
    expect(sketch.files['probe.ino'], contains('sym_id = ID_D2'));
    expect(sketch.files['probe.ino'], contains('sym_id = ID_A1'));
    expect(sketch.files['ArdestanIDs.h'], contains('ID_D69'));
    expect(sketch.files['ArdestanPin.h'], contains('ardestan_pin_argument'));
    expect(sketch.files['arobj_dout.ino'], contains('ArdestanPin.h'));
  });
}
