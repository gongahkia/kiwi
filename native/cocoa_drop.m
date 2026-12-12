// Drag-and-drop into terminal programs (kitty's OSC 72 protocol). GLFW's
// content view accepts file drops and reports only their paths, after the
// drop. Kiwi needs the drag's position while it moves, its leaving, and the
// dropped data, so this file wraps the content view's NSDraggingDestination
// methods. A window without a registration, or a callback that returns
// KIWI_DROP_UNHANDLED, keeps GLFW's own behaviour.
#define GLFW_EXPOSE_NATIVE_COCOA
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <GLFW/glfw3.h>
#include <GLFW/glfw3native.h>
#include <string.h>
#include "cocoa_pasteboard.h"

// kind: 1 the drag moved over the view, 2 it was dropped, 3 it left.
// operations: allowed by the source, 1 copy, 2 move, 3 either.
// mimes: space-separated MIME types the drag offers.
// Return 0 to refuse, 1 copy, 2 move, or KIWI_DROP_UNHANDLED for GLFW's path.
typedef int (*KiwiCocoaDropCallback)(void *userdata, int kind, double x, double y, int operations, const char *mimes);
enum { KIWI_DROP_UNHANDLED = -1, KIWI_DROP_MOVE = 1, KIWI_DROP_DROP = 2, KIWI_DROP_LEAVE = 3 };

@interface KiwiCocoaDropRegistration : NSObject {
@public
  KiwiCocoaDropCallback callback;
  void *userdata;
  BOOL inside;
}
@end

@implementation KiwiCocoaDropRegistration
@end

static char registration_key;
static NSPasteboard *current_drop;
static IMP original_entered, original_updated, original_exited, original_perform;

static KiwiCocoaDropRegistration *registration_for(NSView *view) {
  NSWindow *window = view.window;
  return window == nil ? nil : objc_getAssociatedObject(window, &registration_key);
}

static NSArray<NSURL *> *dropped_urls(NSPasteboard *pasteboard) {
  return [pasteboard readObjectsForClasses:@[ NSURL.class ] options:nil] ?: @[];
}

static NSString *offered_mimes(NSPasteboard *pasteboard) {
  NSMutableArray<NSString *> *mimes = [NSMutableArray array];
  if (dropped_urls(pasteboard).count > 0) [mimes addObject:@"text/uri-list"];
  if ([pasteboard availableTypeFromArray:@[ NSPasteboardTypeString ]] != nil) {
    [mimes addObject:@"text/plain;charset=utf-8"];
    [mimes addObject:@"text/plain"];
  }
  return [mimes componentsJoinedByString:@" "];
}

static int source_operations(id<NSDraggingInfo> sender) {
  NSDragOperation mask = sender.draggingSourceOperationMask;
  int operations = 0;
  if (mask & (NSDragOperationCopy | NSDragOperationGeneric)) operations |= 1;
  if (mask & NSDragOperationMove) operations |= 2;
  return operations;
}

static NSDragOperation drag_operation(int operation) {
  if (operation == 2) return NSDragOperationMove;
  if (operation == 1) return NSDragOperationCopy;
  return NSDragOperationNone;
}

static int dispatch(NSView *view, KiwiCocoaDropRegistration *registration, int kind, id<NSDraggingInfo> sender) {
  NSPoint point = NSZeroPoint;
  if (sender != nil) {
    NSPoint local = [view convertPoint:sender.draggingLocation fromView:nil];
    point = NSMakePoint(local.x - NSMinX(view.bounds),
      view.isFlipped ? local.y - NSMinY(view.bounds) : NSMaxY(view.bounds) - local.y);
  }
  NSString *mimes = sender == nil ? @"" : offered_mimes(sender.draggingPasteboard);
  return registration->callback(registration->userdata, kind, point.x, point.y,
    sender == nil ? 0 : source_operations(sender), mimes.UTF8String);
}

static NSDragOperation moved(id self, SEL selector, id<NSDraggingInfo> sender, IMP original) {
  KiwiCocoaDropRegistration *registration = registration_for(self);
  if (registration != nil) {
    int operation = dispatch(self, registration, KIWI_DROP_MOVE, sender);
    if (operation != KIWI_DROP_UNHANDLED) {
      registration->inside = YES;
      return drag_operation(operation);
    }
    if (registration->inside) {
      registration->inside = NO;
      dispatch(self, registration, KIWI_DROP_LEAVE, nil);
    }
  }
  if (original == NULL) return NSDragOperationNone;
  return ((NSDragOperation (*)(id, SEL, id<NSDraggingInfo>))original)(self, selector, sender);
}

static NSDragOperation kiwi_dragging_entered(id self, SEL selector, id<NSDraggingInfo> sender) {
  return moved(self, selector, sender, original_entered);
}

static NSDragOperation kiwi_dragging_updated(id self, SEL selector, id<NSDraggingInfo> sender) {
  return moved(self, selector, sender, original_updated != NULL ? original_updated : original_entered);
}

static void kiwi_dragging_exited(id self, SEL selector, id<NSDraggingInfo> sender) {
  KiwiCocoaDropRegistration *registration = registration_for(self);
  if (registration != nil && registration->inside) {
    registration->inside = NO;
    dispatch(self, registration, KIWI_DROP_LEAVE, nil);
  }
  if (original_exited != NULL) ((void (*)(id, SEL, id<NSDraggingInfo>))original_exited)(self, selector, sender);
}

static BOOL kiwi_perform_drag(id self, SEL selector, id<NSDraggingInfo> sender) {
  KiwiCocoaDropRegistration *registration = registration_for(self);
  if (registration != nil) {
    current_drop = sender.draggingPasteboard;
    int operation = dispatch(self, registration, KIWI_DROP_DROP, sender);
    current_drop = nil;
    registration->inside = NO;
    if (operation != KIWI_DROP_UNHANDLED) return operation > 0;
  }
  if (original_perform == NULL) return NO;
  return ((BOOL (*)(id, SEL, id<NSDraggingInfo>))original_perform)(self, selector, sender);
}

static IMP wrap(Class class, SEL selector, IMP replacement, const char *types) {
  Method method = class_getInstanceMethod(class, selector);
  if (method == NULL) {
    class_addMethod(class, selector, replacement, types);
    return NULL;
  }
  // Replace only on the class itself, so NSView and other views keep theirs.
  if (!class_addMethod(class, selector, replacement, method_getTypeEncoding(method))) {
    return method_setImplementation(class_getInstanceMethod(class, selector), replacement);
  }
  return method_getImplementation(method);
}

static void wrap_view_class(Class class) {
  // This file uses manual reference counting: the set must be owned, not
  // autoreleased, or the next window's install reads freed memory.
  static NSMutableSet<NSString *> *wrapped;
  if (wrapped == nil) wrapped = [[NSMutableSet alloc] init];
  NSString *name = NSStringFromClass(class);
  if ([wrapped containsObject:name]) return;
  [wrapped addObject:name];
  original_entered = wrap(class, @selector(draggingEntered:), (IMP)kiwi_dragging_entered, "Q@:@");
  original_updated = wrap(class, @selector(draggingUpdated:), (IMP)kiwi_dragging_updated, "Q@:@");
  original_exited = wrap(class, @selector(draggingExited:), (IMP)kiwi_dragging_exited, "v@:@");
  original_perform = wrap(class, @selector(performDragOperation:), (IMP)kiwi_perform_drag, "c@:@");
}

int kiwi_cocoa_drop_install(GLFWwindow *window, KiwiCocoaDropCallback callback, void *userdata) {
  if (window == NULL || callback == NULL) return 0;
  @autoreleasepool {
    NSWindow *native_window = glfwGetCocoaWindow(window);
    NSView *view = glfwGetCocoaView(window);
    if (native_window == nil || view == nil) return 0;
    wrap_view_class(object_getClass(view));
    KiwiCocoaDropRegistration *registration = [KiwiCocoaDropRegistration new];
    registration->callback = callback;
    registration->userdata = userdata;
    objc_setAssociatedObject(native_window, &registration_key, registration, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [registration release];
    // GLFW registers file URLs only; programs may also accept dragged text.
    [view registerForDraggedTypes:@[ NSPasteboardTypeURL, NSPasteboardTypeFileURL, NSPasteboardTypeString ]];
    return 1;
  }
}

void kiwi_cocoa_drop_remove(GLFWwindow *window) {
  if (window == NULL) return;
  @autoreleasepool {
    NSWindow *native_window = glfwGetCocoaWindow(window);
    if (native_window != nil) objc_setAssociatedObject(native_window, &registration_key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
}

// Valid only during a KIWI_DROP_DROP callback. text/uri-list is synthesized
// from the dropped URLs, one per CRLF-terminated line.
int kiwi_cocoa_drop_read(const char *mime, size_t maximum, KiwiCocoaPasteboardData *output) {
  if (output == NULL || mime == NULL) return KIWI_PASTEBOARD_INVALID;
  memset(output, 0, sizeof(*output));
  if (current_drop == nil) return KIWI_PASTEBOARD_UNAVAILABLE;
  @autoreleasepool {
    NSString *text = nil;
    if (strcmp(mime, "text/uri-list") == 0) {
      NSMutableString *list = [NSMutableString string];
      for (NSURL *url in dropped_urls(current_drop)) [list appendFormat:@"%@\r\n", url.absoluteString];
      text = list.length > 0 ? list : nil;
    } else if (strcmp(mime, "text/plain") == 0 || strcmp(mime, "text/plain;charset=utf-8") == 0) {
      text = [current_drop stringForType:NSPasteboardTypeString];
    }
    if (text == nil) return KIWI_PASTEBOARD_MISSING;
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length > maximum) return KIWI_PASTEBOARD_TOO_LARGE;
    output->storage = [data retain];
    output->bytes = data.bytes;
    output->length = data.length;
    return KIWI_PASTEBOARD_OK;
  }
}
