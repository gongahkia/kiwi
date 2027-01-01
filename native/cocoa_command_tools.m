#define GLFW_EXPOSE_NATIVE_COCOA
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <objc/runtime.h>
#include <GLFW/glfw3.h>
#include <GLFW/glfw3native.h>

extern void kiwi_say_soon(const char *topic, const char *text);  // native/display.swift

typedef void (*KiwiCocoaToolsAction)(uint32_t action, uint32_t row, uint32_t column, const char *value, size_t bytes);

enum { EDIT = 1, BLOCKS, RESULTS, TEMPLATE };
enum { CLOSE = 1, INSERT, RUN, OPEN_BLOCK, COPY_FIELD, COPY_ROW, SAVE_TEMPLATE };
enum { MAX_DRAFT_BYTES = 8192, MAX_ROWS = 4096, MAX_COLUMNS = 16 };

@interface KiwiCocoaTools : NSPanel <NSWindowDelegate, NSTextViewDelegate, NSSearchFieldDelegate, NSTableViewDelegate, NSTableViewDataSource>
@property(nonatomic, assign) KiwiCocoaToolsAction callback;
@property(nonatomic, assign) int kind;
@property(nonatomic, assign) NSTextView *draft;
@property(nonatomic, assign) NSTextField *status;
@property(nonatomic, assign) NSButton *primary;
@property(nonatomic, assign) NSButton *secondary;
@property(nonatomic, assign) NSSearchField *filter;
@property(nonatomic, assign) NSTextField *destination;
@property(nonatomic, assign) NSTextView *review;
@property(nonatomic, assign) NSTableView *table;
@property(nonatomic, assign) NSPopUpButton *field;
@property(nonatomic, assign) NSTextField *countLabel;
@property(nonatomic, retain) NSMutableArray<NSArray<NSString *> *> *rows;
@property(nonatomic, retain) NSArray<NSNumber *> *visibleRows;
@property(nonatomic, assign) BOOL finished;
@property(nonatomic, assign) BOOL partial;
- (void)refreshRowsKeepingSelection:(BOOL)keep;
- (void)emit:(NSUInteger)action;
- (void)say:(NSString *)text;
- (BOOL)routeKey:(NSEvent *)event;
- (void)press:(NSButton *)sender;
@end

static char tools_key;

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

static void build_table(KiwiCocoaTools *tools, const char *const *columns, size_t count) {
  BOOL blocks = tools.kind == BLOCKS;
  NSScrollView *scroll = scroll_view();
  scroll.hasHorizontalScroller = YES;
  NSTableView *table = [[[NSTableView alloc] initWithFrame:scroll.bounds] autorelease];
  tools.table = table;
  table.dataSource = tools;
  table.delegate = tools;
  table.usesAlternatingRowBackgroundColors = YES;
  table.columnAutoresizingStyle = blocks ? NSTableViewLastColumnOnlyAutoresizingStyle : NSTableViewNoColumnAutoresizing;
  table.rowHeight = 23;
  [table setAccessibilityLabel:blocks ? @"Recorded commands" : @"Command results"];
  if (blocks) {
    table.target = tools;
    table.doubleAction = @selector(openSelectedBlock:);
  }
  scroll.documentView = table;
  tools.rows = [NSMutableArray array];
  tools.visibleRows = @[];
  tools.finished = blocks;
  tools.filter = [[[NSSearchField alloc] initWithFrame:NSZeroRect] autorelease];
  tools.filter.delegate = tools;
  tools.filter.placeholderString = blocks ? @"Filter commands" : @"Filter results";
  [tools.filter setAccessibilityLabel:tools.filter.placeholderString];
  tools.countLabel = [NSTextField labelWithString:@""];
  tools.countLabel.textColor = NSColor.secondaryLabelColor;
  tools.countLabel.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
  [tools.countLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView *top = stack(NSUserInterfaceLayoutOrientationHorizontal, @[tools.filter, tools.countLabel], 12);
  if (!blocks) {
    tools.field = [[[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO] autorelease];
    [tools.field setAccessibilityLabel:@"Field to copy"];
    tools.field.target = tools;
    tools.field.action = @selector(chooseField:);
  }
  for (size_t column = 0; column < count; ++column) {
    NSString *name = [NSString stringWithUTF8String:columns[column]] ?: @"";
    NSString *identifier = [NSString stringWithFormat:@"%zu", column];
    NSTableColumn *item = [[[NSTableColumn alloc] initWithIdentifier:identifier] autorelease];
    item.title = name;
    item.minWidth = blocks && column == 1 ? 40 : 64;
    item.width = blocks ? (CGFloat[]){ 210, 48, 330 }[MIN(column, 2)] : MAX(135, 600.0 / count); // command, exit, output
    item.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:identifier ascending:YES];
    [table addTableColumn:item];
    [tools.field addItemWithTitle:[NSString stringWithFormat:@"%zu. %@", column + 1, name]];
  }
  NSButton *close = button(tools, @"Close", CLOSE);
  if (blocks) {
    tools.primary = button(tools, @"Open Output", OPEN_BLOCK);
    layout_panel(tools, scroll, top, @[close, tools.primary]);
  } else {
    tools.secondary = button(tools, @"Copy Field", COPY_FIELD);
    tools.primary = button(tools, @"Copy Row", COPY_ROW);
    layout_panel(tools, scroll, top, @[close, tools.field, tools.secondary, tools.primary]);
  }
  [tools refreshRowsKeepingSelection:NO];
  [tools makeFirstResponder:tools.filter];
}

static void build_template(KiwiCocoaTools *tools, const char *preview, const char *destination) {
  NSScrollView *scroll = scroll_view();
  tools.review = text_view(scroll, NO, @"Workspace startup details");
  tools.review.string = [NSString stringWithUTF8String:preview] ?: @"";
  tools.destination = [[[NSTextField alloc] initWithFrame:NSZeroRect] autorelease];
  tools.destination.placeholderString = @"Absolute file path";
  tools.destination.stringValue = [NSString stringWithUTF8String:destination] ?: @"";
  [tools.destination setAccessibilityLabel:@"Save template as"];
  NSTextField *label = [NSTextField labelWithString:@"Save as"];
  [label setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView *top = stack(NSUserInterfaceLayoutOrientationHorizontal, @[label, tools.destination], 8);
  tools.primary = button(tools, @"Save Template", SAVE_TEMPLATE);
  tools.primary.toolTip = @"Save the reviewed workspace (Return)";
  layout_panel(tools, scroll, top, @[button(tools, @"Cancel", CLOSE), tools.primary]);
  [tools makeFirstResponder:tools.destination];
}

@implementation KiwiCocoaTools
- (void)dealloc {
  [_rows release];
  [_visibleRows release];
  [super dealloc];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  (void)tableView;
  return self.visibleRows.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
  NSTextField *cell = [tableView makeViewWithIdentifier:column.identifier owner:self];
  if (cell == nil) {
    cell = [NSTextField labelWithString:@""];
    cell.identifier = column.identifier;
    cell.lineBreakMode = NSLineBreakByTruncatingTail;
  }
  NSString *field = self.rows[self.visibleRows[row].unsignedIntegerValue][column.identifier.integerValue];
  cell.stringValue = field;
  cell.toolTip = field;
  return cell;
}

- (void)updateSelection {
  BOOL selected = self.table.selectedRow >= 0;
  self.primary.enabled = selected;
  self.secondary.enabled = selected;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
  (void)notification;
  [self updateSelection];
}

- (void)refreshRowsKeepingSelection:(BOOL)keep {
  NSInteger position = self.table.selectedRow;
  NSNumber *selected = keep && position >= 0 && (NSUInteger)position < self.visibleRows.count
    ? self.visibleRows[position] : nil;
  NSMutableArray<NSNumber *> *visible = [NSMutableArray array];
  NSString *query = self.filter.currentEditor.string ?: self.filter.stringValue;
  if (query.length > 256) query = [query substringToIndex:256];
  for (NSUInteger row = 0; row < self.rows.count; ++row) {
    if (query.length == 0) [visible addObject:@(row)];
    else {
      for (NSString *field in self.rows[row]) {
        if ([field localizedCaseInsensitiveContainsString:query]) {
          [visible addObject:@(row)];
          break;
        }
      }
    }
  }
  NSSortDescriptor *sort = self.table.sortDescriptors.firstObject;
  if (sort != nil) {
    NSUInteger column = sort.key.integerValue;
    [visible sortUsingComparator:^NSComparisonResult(NSNumber *left, NSNumber *right) {
      NSString *a = self.rows[left.unsignedIntegerValue][column];
      NSString *b = self.rows[right.unsignedIntegerValue][column];
      NSComparisonResult order = [a localizedCaseInsensitiveCompare:b];
      if (order == NSOrderedSame) return [left compare:right];
      return sort.ascending ? order : -order;
    }];
  }
  self.visibleRows = visible;
  [self.table reloadData];
  NSUInteger row = selected != nil ? [visible indexOfObject:selected] : NSNotFound;
  if (row == NSNotFound) row = 0;
  if (visible.count > 0) [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
  [self updateSelection];
  self.countLabel.stringValue = [NSString stringWithFormat:@"%lu of %lu rows%@%@",
    (unsigned long)visible.count, (unsigned long)self.rows.count,
    self.finished ? @"" : @"  ·  Streaming", self.partial ? @"  ·  Partial" : @""];
}

- (void)tableView:(NSTableView *)tableView sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)old {
  (void)tableView;
  (void)old;
  [self refreshRowsKeepingSelection:YES];
}

- (void)controlTextDidChange:(NSNotification *)notification {
  if (notification.object != self.filter || [(NSTextView *)self.filter.currentEditor hasMarkedText]) return;
  [self refreshRowsKeepingSelection:NO];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)editor doCommandBySelector:(SEL)selector {
  if (control != self.filter || editor.hasMarkedText) return NO;
  if (selector == @selector(moveUp:) || selector == @selector(moveDown:)) {
    if (self.visibleRows.count == 0) return YES;
    NSInteger row = MAX(0, MIN(self.table.selectedRow + (selector == @selector(moveUp:) ? -1 : 1),
                              (NSInteger)self.visibleRows.count - 1));
    [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [self.table scrollRowToVisible:row];
    return YES;
  }
  if (selector == @selector(insertNewline:) && self.kind == BLOCKS) {
    [self emit:OPEN_BLOCK];
    return YES;
  }
  return NO;
}

- (void)openSelectedBlock:(id)sender {
  (void)sender;
  if (self.table.clickedRow >= 0) [self emit:OPEN_BLOCK];
}

- (void)chooseField:(NSPopUpButton *)field {
  NSString *identifier = [NSString stringWithFormat:@"%ld", (long)field.indexOfSelectedItem];
  NSInteger column = [self.table columnWithIdentifier:identifier];
  if (column >= 0) [self.table scrollColumnToVisible:column];
}


- (BOOL)windowShouldClose:(NSWindow *)sender {
  (void)sender;
  [self emit:CLOSE];
  return NO;
}

- (void)say:(NSString *)text {
  self.status.stringValue = text;
  self.status.cell.accessibilityElement = text.length > 0;
  kiwi_say_soon("tools", text.UTF8String);
}

- (void)press:(NSButton *)sender {
  [self emit:(NSUInteger)sender.tag];
}

- (void)emit:(NSUInteger)action {
  if (self.callback == NULL) return;
  NSString *value = nil;
  uint32_t row = 0, column = 0;
  if (action == OPEN_BLOCK || action == COPY_FIELD || action == COPY_ROW) {
    NSInteger selected = self.table.selectedRow;
    if (selected < 0 || (NSUInteger)selected >= self.visibleRows.count) return;
    row = self.visibleRows[selected].unsignedIntValue + 1;
    column = self.field == nil ? 1 : (uint32_t)(self.field.indexOfSelectedItem + 1);
  }
  if (action == INSERT || action == RUN) {
    if (self.draft.hasMarkedText) return;
    value = self.draft.string;
  } else if (action == SAVE_TEMPLATE) {
    NSTextView *editor = (NSTextView *)self.destination.currentEditor;
    if (editor.hasMarkedText) return;
    value = editor.string ?: self.destination.stringValue;
    if ([value lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 4096) {
      [self say:@"File path is too long"];
      return;
    }
  }
  // Actions may synchronously replace or close this panel.
  [[self retain] autorelease];
  self.callback((uint32_t)action, row, column, value.UTF8String, [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
}

- (BOOL)textView:(NSTextView *)view shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)replacement {
  size_t current = [view.string lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
  size_t removed = [[view.string substringWithRange:range] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
  size_t added = [replacement lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
  if (current - removed + added > MAX_DRAFT_BYTES) {
    [self say:@"Draft is limited to 8 KiB"];
    return NO;
  }
  return YES;
}

- (void)textDidChange:(NSNotification *)notification {
  (void)notification;
  [self say:@""];
}

- (BOOL)routeKey:(NSEvent *)event {
  NSTextView *fieldEditor = (NSTextView *)(self.filter ?: self.destination).currentEditor;
  if (event.type != NSEventTypeKeyDown || self.draft.hasMarkedText || fieldEditor.hasMarkedText) return NO;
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
  if (self.kind == BLOCKS && (event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter)) {
    [self emit:OPEN_BLOCK];
    return YES;
  }
  if (self.kind == TEMPLATE && (event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter)
      && (self.firstResponder == fieldEditor || (flags & NSEventModifierFlagCommand))) {
    [self emit:SAVE_TEMPLATE];
    return YES;
  }
  if (!(flags & NSEventModifierFlagCommand)) return NO;
  NSString *key = event.charactersIgnoringModifiers.lowercaseString;
  if (self.filter != nil && [key isEqualToString:@"f"]) return [self makeFirstResponder:self.filter];
  if (self.kind == RESULTS && [key isEqualToString:@"s"] && self.field.indexOfSelectedItem >= 0) {
    NSString *column = [NSString stringWithFormat:@"%ld", (long)self.field.indexOfSelectedItem];
    self.table.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:column ascending:YES]];
    return YES;
  }
  if (self.kind == RESULTS && [key isEqualToString:@"c"]) {
    BOOL row = (flags & NSEventModifierFlagShift) != 0;
    if (row || fieldEditor.selectedRange.length == 0) {
      [self emit:row ? COPY_ROW : COPY_FIELD];
      return YES;
    }
  }
  NSTextView *editor = self.draft ?: fieldEditor;
  if (editor == nil || self.firstResponder != editor) return NO;
  if ([key isEqualToString:@"a"]) [editor selectAll:nil];
  else if ([key isEqualToString:@"c"]) [editor copy:nil];
  else if ([key isEqualToString:@"v"]) [editor paste:nil];
  else if ([key isEqualToString:@"x"]) [editor cut:nil];
  else return NO;
  return YES;
}

- (void)sendEvent:(NSEvent *)event {
  if (![self routeKey:event]) [super sendEvent:event];
}
@end

static KiwiCocoaTools *make_tools(int kind, const char *const *columns, size_t count, KiwiCocoaToolsAction callback) {
  BOOL compose = kind == EDIT;
  KiwiCocoaTools *tools = [[[KiwiCocoaTools alloc] initWithContentRect:NSMakeRect(0, 0, compose ? 540 : 660, compose ? 330 : 400)
    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
    backing:NSBackingStoreBuffered defer:NO] autorelease];
  tools.releasedWhenClosed = NO;
  tools.title = @[@"Compose Command", @"Command Blocks", @"Result Table", @"Save Workspace Template"][kind - EDIT];
  tools.minSize = NSMakeSize(440, 230);
  tools.delegate = tools;
  tools.kind = kind;
  tools.callback = callback;
  tools.status = [NSTextField labelWithString:@""];
  tools.status.cell.accessibilityElement = NO;  // until it says something
  tools.status.textColor = NSColor.secondaryLabelColor;
  if (compose) build_composer(tools);
  else if (kind == TEMPLATE) build_template(tools, columns[0], columns[1]);
  else build_table(tools, columns, count);
  return tools;
}

int kiwi_cocoa_tools_show(GLFWwindow *window, int kind, const char *const *columns, size_t count, KiwiCocoaToolsAction callback) {
  if (kind < EDIT || kind > TEMPLATE || callback == NULL) return 0;
  if ((kind == EDIT && count != 0) || (kind != EDIT && (columns == NULL || count == 0 || count > MAX_COLUMNS))) return 0;
  if (kind == TEMPLATE && (count != 2 || columns[0] == NULL || columns[1] == NULL)) return 0;
  @autoreleasepool {
    NSWindow *owner = owner_window(window);
    if (owner == nil || tools_for(owner) != nil) return 0;
    KiwiCocoaTools *tools = make_tools(kind, columns, count, callback);
    tools.appearance = owner.effectiveAppearance; // the window's theme can differ from the system's
    objc_setAssociatedObject(owner, &tools_key, tools, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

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

// The content of a panel for the checks, which never show it. The panel stays around.
NSView *kiwi_cocoa_tools_sample(int kind) {
  @autoreleasepool {
    const char *columns[] = { kind == TEMPLATE ? "2 panes\n  make watch" : "Command", kind == TEMPLATE ? "/tmp/work.json" : "Exit", "Output" };
    KiwiCocoaTools *tools = [make_tools(kind, columns, kind == EDIT ? 0 : kind == TEMPLATE ? 2 : 3, NULL) retain];
    if (tools.table != nil) {
      [tools.rows addObjectsFromArray:@[@[@"make test", @"2", @"1 test failed"], @[@"git status --short --branch", @"0", @"## main"]]];
      [tools refreshRowsKeepingSelection:NO];
    }
    if (kind == EDIT) tools.draft.string = @"for file in *.lua; do\n  luac -p \"$file\"\ndone";
    return tools.contentView;
  }
}

void kiwi_cocoa_tools_rows(GLFWwindow *window, const char *const *cells, size_t count, int finished, int partial) {
  @autoreleasepool {
    KiwiCocoaTools *tools = tools_for(owner_window(window));
    NSUInteger width = tools.table.numberOfColumns;
    if (width == 0 || count > MAX_ROWS - tools.rows.count || (count != 0 && cells == NULL)) return;
    for (size_t row = 0; row < count; ++row) {
      NSMutableArray<NSString *> *fields = [NSMutableArray arrayWithCapacity:width];
      for (NSUInteger column = 0; column < width; ++column)
        [fields addObject:[NSString stringWithUTF8String:cells[row * width + column]] ?: @""];
      [tools.rows addObject:fields];
    }
    tools.finished = finished != 0;
    tools.partial = partial != 0;
    [tools refreshRowsKeepingSelection:YES];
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
    [tools say:[NSString stringWithUTF8String:status] ?: @""];
  }
}

BOOL kiwi_cocoa_tools_edit_action(NSWindow *window, SEL selector) {
  KiwiCocoaTools *tools = [window isKindOfClass:KiwiCocoaTools.class]
    ? (KiwiCocoaTools *)window : tools_for(window);
  if (tools == nil || !tools.visible) return NO;
  NSTextView *editor = (NSTextView *)tools.filter.currentEditor;
  if (selector == @selector(copy:) && tools.kind == RESULTS && editor.selectedRange.length == 0) {
    [tools emit:COPY_FIELD];
  } else if (selector != NULL) {
    [tools.firstResponder tryToPerform:selector with:window];
  } else if (tools.filter != nil) {
    [tools makeFirstResponder:tools.filter];
  }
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
    NSTextView *editor = tools.draft ?: (NSTextView *)(tools.filter ?: tools.destination).currentEditor;
    if ([verb isEqualToString:@"review"]) return tools.review != nil && !tools.review.editable && [tools.review.string containsString:text];
    if ([verb isEqualToString:@"focus"]) return editor != nil && tools.firstResponder == editor;
    if ([verb isEqualToString:@"text"]) return [editor.string isEqualToString:text];
    if ([verb isEqualToString:@"count"]) return [tools.countLabel.stringValue isEqualToString:text];
    if ([verb isEqualToString:@"row"]) {
      NSInteger row = tools.table.selectedRow;
      return row >= 0 && [tools.rows[tools.visibleRows[row].unsignedIntegerValue][0] isEqualToString:text];
    }
    if ([verb isEqualToString:@"field"]) {
      NSInteger selected = text.integerValue - 1;
      if (selected < 0 || selected >= tools.field.numberOfItems) return 0;
      [tools.field selectItemAtIndex:selected];
      [tools chooseField:tools.field];
      return 1;
    }
    if ([verb isEqualToString:@"select-all"]) { [editor selectAll:nil]; return editor != nil; }
    if ([verb isEqualToString:@"compose"]) {
      [editor setMarkedText:text selectedRange:NSMakeRange(text.length, 0) replacementRange:NSMakeRange(NSNotFound, 0)];
      if (!editor.hasMarkedText) return 0;
      [editor insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
      return !editor.hasMarkedText;
    }
    if ([verb isEqualToString:@"paste"]) {
      NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
      [board setString:text forType:NSPasteboardTypeString];
      BOOL pasted = [editor readSelectionFromPasteboard:board];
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
    } else if ([verb isEqualToString:@"down"]) { key = kVK_DownArrow; text = [NSString stringWithFormat:@"%C", (unichar)NSDownArrowFunctionKey]; }
    else if ([verb isEqualToString:@"sort"]) { key = kVK_ANSI_S; text = @"s"; flags = NSEventModifierFlagCommand; }
    else if ([verb isEqualToString:@"copy-row"]) { key = kVK_ANSI_C; text = @"c"; flags = NSEventModifierFlagCommand | NSEventModifierFlagShift; }
    else if ([verb isEqualToString:@"type"]) key = kVK_ANSI_A;
    else return 0;
    [tools sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags
                                    timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:tools.windowNumber
                                      context:nil characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:key]];
    return 1;
  }
}
