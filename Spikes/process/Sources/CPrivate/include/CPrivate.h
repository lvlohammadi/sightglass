#ifndef SIGHTGLASS_CPRIVATE_H
#define SIGHTGLASS_CPRIVATE_H

#include <sys/types.h>

// Private, lives in libsystem (libquarantine / libsystem_secinit re-export; resolved through libSystem).
// Returns the pid that the system holds responsible (TCC "responsible process") for `pid`.
// Returns the pid itself when the process is its own responsible process, and a negative
// value / 0 on failure.
pid_t responsibility_get_pid_responsible_for_pid(pid_t pid);

// Private, libsystem_sandbox. Returns 1 when `pid` runs inside an App Sandbox / seatbelt profile, 0 when not.
// Call as sandbox_check(getpid(), NULL, 0).
int sandbox_check(pid_t pid, const char *operation, int type, ...);

#endif
