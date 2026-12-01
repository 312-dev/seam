#ifndef RUNNER_ACTIVATION_H_
#define RUNNER_ACTIVATION_H_

#include <windows.h>

#include <string>
#include <vector>

// A second launch of Seam, such as a matrix: link opened while it runs,
// exits after handing its command line to the running instance in a
// WM_COPYDATA message with this dwData ("Seam" in ASCII). The running app
// passes the bytes to Dart on kActivationChannel
// (lib/utils/windows_activation.dart).
constexpr ULONG_PTR kForwardedArgumentsTag = 0x5365616D;

constexpr char kActivationChannel[] = "dev.threeonetwo.seam/activation";

// Each argument in UTF-8, ended by a zero byte.
inline std::string EncodeArguments(const std::vector<std::string>& arguments) {
  std::string data;
  for (const std::string& argument : arguments) {
    data += argument;
    data.push_back('\0');
  }
  return data;
}

// Sends |arguments| to |window|, the main window of the running instance.
// Gives up after a few seconds, so a hung instance cannot hang this launch.
inline void ForwardArguments(HWND window,
                             const std::vector<std::string>& arguments) {
  if (arguments.empty()) {
    return;
  }
  std::string data = EncodeArguments(arguments);
  COPYDATASTRUCT copy{kForwardedArgumentsTag, static_cast<DWORD>(data.size()),
                      data.data()};
  ::SendMessageTimeoutW(window, WM_COPYDATA, 0,
                        reinterpret_cast<LPARAM>(&copy), SMTO_ABORTIFHUNG,
                        5000, nullptr);
}

#endif  // RUNNER_ACTIVATION_H_
