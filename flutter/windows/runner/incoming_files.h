#ifndef RUNNER_INCOMING_FILES_H_
#define RUNNER_INCOMING_FILES_H_

#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

class IncomingFiles {
 public:
  explicit IncomingFiles(flutter::BinaryMessenger* messenger);
  ~IncomingFiles();

  static bool ForwardToRunningWindow();
  bool Receive(const COPYDATASTRUCT* data);

 private:
  flutter::MethodChannel<> channel_;
  flutter::EncodableList pending_;
  bool ready_ = false;
};

#endif  // RUNNER_INCOMING_FILES_H_
