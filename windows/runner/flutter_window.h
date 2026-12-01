#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "context_menu.h"
#include "startup_task_channel.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // The native right-click menu of the message input.
  std::unique_ptr<ContextMenuChannel> context_menu_channel_;

  // Takes the command lines later launches forward (activation.h).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      activation_channel_;

  // The packaged build's "Start with Windows".
  std::unique_ptr<StartupTaskChannel> startup_task_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
