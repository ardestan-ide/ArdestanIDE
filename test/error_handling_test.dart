import 'dart:io';

import 'package:ardestan/ardestan.dart';
import 'package:test/test.dart';

/// Error policy tests (ERROR-HANDLING.md): categories and the
/// describeError message format (what happened + path/object +
/// cause + next action) for the main failure kinds, and that the
/// existing exception types still match their historical types.
void main() {
  group('bad JSON patch', () {
    test('loadFile wraps malformed JSON as a file-format error', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_err_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/bad.ard';
      await File(path).writeAsString('{"instances": [oops');

      Object? error;
      try {
        await ArProgram.loadFile(path);
      } catch (e) {
        error = e;
      }
      expect(error, isA<ArdestanException>());
      final e = error! as ArdestanException;
      expect(e.category, ArdestanErrorCategory.fileFormat);
      expect(e.path, path);
      expect(e.cause, isA<FormatException>());

      final text = describeError(e, action: 'Could not open patch');
      expect(text, startsWith('Could not open patch "$path":'));
      expect(text, contains('not valid Ardestan JSON'));
      expect(text, contains('Cause:'));
      expect(text, contains('Next:'));
      // No stack trace in a user-facing message.
      expect(text, isNot(contains('#0')));
    });

    test('valid JSON of the wrong shape is also a file-format error', () async {
      final dir = await Directory.systemTemp.createTemp('ardestan_err_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/list.ard';
      await File(path).writeAsString('[1, 2, 3]');
      await expectLater(
        ArProgram.loadFile(path),
        throwsA(
          isA<ArdestanException>().having(
            (e) => e.category,
            'category',
            ArdestanErrorCategory.fileFormat,
          ),
        ),
      );
    });

    test('the pure parser still throws FormatException', () {
      expect(() => ArProgram.fromJsonString('{oops'), throwsFormatException);
      expect(
        categorizeError(const FormatException('x')),
        ArdestanErrorCategory.fileFormat,
      );
    });
  });

  group('missing file', () {
    test('loadFile wraps a missing patch as a user error', () async {
      const path = '/nonexistent-ardestan-dir/nope.ard';
      Object? error;
      try {
        await ArProgram.loadFile(path);
      } catch (e) {
        error = e;
      }
      expect(error, isA<ArdestanException>());
      final e = error! as ArdestanException;
      expect(e.category, ArdestanErrorCategory.userError);
      expect(e.path, path);
      expect(e.cause, isA<FileSystemException>());

      final text = describeError(e, action: 'Could not open patch');
      expect(text, startsWith('Could not open patch "$path":'));
      expect(text, contains('could not be read'));
      expect(text, contains('Cause:'));
      expect(text, contains('Next: Check that the file exists'));
    });

    test('a missing project file is a user error naming the .arp', () async {
      await expectLater(
        ArProject.load('/nonexistent-ardestan-dir/Nope.arp'),
        throwsA(
          isA<ArdestanException>()
              .having((e) => e.category, 'category',
                  ArdestanErrorCategory.userError)
              .having(
                  (e) => e.path, 'path', '/nonexistent-ardestan-dir/Nope.arp'),
        ),
      );
    });
  });

  group('arduino-cli failure', () {
    test('a missing executable is an external-tool failure', () async {
      final cli = ArduinoCli(executable: '/nonexistent/arduino-cli-xyz');
      Object? error;
      try {
        await cli.listAllBoards();
      } catch (e) {
        error = e;
      }
      expect(error, isA<ArduinoCliException>());
      final e = error! as ArduinoCliException;
      expect(e.category, ArdestanErrorCategory.externalTool);
      expect(categorizeError(e), ArdestanErrorCategory.externalTool);
      expect(e.cause, isA<ProcessException>());
      expect(e.executable, '/nonexistent/arduino-cli-xyz');

      final text = describeError(e);
      expect(text, contains('Could not start arduino-cli'));
      expect(text, contains('"/nonexistent/arduino-cli-xyz"'));
      expect(text, contains('Cause: could not run'));
      expect(text, contains('Next: Is arduino-cli installed'));
      expect(text, isNot(contains('#0')));
    });

    test('a non-zero exit keeps args, exit code and output', () {
      final e = ArduinoCliException(
        'arduino-cli failed',
        args: const ['compile', '--fqbn', 'arduino:avr:uno', 'sketch'],
        exitCode: 1,
        output: 'error: no such board\n',
      );
      expect(e.category, ArdestanErrorCategory.externalTool);
      final text = describeError(e, action: 'Build failed');
      expect(text, startsWith('Build failed: arduino-cli failed.'));
      expect(text, contains('[arduino-cli compile --fqbn arduino:avr:uno'));
      expect(text, contains('(exit code 1)'));
      expect(text, contains('error: no such board'));
      expect(text, contains('Next:'));
    });
  });

  group('invalid object generation', () {
    late ArduinoSourceCodeGenerator gen;

    setUpAll(() async {
      gen = ArduinoSourceCodeGenerator(
        classDb: await ArClassDatabase.loadDefault(),
        assetsDir: 'assets/arduino',
      );
    });

    ArInstance inst(String name, String className,
            {List<String> argValues = const []}) =>
        ArInstance(
          instanceName: name,
          className: className,
          args: [
            for (final v in argValues)
              ArArg(ArgType.getArgumentTypeString(v), v),
          ],
          boxText: [className, ...argValues].join(' '),
        );

    test('unknown connected class: user error, still a StateError', () async {
      final program = ArProgram(
        instances: [
          inst('loadbang_0', 'loadbang'),
          inst('nope_0', 'no_such_class'),
        ],
        connections: [ArConnection('loadbang_0', 0, 'nope_0', 0)],
      );
      Object? error;
      try {
        await gen.generate(program, sketchName: 'bad');
      } catch (e) {
        error = e;
      }
      // Historical type preserved for existing callers/tests.
      expect(error, isA<StateError>());
      expect(error, isA<ArdestanPatchException>());
      expect(categorizeError(error!), ArdestanErrorCategory.userError);

      final text = describeError(error, action: 'Build failed');
      expect(text, startsWith('Build failed "nope_0":'));
      expect(text, contains('Unknown object class "no_such_class"'));
      expect(text, contains('Next: Fix or delete'));
    });

    test(r'a $n parameter in the top patch: user error, still StateError',
        () async {
      final program = ArProgram(
        instances: [
          inst('loadbang_0', 'loadbang'),
          inst('metro_0', 'metro', argValues: [r'$0']),
        ],
        connections: [ArConnection('loadbang_0', 0, 'metro_0', 0)],
      );
      Object? error;
      try {
        await gen.generate(program, sketchName: 'param');
      } catch (e) {
        error = e;
      }
      expect(error, isA<StateError>());
      expect(categorizeError(error!), ArdestanErrorCategory.userError);
      expect(describeError(error), contains('must not contain a parameter'));
      expect(describeError(error), contains('Next:'));
    });

    test('circular subpatch reference is a user error', () {
      ArProgram containing(String className) => ArProgram(
            instances: [inst('${className}_0', className)],
          );
      Object? error;
      try {
        checkCircular(containing('a'), {
          'a': containing('b'),
          'b': containing('a'),
        });
      } catch (e) {
        error = e;
      }
      expect(error, isA<ArPatchCircularReferenceException>());
      expect(categorizeError(error!), ArdestanErrorCategory.userError);
      final text = describeError(error, action: 'Build failed');
      expect(text, contains('circular reference'));
      expect(text, contains('Next: Remove the circular'));
    });
  });

  group('categorizeError / describeError mapping', () {
    test('SDK error types map to policy categories', () {
      expect(categorizeError(const FileSystemException('x')),
          ArdestanErrorCategory.userError);
      expect(
        categorizeError(ProcessException('arduino-cli', const [])),
        ArdestanErrorCategory.externalTool,
      );
      expect(categorizeError(ArgumentError.value('x', 'sketchName')),
          ArdestanErrorCategory.userError);
      expect(categorizeError(StateError('invariant')),
          ArdestanErrorCategory.programmingBug);
      expect(
          categorizeError(TypeError()), ArdestanErrorCategory.programmingBug);
    });

    test('a programming bug message asks for a report, no stack trace', () {
      final text = describeError(StateError('invariant broken'));
      expect(text, startsWith('Invariant broken.'));
      expect(text, contains('Next: This looks like a bug in Ardestan'));
      expect(text, isNot(contains('#0')));
    });

    test('user-input parse failures stay FormatException, category user', () {
      const e = ArdestanUserInputException('Argument #0 has no type.');
      expect(e, isA<FormatException>());
      expect(categorizeError(e), ArdestanErrorCategory.userError);
      expect(describeError(e), contains('Next: Correct the input'));
    });
  });
}
