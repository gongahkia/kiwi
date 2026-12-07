#define GLFW_EXPOSE_NATIVE_COCOA
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <objc/runtime.h>
#include <GLFW/glfw3.h>
#include <GLFW/glfw3native.h>

typedef void (*KiwiCocoaToolsAction)(uint32_t action, uint32_t row, uint32_t column, const char *value, size_t bytes);

enum { EDIT = 1, BLOCKS, RESULTS, TEMPLATE };
enum { CLOSE = 1, INSERT, RUN, OPEN_BLOCK, COPY_FIELD, COPY_ROW, SAVE_TEMPLATE };
enum { MAX_DRAFT_BYTES = 8192, MAX_ROWS = 4096, MAX_COLUMNS = 16 };

@interface KiwiCocoaTools : NSPanel <NSWindowDelegate, NSTextViewDelegate>
@property(nonatomic, assign) KiwiCocoaToolsAction callback;
@property(nonatomic, assign) int kind;
@property(nonatomic, assign) NSTextView *draft;
@property(nonatomic, assign) NSTextField *status;
@property(nonatomic, assign) NSButton *primary;
@property(nonatomic, assign) NSButton *secondary;
- (void)emit:(NSUInteger)action;
- (BOOL)routeKey:(NSEvent *)event;
- (void)press:(NSButton *)sender;
@end

static char tools_key;
static char panel_key;

static NSWindow *owner_window(GLFWwindow *window) {
  return window == NULL ? nil : glfwGetCocoaWindow(window);
}

static KiwiCocoaTools *tools_for(NSWindow *owner) {
  return objc_getAssociatedObject(owner, &tools_key);
}

static NSStackView *stack(NSUserInterfaceLayoutOrientation orientation, NSArray<NSView *> *views, CGFloat gap) {
  NSStackView *stack = [NSStackView stackViewWithViews:views];
  stack.orientation = orientation;
  stack.spacing = gap;
  stack.alignment = orientation == NSUserInterfaceLayoutOrientationHorizontal ? NSLayoutAttributeCenterY : NSLayoutAttributeLeading;
  return stack;
}

static NSButton *button(KiwiCocoaTools *tools, NSString *title, NSUInteger action) {
  NSButton *button = [NSButton buttonWithTitle:title target:tools action:@selector(press:)];
  button.tag = action;
  return button;
}

static void layout_panel(KiwiCocoaTools *tools, NSView *main, NSView *top, NSArray<NSView *> *actions) {
  NSView *content = tools.contentView;
  NSView *space = [[[NSView alloc] initWithFrame:NSZeroRect] autorelease];
  NSStackView *footer = stack(NSUserInterfaceLayoutOrientationHorizontal,
    [@[tools.status, space] arrayByAddingObjectsFromArray:actions], 8);
  [space setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  [tools.status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSArray *views = top == nil ? @[main, footer] : @[top, main, footer];
  NSStackView *body = stack(NSUserInterfaceLayoutOrientationVertical, views, 10);
  body.translatesAutoresizingMaskIntoConstraints = NO;
  [content addSubview:body];
  [NSLayoutConstraint activateConstraints:@[
    [body.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
    [body.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
    [body.topAnchor constraintEqualToAnchor:content.topAnchor constant:14],
    [body.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12],
    [main.widthAnchor constraintEqualToAnchor:body.widthAnchor],
    [footer.widthAnchor constraintEqualToAnchor:body.widthAnchor],
  ]];
  if (top != nil) [top.widthAnchor constraintEqualToAnchor:body.widthAnchor].active = YES;
}

static NSScrollView *scroll_view(void) {
  NSScrollView *scroll = [[[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 470, 250)] autorelease];
  scroll.borderType = NSBezelBorder;
  scroll.hasVerticalScroller = YES;
  scroll.autohidesScrollers = YES;
  [scroll setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
  return scroll;
}

static NSTextView *text_view(NSScrollView *scroll, BOOL editable, NSString *label) {
  NSTextView *text = [[[NSTextView alloc] initWithFrame:scroll.contentView.bounds] autorelease];
  text.autoresizingMask = NSViewWidthSizable;
  text.verticallyResizable = YES;
  text.textContainer.widthTracksTextView = YES;
  text.textContainer.containerSize = NSMakeSize(scroll.contentSize.width, CGFLOAT_MAX);
  text.textContainerInset = NSMakeSize(8, 7);
  text.richText = NO;
  text.editable = editable;
  text.allowsUndo = editable;
  text.automaticQuoteSubstitutionEnabled = NO;
  text.automaticDashSubstitutionEnabled = NO;
  text.automaticTextReplacementEnabled = NO;
  text.automaticSpellingCorrectionEnabled = NO;
  text.continuousSpellCheckingEnabled = NO;
  text.font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
  [text setAccessibilityLabel:label];
  scroll.documentView = text;
  return text;
}

static void build_composer(KiwiCocoaTools *tools) {
  NSScrollView *scroll = scroll_view();
  tools.draft = text_view(scroll, YES, @"Command draft");
  tools.draft.delegate = tools;
  tools.primary = button(tools, @"Run", RUN);
  tools.primary.bezelColor = NSColor.controlAccentColor;
  tools.primary.toolTip = @"Run (⌘⇧Return)";
  tools.secondary = button(tools, @"Insert", INSERT);
  tools.secondary.toolTip = @"Insert for review (⌘Return)";
  layout_panel(tools, scroll, nil, @[button(tools, @"Cancel", CLOSE), tools.secondary, tools.primary]);
  [tools makeFirstResponder:tools.draft];
}

@implementation KiwiCocoaTools
- (BOOL)windowShouldClose:(NSWindow *)sender {
  (void)sender;
  [self emit:CLOSE];
  return NO;
}

- (void)press:(NSButton *)sender {
  [self emit:(NSUInteger)sender.tag];
}

- (void)emit:(NSUInteger)action {
  if (self.callback == NULL) return;
  NSString *value = nil;
  if (action == INSERT || action == RUN) {
    if (self.draft.hasMarkedText) return;
    value = self.draft.string;
  }
  // Actions may synchronously replace or close this panel.
  [[self retain] autorelease];
  self.callback((uint32_t)action, 0, 0, value.UTF8String, [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
}

- (BOOL)textView:(NSTextView *)view shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)replacement {
  size_t current = [view.string lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
  size_t removed = [[view.string substringWithRange:range] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
  size_t added = [replacement lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
  if (current - removed + added > MAX_DRAFT_BYTES) {
    self.status.stringValue = @"Draft is limited to 8 KiB";
    return NO;
  }
  return YES;
}

- (void)textDidChange:(NSNotification *)notification {
  (void)notification;
  self.status.stringValue = @"";
}

- (BOOL)routeKey:(NSEvent *)event {
  if (event.type != NSEventTypeKeyDown || self.draft.hasMarkedText) return NO;
  if (event.keyCode == kVK_Escape) {
    [self emit:CLOSE];
    return YES;
  }
  NSEventModifierFlags flags = event.modifierFlags;
  if (self.kind == EDIT && (event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter)
      && (flags & NSEventModifierFlagCommand)) {
    [self emit:(flags & NSEventModifierFlagShift) ? RUN : INSERT];
    return YES;
  }
  return NO;
}

- (void)sendEvent:(NSEvent *)event {
  if (![self routeKey:event]) [super sendEvent:event];
}
@end

int kiwi_cocoa_tools_show(GLFWwindow *window, int kind, const char *const *columns, size_t count, KiwiCocoaToolsAction callback) {
  (void)columns;
  if (kind != EDIT || count != 0 || callback == NULL) return 0;
  @autoreleasepool {
    NSWindow *owner = owner_window(window);
    if (owner == nil || tools_for(owner) != nil) return 0;
    KiwiCocoaTools *tools = [[[KiwiCocoaTools alloc] initWithContentRect:NSMakeRect(0, 0, 540, 330)
      styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
      backing:NSBackingStoreBuffered defer:NO] autorelease];
    if (tools == nil) return 0;
    tools.releasedWhenClosed = NO;
    tools.title = @"Compose Command";
    tools.minSize = NSMakeSize(440, 230);
    tools.delegate = tools;
    tools.kind = kind;
    tools.callback = callback;
    tools.status = [NSTextField labelWithString:@""];
    tools.status.textColor = NSColor.secondaryLabelColor;
    objc_setAssociatedObject(owner, &tools_key, tools, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(tools, &panel_key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    build_composer(tools);

    NSRect screen = owner.screen.visibleFrame;
    NSRect frame = tools.frame;
    CGFloat x = NSMidX(owner.frame) - NSWidth(frame) / 2;
    CGFloat y = NSMidY(owner.frame) - NSHeight(frame) / 2;
    [tools setFrameOrigin:NSMakePoint(MAX(NSMinX(screen), MIN(x, NSMaxX(screen) - NSWidth(frame))),
                                      MAX(NSMinY(screen), MIN(y, NSMaxY(screen) - NSHeight(frame))))];
    [owner addChildWindow:tools ordered:NSWindowAbove];
    [tools makeKeyAndOrderFront:nil];
    return 1;
  }
}

void kiwi_cocoa_tools_close(GLFWwindow *window) {
  @autoreleasepool {
    NSWindow *owner = owner_window(window);
    KiwiCocoaTools *tools = tools_for(owner);
    if (tools == nil) return;
    BOOL restore = tools.isKeyWindow;
    tools.callback = NULL;
    tools.delegate = nil;
    [owner removeChildWindow:tools];
    [tools orderOut:nil];
    if (owner.visible) {
      [owner makeFirstResponder:owner.contentView];
      if (restore) [owner makeKeyWindow];
    }
    objc_setAssociatedObject(owner, &tools_key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
}

void kiwi_cocoa_tools_status(GLFWwindow *window, const char *status) {
  @autoreleasepool {
    KiwiCocoaTools *tools = tools_for(owner_window(window));
    tools.status.stringValue = [NSString stringWithUTF8String:status] ?: @"";
  }
}

BOOL kiwi_cocoa_tools_edit_action(NSWindow *window, SEL selector) {
  if (objc_getAssociatedObject(window, &panel_key) == nil) return NO;
  if (selector != NULL) [NSApp sendAction:selector to:nil from:window];
  return YES;
}

/* Exercise AppKit responders and a private pasteboard without posting global events. */
int kiwi_cocoa_tools_test_input(GLFWwindow *window, const char *operation, const char *payload) {
  @autoreleasepool {
    NSWindow *owner = owner_window(window);
    KiwiCocoaTools *tools = tools_for(owner);
    NSString *verb = [NSString stringWithUTF8String:operation];
    NSString *text = [NSString stringWithUTF8String:payload];
    if ([verb isEqualToString:@"closed"]) return tools == nil;
    if ([verb isEqualToString:@"terminal-focus"]) {
      if (tools != nil) fprintf(stderr, "AppKit panel still open (%s): %s\n", tools.title.UTF8String, tools.status.stringValue.UTF8String);
      NSResponder *responder = owner.firstResponder;
      BOOL returned = tools == nil && [responder isKindOfClass:NSView.class]
        && [(NSView *)responder isDescendantOf:owner.contentView];
      if (!returned && tools == nil) fprintf(stderr, "Terminal responder: %s, content: %s, key=%d\n",
        NSStringFromClass(owner.firstResponder.class).UTF8String, NSStringFromClass(owner.contentView.class).UTF8String,
        owner.isKeyWindow);
      return returned;
    }
    if (tools == nil || !tools.visible) return 0;
    if ([verb isEqualToString:@"status"]) return [tools.status.stringValue isEqualToString:text];
    if ([verb isEqualToString:@"focus"]) return tools.firstResponder == tools.draft && [tools.draft accessibilityRole] != nil;
    if ([verb isEqualToString:@"text"]) return [tools.draft.string isEqualToString:text];
    if ([verb isEqualToString:@"select-all"]) { [tools.draft selectAll:nil]; return 1; }
    if ([verb isEqualToString:@"compose"]) {
      [tools.draft setMarkedText:text selectedRange:NSMakeRange(text.length, 0) replacementRange:NSMakeRange(NSNotFound, 0)];
      if (!tools.draft.hasMarkedText) return 0;
      [tools.draft insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
      return !tools.draft.hasMarkedText;
    }
    if ([verb isEqualToString:@"paste"]) {
      NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
      [board setString:text forType:NSPasteboardTypeString];
      BOOL pasted = [tools.draft readSelectionFromPasteboard:board];
      [board releaseGlobally];
      return pasted;
    }
    if ([verb isEqualToString:@"primary"]) { [tools.primary performClick:nil]; return 1; }
    if ([verb isEqualToString:@"secondary"]) { [tools.secondary performClick:nil]; return 1; }
    NSEventModifierFlags flags = 0;
    unsigned short key;
    if ([verb isEqualToString:@"escape"]) { text = @"\033"; key = kVK_Escape; }
    else if ([verb isEqualToString:@"insert"] || [verb isEqualToString:@"run"] || [verb isEqualToString:@"newline"]) {
      text = @"\r"; key = kVK_Return;
      if (![verb isEqualToString:@"newline"]) flags = NSEventModifierFlagCommand;
      if ([verb isEqualToString:@"run"]) flags |= NSEventModifierFlagShift;
    } else if ([verb isEqualToString:@"type"]) key = kVK_ANSI_A;
    else return 0;
    [tools sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags
                                    timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:tools.windowNumber
                                      context:nil characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:key]];
    return 1;
  }
}
