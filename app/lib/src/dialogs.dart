/// All dialogs, split by feature into the libraries below and
/// re-exported here so existing imports keep working:
///
/// - `path_dialogs.dart`: native file/directory dialogs
///   (`showPathDialog`, `PathDialogKind`), initial-folder memory.
/// - `common_dialogs.dart`: text entry, confirm, and
///   Save/Don't Save/Cancel prompts.
/// - `picker_dialogs.dart`: searchable board/port list picker
///   (`PickerItem`, `showListPickerDialog`).
/// - `manager_dialogs.dart`: board/library managers with
///   Install and Upgrade/Uninstall tabs (`showManagerDialog`).
/// - `comment_dialog.dart`: comment box dialog (text/font/color).
/// - `project_settings_dialog.dart`: Compile Options dialog
///   (PROGMEM flags).
/// - `help_dialogs.dart`: Search Objects and About dialogs.
library;

export 'comment_dialog.dart';
export 'common_dialogs.dart';
export 'help_dialogs.dart';
export 'manager_dialogs.dart';
export 'path_dialogs.dart';
export 'picker_dialogs.dart';
export 'project_settings_dialog.dart';
