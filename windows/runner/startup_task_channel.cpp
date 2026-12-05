#include "startup_task_channel.h"

#include <windows.h>

#include <flutter/standard_method_codec.h>
#include <winrt/Windows.ApplicationModel.h>
#include <winrt/Windows.Foundation.h>

#include <optional>
#include <string>
#include <utility>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodResult;
using winrt::Windows::ApplicationModel::StartupTask;

constexpr char kChannel[] = "dev.threeonetwo.seam/startup_task";

std::wstring Widen(const std::string& utf8) {
  if (utf8.empty()) {
    return {};
  }
  int length = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                     static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring wide(length, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        wide.data(), length);
  return wide;
}

// Reads the task, turns it on or off when |enable| is set, and answers with
// its state. StartupTask is asynchronous and the platform thread must not
// block, so this runs as a coroutine, and it answers from the platform
// thread's apartment, as Flutter's platform channels expect.
winrt::fire_and_forget HandleCall(
    std::wstring task_id, std::optional<bool> enable,
    std::unique_ptr<MethodResult<EncodableValue>> result) {
  winrt::apartment_context platform_thread;
  std::optional<int32_t> state;
  std::string error;
  try {
    StartupTask task = co_await StartupTask::GetAsync(task_id);
    if (enable.has_value()) {
      if (*enable) {
        // Windows keeps a task the user turned off in Settings off; the
        // state says so.
        co_await task.RequestEnableAsync();
      } else {
        task.Disable();
      }
    }
    state = static_cast<int32_t>(task.State());
  } catch (const winrt::hresult_error& e) {
    error = winrt::to_string(e.message());
  }
  co_await platform_thread;
  if (state.has_value()) {
    result->Success(EncodableValue(*state));
  } else {
    result->Error("startup_task", error);
  }
}

}  // namespace

StartupTaskChannel::StartupTaskChannel(flutter::BinaryMessenger* messenger)
    : channel_(std::make_unique<flutter::MethodChannel<EncodableValue>>(
          messenger, kChannel, &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<MethodResult<EncodableValue>> result) {
        const EncodableValue* arguments = call.arguments();
        if (call.method_name() == "getState") {
          const auto* task_id = std::get_if<std::string>(arguments);
          if (task_id == nullptr) {
            result->Error("bad_arguments", "getState takes a task id");
            return;
          }
          HandleCall(Widen(*task_id), std::nullopt, std::move(result));
        } else if (call.method_name() == "setEnabled") {
          const auto* map = std::get_if<EncodableMap>(arguments);
          const std::string* task_id = nullptr;
          const bool* enabled = nullptr;
          if (map != nullptr) {
            auto id = map->find(EncodableValue("taskId"));
            if (id != map->end()) {
              task_id = std::get_if<std::string>(&id->second);
            }
            auto on = map->find(EncodableValue("enabled"));
            if (on != map->end()) {
              enabled = std::get_if<bool>(&on->second);
            }
          }
          if (task_id == nullptr || enabled == nullptr) {
            result->Error("bad_arguments", "setEnabled takes taskId, enabled");
            return;
          }
          HandleCall(Widen(*task_id), *enabled, std::move(result));
        } else {
          result->NotImplemented();
        }
      });
}
