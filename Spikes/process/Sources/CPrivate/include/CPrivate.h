#ifndef SIGHTGLASS_CPRIVATE_H
#define SIGHTGLASS_CPRIVATE_H

#include <sys/types.h>

// Private. Exported by /usr/lib/system/libquarantine.dylib, which libSystem re-exports, so no extra
// linker flag is needed (verified with dladdr on macOS 27.2.1).
// Returns the pid that the system holds responsible (TCC "responsible process") for `pid`.
// Returns the pid itself when the process is its own responsible process. For processes of another
// uid it returned a value <= 0 in every case observed (203 of 203).
pid_t responsibility_get_pid_responsible_for_pid(pid_t pid);

// Private, libsystem_sandbox. Returns 1 when `pid` runs inside an App Sandbox / seatbelt profile, 0 when not.
// Call as sandbox_check(getpid(), NULL, 0). Variadic, so Swift does not import it: the spike calls it
// through dlsym (see sandboxCheckSelf in Util.swift). Kept here as documentation of the C shape.
int sandbox_check(pid_t pid, const char *operation, int type, ...);

#endif
