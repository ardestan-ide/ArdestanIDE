#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Restored window content size (logical pixels) from the Dart
// settings file (%APPDATA%\Ardestan\settings.json, keys
// windowWidth/windowHeight; Java remembers the window size).
// There is no window plugin, so the runner reads the two numbers
// directly; defaults are the Java initial 1024x768 and the
// minimum is 800x600. Returns the outer window size to pass to
// Win32Window::Create (which scales by the monitor DPI).
Win32Window::Size RestoredWindowSize() {
  double width = 1024;
  double height = 768;
  char* appdata = nullptr;
  size_t appdata_len = 0;
  if (_dupenv_s(&appdata, &appdata_len, "APPDATA") == 0 &&
      appdata != nullptr) {
    std::ifstream in(std::string(appdata) + "\\Ardestan\\settings.json");
    std::free(appdata);
    if (in) {
      std::stringstream buffer;
      buffer << in.rdbuf();
      const std::string text = buffer.str();
      auto read_key = [&text](const char* key, double* value) {
        const size_t pos = text.find(key);
        if (pos == std::string::npos) return;
        const size_t colon = text.find(':', pos);
        if (colon == std::string::npos) return;
        char* end = nullptr;
        const double parsed = std::strtod(text.c_str() + colon + 1, &end);
        if (end != text.c_str() + colon + 1 && parsed > 0) *value = parsed;
      };
      read_key("\"windowWidth\"", &width);
      read_key("\"windowHeight\"", &height);
    }
  }
  width = std::clamp(width, 800.0, 10000.0);
  height = std::clamp(height, 600.0, 10000.0);
  // Content size -> outer size at 96 DPI; Create() DPI-scales it.
  RECT rect = {0, 0, static_cast<LONG>(width), static_cast<LONG>(height)};
  AdjustWindowRectEx(&rect, WS_OVERLAPPEDWINDOW, FALSE, 0);
  return Win32Window::Size(static_cast<unsigned int>(rect.right - rect.left),
                           static_cast<unsigned int>(rect.bottom - rect.top));
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size = RestoredWindowSize();
  if (!window.Create(L"ardestan_app", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
