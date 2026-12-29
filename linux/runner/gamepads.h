#ifndef RUNNER_GAMEPADS_H_
#define RUNNER_GAMEPADS_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Game controllers for lib/dpad/gamepad.dart, on the "cineaniplex/gamepad" channel: what each one's
// buttons, D-pad, left stick and triggers do, while Settings has controllers on and CineAniPlex's
// window is the active one. Read from the kernel's joystick devices (/dev/input/js*), which
// every controller Linux has a driver for gets: Xbox, PlayStation, Switch Pro, plain USB ones.
typedef struct _CineAniPlexGamepads CineAniPlexGamepads;

CineAniPlexGamepads* cineaniplex_gamepads_new(FlBinaryMessenger* messenger, GtkWindow* window);

void cineaniplex_gamepads_free(CineAniPlexGamepads* gamepads);

#endif  // RUNNER_GAMEPADS_H_
