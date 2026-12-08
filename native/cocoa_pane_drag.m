#define GLFW_EXPOSE_NATIVE_COCOA
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <GLFW/glfw3.h>
#include <GLFW/glfw3native.h>
#include <stdint.h>
#include "cocoa_pane_gesture.h"

typedef uint32_t (*KiwiCocoaPaneDrag)(int, uint32_t, uint32_t, double, double);
enum { PREPARE, MOTION, LEAVE, DROP };

@interface KiwiCocoaPaneEndpoint : NSObject
@property(nonatomic, assign) NSView *view;
@property(nonatomic, assign) KiwiCocoaPaneDrag callback;
@property(nonatomic, assign) uint32_t windowID;
@end

@implementation KiwiCocoaPaneEndpoint
@end

static char endpoint_key;
static NSUInteger endpoint_count;
static id event_monitor, deactivation_observer;
static KiwiCocoaPaneEndpoint *source, *preview;
static uint32_t pane;
static KiwiPaneGesture gesture;

static KiwiCocoaPaneEndpoint *endpoint(NSWindow *window) {
  return objc_getAssociatedObject(window, &endpoint_key);
}

static BOOL terminal_point(KiwiCocoaPaneEndpoint *target, NSPoint window_point, NSPoint *terminal) {
  NSView *view = target.view;
  NSWindow *window = view.window;
  if (view == nil || !window.visible || window.miniaturized || window.attachedSheet) return NO;
  if (window.tabGroup.windows.count > 1 && window.tabGroup.selectedWindow != window) return NO;
  NSPoint point = [view convertPoint:window_point fromView:nil];
  // AppKit hitTest: takes the point in the receiver's superview coordinates.
  if (!NSPointInRect(point, view.bounds) || [view hitTest:[view.superview convertPoint:window_point fromView:nil]] != view) return NO;
  *terminal = NSMakePoint(point.x - NSMinX(view.bounds),
    view.isFlipped ? point.y - NSMinY(view.bounds) : NSMaxY(view.bounds) - point.y);
  return YES;
}

static void leave_preview(void) {
  KiwiCocoaPaneEndpoint *old = preview;
  preview = nil;
  if (old != nil) old.callback(LEAVE, 0, 0, 0, 0);
}

static void cancel_drag(void) {
  kiwi_pane_gesture_cancel(&gesture);
  leave_preview();
  source = nil;
  pane = 0;
}

static BOOL begin_drag(KiwiCocoaPaneEndpoint *start, NSPoint window_point, NSPoint screen) {
  NSPoint terminal;
  if (!terminal_point(start, window_point, &terminal)) return NO;
  uint32_t prepared = start.callback(PREPARE, 0, 0, terminal.x, terminal.y);
  if (prepared == 0) return NO;
  gesture = (KiwiPaneGesture){ KIWI_PANE_PRESSED, screen.x, screen.y };
  source = start;
  pane = prepared;
  return YES;
}

static BOOL update_drag(KiwiCocoaPaneEndpoint *target, NSPoint window_point, BOOL drop) {
  NSPoint terminal;
  if (!terminal_point(target, window_point, &terminal)) target = nil;
  if (drop || preview != target) leave_preview();
  BOOL accepted = target != nil && target.callback(drop ? DROP : MOTION, source.windowID, pane, terminal.x, terminal.y) != 0;
  if (drop) {
    if (accepted) [target.view.window makeKeyAndOrderFront:nil];
    source = nil;
    pane = 0;
  } else {
    preview = target;
  }
  return accepted;
}

static NSEvent *route_event(NSEvent *event) {
  if (event.type == NSEventTypeLeftMouseDown) {
    cancel_drag();
    kiwi_pane_gesture_release(&gesture);
    NSEventModifierFlags relevant = NSEventModifierFlagCommand | NSEventModifierFlagOption |
      NSEventModifierFlagControl | NSEventModifierFlagShift;
    if ((event.modifierFlags & relevant) != (NSEventModifierFlagCommand | NSEventModifierFlagOption)) return event;
    return begin_drag(endpoint(event.window), event.locationInWindow, [event.window convertPointToScreen:event.locationInWindow])
      ? nil : event;
  }
  if (gesture.phase == KIWI_PANE_IDLE) return event;
  if (event.type == NSEventTypeKeyDown) {
    if (event.keyCode != 53 || gesture.phase == KIWI_PANE_CANCELLED) return event;
    cancel_drag();
    return nil;
  }
  BOOL drop = event.type == NSEventTypeLeftMouseUp;
  NSPoint screen = event.window ? [event.window convertPointToScreen:event.locationInWindow] : event.locationInWindow;
  if (!source.view.window.visible || source.view.window.miniaturized) cancel_drag();
  BOOL active = drop ? kiwi_pane_gesture_release(&gesture) : kiwi_pane_gesture_motion(&gesture, screen.x, screen.y);
  if (active) {
    NSInteger number = [NSWindow windowNumberAtPoint:screen belowWindowWithWindowNumber:0];
    NSWindow *target = number > 0 ? [NSApp windowWithWindowNumber:number] : nil;
    update_drag(endpoint(target), [target convertPointFromScreen:screen], drop);
  } else if (drop) {
    cancel_drag();
  }
  return nil;
}

void kiwi_cocoa_set_pane_drag(GLFWwindow *window, uint32_t id, KiwiCocoaPaneDrag callback) {
  @autoreleasepool {
    NSWindow *owner = window != NULL ? glfwGetCocoaWindow(window) : nil;
    if (owner == nil) return;
    KiwiCocoaPaneEndpoint *registration = endpoint(owner);
    if (registration != nil && (source == registration || preview == registration)) cancel_drag();
    if (callback == NULL) {
      if (registration == nil) return;
      objc_setAssociatedObject(owner, &endpoint_key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      if (--endpoint_count == 0) {
        [NSEvent removeMonitor:event_monitor];
        [NSNotificationCenter.defaultCenter removeObserver:deactivation_observer];
        event_monitor = deactivation_observer = nil;
        kiwi_pane_gesture_release(&gesture);
      }
      return;
    }
    if (registration == nil) {
      registration = [[[KiwiCocoaPaneEndpoint alloc] init] autorelease];
      objc_setAssociatedObject(owner, &endpoint_key, registration, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      if (endpoint_count++ == 0) {
        event_monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown |
          NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp | NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
            return route_event(event);
          }];
        deactivation_observer = [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidResignActiveNotification
          object:NSApp queue:nil usingBlock:^(NSNotification *notification) { (void)notification; cancel_drag(); }];
      }
    }
    registration.view = glfwGetCocoaView(window);
    registration.windowID = id;
    registration.callback = callback;
  }
}

// Drive the same registered endpoints and coordinate conversions from the
// process-local desktop fixture, which owns both windows.
int kiwi_cocoa_pane_drag_test(GLFWwindow *window, int phase, double x, double y) {
  @autoreleasepool {
    NSWindow *owner = window != NULL ? glfwGetCocoaWindow(window) : nil;
    KiwiCocoaPaneEndpoint *target = endpoint(owner);
    NSView *view = target.view;
    if (view == nil) return 0;
    NSPoint point = [view convertPoint:NSMakePoint(NSMinX(view.bounds) + x,
      view.isFlipped ? NSMinY(view.bounds) + y : NSMaxY(view.bounds) - y) toView:nil];
    if (phase == PREPARE) {
      cancel_drag();
      return begin_drag(target, point, [owner convertPointToScreen:point]);
    }
    if (phase == LEAVE) { cancel_drag(); return 1; }
    if (source == nil) return 0;
    if (phase == DROP && !kiwi_pane_gesture_release(&gesture)) { cancel_drag(); return 0; }
    if (phase == MOTION) {
      NSPoint screen = [owner convertPointToScreen:point];
      if (!kiwi_pane_gesture_motion(&gesture, screen.x, screen.y)) return 0;
    }
    return update_drag(target, point, phase == DROP);
  }
}
