#ifndef RUNNER_FOLDER_PICKER_H_
#define RUNNER_FOLDER_PICKER_H_

#include <flutter/binary_messenger.h>

namespace folder_picker {

// Registers the "local_media_center/picker" method channel: native folder and
// file pickers backed by IFileOpenDialog, consumed by
// lib/services/folder_picker.dart. The channel replies with the picked path as
// a UTF-8 string, with null for "the user cancelled" and a platform error
// code for failures.
void RegisterChannel(flutter::BinaryMessenger* messenger);

}  // namespace folder_picker

#endif  // RUNNER_FOLDER_PICKER_H_
