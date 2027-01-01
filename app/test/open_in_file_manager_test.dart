import 'package:ardestan_app/src/open_in_file_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('fileManagerName / labels', () {
    test('windows is Explorer', () {
      expect(fileManagerName('windows'), 'Explorer');
      expect(
        openProjectFolderLabel('windows'),
        'Open Project Folder in Explorer',
      );
      expect(openInFileManagerLabel('windows'), 'Open in Explorer');
    });

    test('macos is Finder', () {
      expect(fileManagerName('macos'), 'Finder');
      expect(openProjectFolderLabel('macos'), 'Open Project Folder in Finder');
      expect(openInFileManagerLabel('macos'), 'Open in Finder');
    });

    test('linux is File Manager', () {
      expect(fileManagerName('linux'), 'File Manager');
      expect(
        openProjectFolderLabel('linux'),
        'Open Project Folder in File Manager',
      );
    });
  });

  group('fileManagerCommand', () {
    test('windows selects a file, opens a folder', () {
      final file = fileManagerCommand(
        r'C:\Users\example\Documents\Ardestan\Project01\untitled.ard',
        isDirectory: false,
        operatingSystem: 'windows',
      );
      expect(file.executable, 'explorer.exe');
      expect(file.arguments, [
        r'/select,C:\Users\example\Documents\Ardestan\Project01\untitled.ard',
      ]);

      final dir = fileManagerCommand(
        r'C:\Users\example\Documents\Ardestan\Project01',
        isDirectory: true,
        operatingSystem: 'windows',
      );
      expect(dir.executable, 'explorer.exe');
      expect(dir.arguments, [
        r'C:\Users\example\Documents\Ardestan\Project01',
      ]);
    });

    test('macos reveals a file with open -R, opens a folder', () {
      final file = fileManagerCommand(
        '/Users/example/Documents/Ardestan/Project01/untitled.ard',
        isDirectory: false,
        operatingSystem: 'macos',
      );
      expect(file.executable, 'open');
      expect(file.arguments, [
        '-R',
        '/Users/example/Documents/Ardestan/Project01/untitled.ard',
      ]);

      final dir = fileManagerCommand(
        '/Users/example/Documents/Ardestan/Project01',
        isDirectory: true,
        operatingSystem: 'macos',
      );
      expect(dir.executable, 'open');
      expect(dir.arguments, ['/Users/example/Documents/Ardestan/Project01']);
    });

    test('linux opens the containing folder for a file', () {
      final file = fileManagerCommand(
        '/home/example/Ardestan/Project01/untitled.ard',
        isDirectory: false,
        operatingSystem: 'linux',
      );
      expect(file.executable, 'xdg-open');
      expect(file.arguments, ['/home/example/Ardestan/Project01']);

      final dir = fileManagerCommand(
        '/home/example/Ardestan/Project01',
        isDirectory: true,
        operatingSystem: 'linux',
      );
      expect(dir.executable, 'xdg-open');
      expect(dir.arguments, ['/home/example/Ardestan/Project01']);
    });

    test('paths with spaces stay one argument', () {
      final file = fileManagerCommand(
        r'C:\My Projects\Project 01\my patch.ard',
        isDirectory: false,
        operatingSystem: 'windows',
      );
      expect(file.arguments, [
        r'/select,C:\My Projects\Project 01\my patch.ard',
      ]);
    });
  });

  test('openInFileManager throws for a missing target', () async {
    await expectLater(
      openInFileManager('/nonexistent-ardestan-dir-xyz/nope.ard'),
      throwsA(isA<Exception>()),
    );
  });
}
