#ifndef RUNNER_APP_ARGUMENTS_H_
#define RUNNER_APP_ARGUMENTS_H_

#include <string>
#include <vector>

// Startup argument helpers shared by the runner and the smoke tests in
// windows/runner_tests. Header-only so the tests can include it without
// linking the Flutter engine.
namespace app_arguments {

// Logical size of the window (title bar and borders included, as CreateWindow
// takes the whole window rectangle); Win32Window::Create scales it to the
// monitor DPI. At 200% display scaling that is 2304 x 1440 physical pixels and
// a 1139 x 684.5 logical client area.
constexpr unsigned int kWindowedWidth = 1152;
constexpr unsigned int kWindowedHeight = 720;

// True if |arguments| contains |flag| (compared case-insensitively).
inline bool HasFlag(const std::vector<std::string>& arguments,
                    const char* flag) {
  const std::string wanted = flag;
  for (const std::string& argument : arguments) {
    std::string lowered;
    lowered.reserve(argument.size());
    for (const char character : argument) {
      lowered.push_back(
          static_cast<char>(::tolower(static_cast<unsigned char>(character))));
    }
    if (lowered == wanted) {
      return true;
    }
  }
  return false;
}

// True if the runner should start in a centred windowed mode instead of the
// default borderless full screen. The flag is only consumed here; the Dart
// side ignores anything starting with a dash so that the path/title argument
// still works.
inline bool Windowed(const std::vector<std::string>& arguments) {
  return HasFlag(arguments, "--windowed");
}

}  // namespace app_arguments

#endif  // RUNNER_APP_ARGUMENTS_H_
