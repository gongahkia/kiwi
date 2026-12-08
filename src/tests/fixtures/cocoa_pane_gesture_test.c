#include <assert.h>
#include <stdio.h>
#include "cocoa_pane_gesture.h"

int main(void) {
  KiwiPaneGesture gesture = { KIWI_PANE_IDLE, 0, 0 };
  kiwi_pane_gesture_cancel(&gesture);
  assert(gesture.phase == KIWI_PANE_IDLE);
  assert(!kiwi_pane_gesture_release(&gesture));

  // Global screen points can be negative on a secondary display.
  gesture = (KiwiPaneGesture){ KIWI_PANE_PRESSED, -220, 33 };
  assert(!kiwi_pane_gesture_motion(&gesture, -218, 34));
  assert(!kiwi_pane_gesture_release(&gesture));

  gesture = (KiwiPaneGesture){ KIWI_PANE_PRESSED, -220, 33 };
  assert(kiwi_pane_gesture_motion(&gesture, -216, 33));
  assert(kiwi_pane_gesture_motion(&gesture, -220, 33));
  assert(kiwi_pane_gesture_release(&gesture));
  assert(!kiwi_pane_gesture_release(&gesture));

  gesture = (KiwiPaneGesture){ KIWI_PANE_PRESSED, 5, 9 };
  assert(kiwi_pane_gesture_motion(&gesture, 40, 9));
  kiwi_pane_gesture_cancel(&gesture);
  assert(!kiwi_pane_gesture_motion(&gesture, 200, 140));
  assert(!kiwi_pane_gesture_release(&gesture));
  assert(gesture.phase == KIWI_PANE_IDLE);
  puts("Cocoa pane gesture passed: click threshold, reversal, cancellation and release.");
  return 0;
}
