#ifndef KIWI_COCOA_PANE_GESTURE_H
#define KIWI_COCOA_PANE_GESTURE_H

#include <stdbool.h>

typedef enum { KIWI_PANE_IDLE, KIWI_PANE_PRESSED, KIWI_PANE_DRAGGING, KIWI_PANE_CANCELLED } KiwiPanePhase;

typedef struct {
  KiwiPanePhase phase;
  double x, y;
} KiwiPaneGesture;

static inline bool kiwi_pane_gesture_motion(KiwiPaneGesture *gesture, double x, double y) {
  double dx = x - gesture->x, dy = y - gesture->y;
  if (gesture->phase == KIWI_PANE_PRESSED && dx * dx + dy * dy >= 16) gesture->phase = KIWI_PANE_DRAGGING;
  return gesture->phase == KIWI_PANE_DRAGGING;
}

static inline void kiwi_pane_gesture_cancel(KiwiPaneGesture *gesture) {
  if (gesture->phase != KIWI_PANE_IDLE) gesture->phase = KIWI_PANE_CANCELLED;
}

static inline bool kiwi_pane_gesture_release(KiwiPaneGesture *gesture) {
  bool drop = gesture->phase == KIWI_PANE_DRAGGING;
  gesture->phase = KIWI_PANE_IDLE;
  return drop;
}

#endif
