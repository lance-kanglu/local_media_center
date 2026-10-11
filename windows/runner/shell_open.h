#ifndef RUNNER_SHELL_OPEN_H_
#define RUNNER_SHELL_OPEN_H_

#include <flutter/binary_messenger.h>

namespace shell_open {

// Registers the "local_media_center/shell" channel. Its single method, "open",
// hands a file path or a registered URI protocol (e.g. the dandanplay "ddplay:"
// link) to the Windows shell, which picks the program by file association.
void RegisterChannel(flutter::BinaryMessenger* messenger);

}  // namespace shell_open

#endif  // RUNNER_SHELL_OPEN_H_
