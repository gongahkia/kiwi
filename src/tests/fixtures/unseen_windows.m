// For tests: an app whose windows believe they are open and in front, while nothing appears on the screen.
// Loaded with DYLD_INSERT_LIBRARIES. No window is ordered in, and each is transparent and lets clicks
// through in case AppKit orders one by another way. No Dock icon, focus, menu bar item, beep or global key.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <objc/runtime.h>

static NSHashTable<NSWindow *> *shown;
static __weak NSWindow *key;
static __weak NSView *pressed; // gets the drag and the release too
static NSPointerArray *keys; // the windows that had the keyboard, newest last
static NSMutableArray<NSNumber *> *stack; // window numbers, front first
static const char sheet_key, handler_key, parent_key;

static IMP replace(Class class, SEL selector, id block) {
  Method method = class_getInstanceMethod(class, selector);
  if (method == NULL) { fprintf(stderr, "unseen: no %s\n", sel_getName(selector)); abort(); }
  IMP made = imp_implementationWithBlock(block), old = method_getImplementation(method);
  if (!class_addMethod(class, selector, made, method_getTypeEncoding(method))) method_setImplementation(method, made);
  return old;
}

static void focus(NSWindow *window) {
  NSWindow *before = key;
  if (before == window) return;
  key = nil;
  if (before != nil) { [before resignKeyWindow]; [before resignMainWindow]; }
  key = window;
  if (window != nil) [keys addPointer:(__bridge void *)window];
  if (window != nil) { [window becomeKeyWindow]; if (window.canBecomeMainWindow) [window becomeMainWindow]; }
}

static void show(NSWindow *window, BOOL take_key) {
  [stack removeObject:@(window.windowNumber)]; [stack insertObject:@(window.windowNumber) atIndex:0];
  BOOL before = [shown containsObject:window];
  [shown addObject:window];
  NSWindowTabGroup *group = window.tabGroup;
  if (group.windows.count > 1 && group.selectedWindow != window) group.selectedWindow = window;
  if (take_key && window.canBecomeKeyWindow) focus(window);
  if (!before) [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeOcclusionStateNotification object:window];
}

static void hide(NSWindow *window) {
  if (![shown containsObject:window]) return;
  [shown removeObject:window]; [stack removeObject:@(window.windowNumber)];
  if (key != window) return;
  focus(nil);
  for (NSUInteger index = keys.count; index-- > 0;) {
    NSWindow *next = (__bridge NSWindow *)[keys pointerAtIndex:index];
    if (next != nil && next != window && [shown containsObject:next] && (next.tabGroup.windows.count < 2 || next.tabGroup.selectedWindow == next)) { focus(next); return; }
  }
  for (NSWindow *next in NSApp.orderedWindows) if (next != window && [shown containsObject:next] && next.canBecomeKeyWindow) { focus(next); return; }
  for (NSWindow *next in NSApp.windows) if (next != window && [shown containsObject:next] && next.canBecomeKeyWindow) { focus(next); return; }
}

__attribute__((constructor)) static void unseen_install(void) {
  @autoreleasepool {
    shown = [NSHashTable weakObjectsHashTable]; stack = [NSMutableArray array]; keys = [NSPointerArray weakObjectsPointerArray];
    Class window = NSWindow.class, application = NSApplication.class;
    SEL make = @selector(initWithContentRect:styleMask:backing:defer:);
    typedef void (*SetAlpha)(id, SEL, CGFloat);
    __block SetAlpha set_alpha = (SetAlpha)replace(window, @selector(setAlphaValue:), ^(NSWindow *self, CGFloat value) { (void)self; (void)value; });
    typedef id (*Make)(id, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL);
    typedef void (*SetIgnores)(id, SEL, BOOL);
    __block SetIgnores set_ignores = (SetIgnores)replace(window, @selector(setIgnoresMouseEvents:), ^(NSWindow *self, BOOL value) { (void)self; (void)value; });
    // Behind the desktop, so one that AppKit orders in is under no other app's pointer.
    typedef void (*SetLevel)(id, SEL, NSInteger);
    __block SetLevel set_level = (SetLevel)replace(window, @selector(setLevel:), ^(NSWindow *self, NSInteger level) { (void)self; (void)level; });
    __block Make made = (Make)replace(window, make, ^id(__unsafe_unretained id self, NSRect rect, NSWindowStyleMask style, NSBackingStoreType backing, BOOL defer) {
      (void)defer;
      NSWindow *it = made(self, make, rect, style, backing, NO);
      set_alpha(it, @selector(setAlphaValue:), 0); set_ignores(it, @selector(setIgnoresMouseEvents:), YES); set_level(it, @selector(setLevel:), CGWindowLevelForKey(kCGDesktopWindowLevelKey) - 1); it.animationBehavior = NSWindowAnimationBehaviorNone;
      return it;
    });
    replace(window, @selector(orderWindow:relativeTo:), ^(NSWindow *self, NSWindowOrderingMode mode, NSInteger other) { (void)other; if (mode == NSWindowOut) hide(self); else show(self, NO); });
    replace(window, @selector(makeKeyAndOrderFront:), ^(NSWindow *self, id sender) { (void)sender; show(self, YES); });
    replace(window, @selector(orderFront:), ^(NSWindow *self, id sender) { (void)sender; show(self, NO); });
    replace(window, @selector(orderBack:), ^(NSWindow *self, id sender) { (void)sender; show(self, NO); });
    replace(window, @selector(orderFrontRegardless), ^(NSWindow *self) { show(self, NO); });
    replace(window, @selector(orderOut:), ^(NSWindow *self, id sender) { (void)sender; hide(self); });
    replace(window, @selector(makeKeyWindow), ^(NSWindow *self) { if ([shown containsObject:self]) focus(self); });
    replace(window, @selector(makeMainWindow), ^(NSWindow *self) { (void)self; });
    replace(window, @selector(isVisible), ^BOOL(NSWindow *self) { return [shown containsObject:self]; });
    replace(window, @selector(isOnActiveSpace), ^BOOL(NSWindow *self) { return [shown containsObject:self]; });
    replace(window, @selector(isKeyWindow), ^BOOL(NSWindow *self) { return key == self; });
    replace(window, @selector(isMainWindow), ^BOOL(NSWindow *self) { return key == self; });
    replace(window, @selector(occlusionState), ^NSUInteger(NSWindow *self) {
      NSWindowTabGroup *group = self.tabGroup;
      return [shown containsObject:self] && (group.windows.count < 2 || group.selectedWindow == self) ? NSWindowOcclusionStateVisible : 0;
    });
    replace(application, @selector(orderedWindows), ^NSArray<NSWindow *> *(NSApplication *self) {
      NSMutableArray *result = [NSMutableArray array];
      for (NSNumber *number in stack) { NSWindow *it = [self windowWithWindowNumber:number.integerValue]; if (it != nil && [shown containsObject:it]) [result addObject:it]; }
      return result;
    });
    typedef void (*Close)(id, SEL);
    __block Close close = (Close)replace(window, @selector(close), ^(NSWindow *self) { hide(self); close(self, @selector(close)); });
    // A child follows its parent; AppKit would order it in.
    replace(window, @selector(addChildWindow:ordered:), ^(NSWindow *self, NSWindow *child, NSWindowOrderingMode mode) { (void)self; (void)mode; show(child, NO); });
    replace(window, @selector(removeChildWindow:), ^(NSWindow *self, NSWindow *child) { (void)self; (void)child; });
    // The keyboard goes with the tab in front.
    void (^follow)(NSWindowTabGroup *) = ^(NSWindowTabGroup *group) {
      NSWindow *front = group.selectedWindow;
      if (front != nil && key != front && key.tabGroup == group) { [shown addObject:front]; focus(front); }
    };
    for (NSString *name in @[@"selectNextTab:", @"selectPreviousTab:"]) {
      typedef void (*Turn)(id, SEL, id);
      __block Turn turn = (Turn)replace(window, NSSelectorFromString(name), ^(NSWindow *self, id sender) { turn(self, NSSelectorFromString(name), sender); follow(self.tabGroup); });
    }
    typedef void (^Done)(NSModalResponse);
    replace(window, @selector(beginSheet:completionHandler:), ^(NSWindow *self, NSWindow *sheet, Done done) {
      objc_setAssociatedObject(self, &sheet_key, sheet, OBJC_ASSOCIATION_RETAIN);
      objc_setAssociatedObject(sheet, &handler_key, done, OBJC_ASSOCIATION_COPY);
      objc_setAssociatedObject(sheet, &parent_key, self, OBJC_ASSOCIATION_ASSIGN);
      show(sheet, YES);
    });
    replace(window, @selector(sheetParent), ^NSWindow *(NSWindow *self) { return objc_getAssociatedObject(self, &parent_key); });
    replace(window, @selector(isSheet), ^BOOL(NSWindow *self) { return objc_getAssociatedObject(self, &parent_key) != nil; });
    replace(window, @selector(attachedSheet), ^NSWindow *(NSWindow *self) { return objc_getAssociatedObject(self, &sheet_key); });
    void (^end)(NSWindow *, NSWindow *, NSModalResponse) = ^(NSWindow *self, NSWindow *sheet, NSModalResponse code) {
      Done done = objc_getAssociatedObject(sheet, &handler_key);
      objc_setAssociatedObject(self, &sheet_key, nil, OBJC_ASSOCIATION_RETAIN); objc_setAssociatedObject(sheet, &handler_key, nil, OBJC_ASSOCIATION_COPY);
      objc_setAssociatedObject(sheet, &parent_key, nil, OBJC_ASSOCIATION_ASSIGN);
      hide(sheet);
      if (done != nil) done(code);
    };
    replace(window, @selector(endSheet:returnCode:), end);
    replace(window, @selector(endSheet:), ^(NSWindow *self, NSWindow *sheet) { end(self, sheet, NSModalResponseStop); });

    replace(application, @selector(isActive), ^BOOL(NSApplication *self) { (void)self; return YES; });
    replace(application, @selector(keyWindow), ^NSWindow *(NSApplication *self) { (void)self; return key; });
    replace(application, @selector(mainWindow), ^NSWindow *(NSApplication *self) { (void)self; return key; });
    // AppKit sends keys only to a window the window server calls key, so do what it does: window, menus, view.
    typedef void (*Send)(id, SEL, NSEvent *);
    __block Send send = (Send)replace(application, @selector(sendEvent:), ^(NSApplication *self, NSEvent *event) {
      NSWindow *under = event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeLeftMouseUp || event.type == NSEventTypeLeftMouseDragged || event.type == NSEventTypeMouseMoved ? event.window : nil;
      if (under != nil && [shown containsObject:under]) {
        NSView *frame = under.contentView.superview ?: under.contentView, *view = [frame hitTest:[frame convertPoint:event.locationInWindow fromView:nil]];
        if (event.type == NSEventTypeLeftMouseDown) {
          pressed = view; focus(under);
          if (view.acceptsFirstResponder && under.firstResponder != view) [under makeFirstResponder:view];
          [view mouseDown:event];
        } else if (event.type == NSEventTypeLeftMouseDragged) [pressed mouseDragged:event];
        else if (event.type == NSEventTypeLeftMouseUp) [pressed mouseUp:event];
        else [view mouseMoved:event];
        return;
      }
      if ((event.type != NSEventTypeKeyDown && event.type != NSEventTypeKeyUp && event.type != NSEventTypeFlagsChanged) || key == nil) { send(self, @selector(sendEvent:), event); return; }
      if (event.type == NSEventTypeKeyDown && (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) != 0
          && ([key performKeyEquivalent:event] || [self.mainMenu performKeyEquivalent:event])) return;
      NSResponder *view = key.firstResponder;
      if (event.type == NSEventTypeKeyDown) [view keyDown:event]; else if (event.type == NSEventTypeKeyUp) [view keyUp:event]; else [view flagsChanged:event];
    });
    replace(application, @selector(activateIgnoringOtherApps:), ^(NSApplication *self, BOOL yes) { (void)self; (void)yes; });
    replace(application, @selector(hide:), ^(NSApplication *self, id sender) { (void)self; (void)sender; });
    replace(application, @selector(requestUserAttention:), ^NSInteger(NSApplication *self, NSRequestUserAttentionType type) { (void)self; (void)type; return 0; });
    typedef BOOL (*Policy)(id, SEL, NSApplicationActivationPolicy);
    __block Policy policy = (Policy)replace(application, @selector(setActivationPolicy:), ^BOOL(NSApplication *self, NSApplicationActivationPolicy wanted) {
      (void)wanted; return policy(self, @selector(setActivationPolicy:), NSApplicationActivationPolicyProhibited);
    });
    replace(NSRunningApplication.class, @selector(activateWithOptions:), ^BOOL(NSRunningApplication *self, NSUInteger options) { (void)self; (void)options; return NO; });
    typedef void (*SetVisible)(id, SEL, BOOL);
    __block SetVisible set_visible = (SetVisible)replace(NSStatusItem.class, @selector(setVisible:), ^(NSStatusItem *self, BOOL value) { (void)self; (void)value; });
    replace(object_getClass(window), @selector(windowNumberAtPoint:belowWindowWithWindowNumber:), ^NSInteger(Class self, NSPoint point, NSInteger below) {
      (void)self; BOOL reached = below == 0;
      for (NSNumber *number in stack) {
        if (!reached) { reached = number.integerValue == below; continue; }
        NSWindow *it = [NSApp windowWithWindowNumber:number.integerValue];
        if (it != nil && [shown containsObject:it] && NSPointInRect(point, it.frame)) return it.windowNumber;
      }
      return 0;
    });
    // A menu would appear whatever its window does.
    replace(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), ^BOOL(NSMenu *self, NSMenuItem *first, NSPoint at, NSView *view) { (void)self; (void)first; (void)at; (void)view; return NO; });
    replace(object_getClass(NSMenu.class), @selector(popUpContextMenu:withEvent:forView:), ^(Class self, NSMenu *menu, NSEvent *event, NSView *view) { (void)self; (void)menu; (void)event; (void)view; });
    replace(NSStatusBarButton.class, @selector(performClick:), ^(NSStatusBarButton *self, id sender) { (void)self; (void)sender; });
    typedef NSStatusItem *(*Item)(id, SEL, CGFloat);
    __block Item item = (Item)replace(NSStatusBar.class, @selector(statusItemWithLength:), ^NSStatusItem *(NSStatusBar *self, CGFloat length) {
      NSStatusItem *made = item(self, @selector(statusItemWithLength:), length); set_visible(made, @selector(setVisible:), NO); return made;
    });
  }
}

// C functions, replaced in every library loaded later.
static void quiet_beep(void) {}
static int secure;
static OSStatus quiet_secure(void) { secure++; return noErr; }
static OSStatus quiet_unsecure(void) { secure--; return noErr; }
static Boolean quiet_is_secure(void) { return secure > 0; }
static OSStatus quiet_hot_key(UInt32 code, UInt32 modifiers, EventHotKeyID identifier, EventTargetRef target, OptionBits options, EventHotKeyRef *made) {
  (void)code; (void)modifiers; (void)identifier; (void)target; (void)options; if (made != NULL) *made = NULL; return noErr;
}
#define INTERPOSE(new, old) __attribute__((used, section("__DATA,__interpose"))) static const struct { const void *to, *from; } interpose_##old = { (const void *)new, (const void *)old }
INTERPOSE(quiet_beep, NSBeep);
INTERPOSE(quiet_secure, EnableSecureEventInput);
INTERPOSE(quiet_unsecure, DisableSecureEventInput);
INTERPOSE(quiet_is_secure, IsSecureEventInputEnabled);
INTERPOSE(quiet_hot_key, RegisterEventHotKey);
