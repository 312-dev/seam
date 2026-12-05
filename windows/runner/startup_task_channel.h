#ifndef RUNNER_STARTUP_TASK_CHANNEL_H_
#define RUNNER_STARTUP_TASK_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

// The packaged build's startup task (Windows.ApplicationModel.StartupTask)
// for lib/utils/windows_startup_task.dart. "getState" takes the task id,
// "setEnabled" a map of taskId and enabled; both answer the task's state as
// its StartupTaskState number. Both fail in a process without package
// identity, which has no startup task.
class StartupTaskChannel {
 public:
  explicit StartupTaskChannel(flutter::BinaryMessenger* messenger);

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_STARTUP_TASK_CHANNEL_H_
