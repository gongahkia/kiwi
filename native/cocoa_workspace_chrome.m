#define GLFW_EXPOSE_NATIVE_COCOA
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <GLFW/glfw3.h>
#include <GLFW/glfw3native.h>
#include <math.h>
#include <stdint.h>

extern int kiwi_display(int which);  // native/display.swift
extern void kiwi_say_soon(const char *topic, const char *text);
@protocol KiwiRestyled <NSObject>
- (void)kiwiRestyle;
@end
extern void kiwi_cocoa_accessibility_set_chrome(NSView *view, NSView *chrome);

typedef int (*KiwiCocoaChromeAction)(int kind, int id, int action, double x, double y);
typedef struct {
  int region, state, y;
  const char *label;
} KiwiCocoaMapMark;
typedef struct {
  int kind, id, x, y, width, height;
  double value, upper, page;
  const char *label;
  const KiwiCocoaMapMark *marks;
  int mark_count;
} KiwiCocoaChromeItem;

enum { SCROLLBAR = 1, VERTICAL_DIVIDER, HORIZONTAL_DIVIDER, HINT, COMMAND_MAP, PROGRESS };
enum { MARK_QUIET = 0, MARK_FAILED, MARK_RUNNING };
enum { VALUE = 0, PRESS, DRAG, RELEASE, CANCEL };
enum { MAX_CONTROLS = 512 };

@interface KiwiCocoaChrome : NSView
@property(nonatomic, assign) KiwiCocoaChromeAction callback;
@property(nonatomic, retain) NSMutableDictionary<NSNumber *, NSView *> *controls;
- (void)selectHint:(NSButton *)button;
@end

@implementation KiwiCocoaChrome
- (BOOL)isFlipped { return YES; }

- (NSView *)hitTest:(NSPoint)point {
  NSView *view = [super hitTest:point];
  return view == self ? nil : view;
}

- (void)scrollWheel:(NSEvent *)event { [self.superview scrollWheel:event]; }

- (void)selectHint:(NSButton *)button {
  if (self.callback != NULL) self.callback(HINT, (int)button.tag, VALUE, 0, 0);
}

- (void)dealloc {
  [_controls release];
  [super dealloc];
}
@end

@interface KiwiCocoaDivider : NSView
@property(nonatomic, assign) int kind;
@property(nonatomic, assign) int controlID;
@property(nonatomic, assign) BOOL dragging;
@property(nonatomic, assign) NSPoint offset;
- (void)route:(NSEvent *)event phase:(int)phase;
@end

@implementation KiwiCocoaDivider
- (void)drawRect:(NSRect)dirty {
  NSRect bounds = self.bounds;
  NSRect line = self.kind == VERTICAL_DIVIDER
    ? NSMakeRect(NSMidX(bounds), NSMinY(bounds), 1, NSHeight(bounds))
    : NSMakeRect(NSMinX(bounds), NSMidY(bounds), NSWidth(bounds), 1);
  [kiwi_display(2) ? [NSColor.labelColor colorWithAlphaComponent:0.65] : NSColor.separatorColor setFill];
  NSRectFill(NSIntersectionRect(line, dirty));
}

- (void)resetCursorRects {
  NSCursor *cursor = self.kind == VERTICAL_DIVIDER ? NSCursor.resizeLeftRightCursor : NSCursor.resizeUpDownCursor;
  [self addCursorRect:self.bounds cursor:cursor];
}

- (void)route:(NSEvent *)event phase:(int)phase {
  KiwiCocoaChrome *chrome = (KiwiCocoaChrome *)self.superview;
  KiwiCocoaChromeAction callback = chrome.callback;
  if (callback == NULL) return;
  NSPoint point = [chrome convertPoint:event.locationInWindow fromView:nil];
  if (phase == PRESS) {
    self.offset = NSMakePoint(NSMidX(self.frame) - point.x, NSMidY(self.frame) - point.y);
  }
  BOOL consumed = callback(self.kind, self.controlID, phase, point.x + self.offset.x, point.y + self.offset.y);
  if (phase == PRESS) self.dragging = consumed;
  else if (phase == RELEASE) self.dragging = NO;
}

- (void)mouseDown:(NSEvent *)event { [self route:event phase:PRESS]; }
- (void)mouseDragged:(NSEvent *)event { if (self.dragging) [self route:event phase:DRAG]; }
- (void)mouseUp:(NSEvent *)event { if (self.dragging) [self route:event phase:RELEASE]; }
@end

// 1 when the system keeps scroll bars visible, so text must not sit under them.
// With the "Automatic" setting AppKit first answers "overlay" and corrects it
// from the run loop once it has looked for a mouse, usually within 50 ms. If it
// has not by then, keep the bar's room free for up to a second: a grid that
// grows under a new shell is harmless, one that shrinks garbles its first
// prompt. Macs whose bars do fade are remembered and skip that later resize.
int kiwi_cocoa_scrollers_stay_visible(void) {
  static BOOL settled = NO, fades = NO;
  static CFAbsoluteTime started = 0;
  NSString *const key = @"KiwiScrollBarsFade";
  NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
  if (started == 0) {
    started = CFAbsoluteTimeGetCurrent();
    NSString *setting = [defaults stringForKey:@"AppleShowScrollBars"];
    settled = [setting isEqualToString:@"Always"] || [setting isEqualToString:@"WhenScrolling"];
    fades = !settled && [defaults boolForKey:key];
    while (!settled && NSScroller.preferredScrollerStyle != NSScrollerStyleLegacy && CFAbsoluteTimeGetCurrent() < started + 0.05)
      CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
  }
  if (NSScroller.preferredScrollerStyle == NSScrollerStyleLegacy) {
    if (fades) [defaults removeObjectForKey:key];
    fades = NO;
    settled = YES;
    return 1;
  }
  if (settled || fades) return 0;
  if (CFAbsoluteTimeGetCurrent() < started + 1) return 1;
  settled = fades = YES;
  [defaults setBool:YES forKey:key];
  return 0;
}

@interface KiwiCocoaScrollback : NSScroller
@property(nonatomic, assign) int controlID;
@property(nonatomic, assign) double maximum;
@property(nonatomic, assign) CGFloat knobOffset;
@property(nonatomic, assign) BOOL dragging;
- (void)changed:(id)sender;
- (void)trackPoint:(NSPoint)point;
- (void)reveal;
@end

@implementation KiwiCocoaScrollback {
  BOOL hovering;
}
- (BOOL)acceptsFirstResponder { return NO; }
- (void)scrollWheel:(NSEvent *)event { [self.superview scrollWheel:event]; }

// Follow the system scroll bar setting. With overlay scrollers the bar appears while the
// position changes or the pointer is over it and then fades, as in NSScrollView.
- (BOOL)overlay { return NSScroller.preferredScrollerStyle == NSScrollerStyleOverlay; }

// An overlay bar lies over text, so it draws only a thumb, in a gray that shows
// on light and dark terminals. Outside an NSScrollView, AppKit would fill the
// track with an opaque color and draw the thumb for the window's appearance.
- (BOOL)isOpaque { return !self.overlay && [super isOpaque]; }
- (void)drawRect:(NSRect)rect {
  if (!self.overlay) {
    [super drawRect:rect];
    return;
  }
  NSRect knob = [self rectForPart:NSScrollerKnob];
  if (NSIsEmptyRect(knob)) return;
  const CGFloat width = hovering || self.dragging ? 9 : 6;
  knob = NSMakeRect(NSMaxX(self.bounds) - width - 2, NSMinY(knob) + 1, width, fmax(width, NSHeight(knob) - 2));
  [[NSColor colorWithWhite:0.55 alpha:kiwi_display(2) ? 1 : 0.75] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:knob xRadius:width / 2 yRadius:width / 2] fill];
}

// AppKit repaints only where its own, narrower thumb was.
- (void)setDoubleValue:(double)value {
  [super setDoubleValue:value];
  self.needsDisplay = YES;
}
- (void)setKnobProportion:(CGFloat)proportion {
  [super setKnobProportion:proportion];
  self.needsDisplay = YES;
}

- (void)applyPreferredStyle {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fade) object:nil];
  self.scrollerStyle = NSScroller.preferredScrollerStyle;
  self.alphaValue = self.overlay ? 0 : 1;
}

- (void)preferredStyleChanged:(NSNotification *)notification {
  (void)notification;
  [self applyPreferredStyle];
  glfwPostEmptyEvent();  // the grid reserves room for bars that stay visible
}

- (void)reveal {
  if (!self.overlay) return;
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fade) object:nil];
  self.alphaValue = 1;
  if (!hovering && !self.dragging) [self performSelector:@selector(fade) withObject:nil afterDelay:1.0];
}

- (void)fade {
  if (!self.overlay || hovering || self.dragging) return;
  if (kiwi_display(0)) {
    self.alphaValue = 0;
    return;
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
    context.duration = 0.3;
    self.animator.alphaValue = 0;
  } completionHandler:nil];
}

- (void)updateTrackingAreas {
  for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
  NSTrackingAreaOptions options = NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow |
                                  NSTrackingInVisibleRect;
  [self addTrackingArea:[[[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self
                                                     userInfo:nil] autorelease]];
  [super updateTrackingAreas];
}

- (void)mouseEntered:(NSEvent *)event {
  (void)event;
  hovering = YES;
  self.needsDisplay = YES;
  [self reveal];
}

- (void)mouseExited:(NSEvent *)event {
  (void)event;
  hovering = NO;
  self.needsDisplay = YES;
  [self reveal];
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  [center removeObserver:self name:NSPreferredScrollerStyleDidChangeNotification object:nil];
  if (self.window == nil) {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fade) object:nil];
    return;
  }
  [center addObserver:self selector:@selector(preferredStyleChanged:)
                 name:NSPreferredScrollerStyleDidChangeNotification object:nil];
  [self applyPreferredStyle];
}

- (void)dealloc {
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  [NSNotificationCenter.defaultCenter removeObserver:self];
  [super dealloc];
}

- (void)changed:(id)sender {
  (void)sender;
  KiwiCocoaChrome *chrome = (KiwiCocoaChrome *)self.superview;
  if (chrome.callback != NULL) chrome.callback(SCROLLBAR, self.controlID, VALUE, self.doubleValue * self.maximum, 0);
}

// AppKit draws the scroller. Handle tracking with ordinary window events so
// each drag can return to the terminal's render loop before the mouse is up.
- (void)trackPoint:(NSPoint)point {
  NSRect slot = [self rectForPart:NSScrollerKnobSlot];
  NSRect knob = [self rectForPart:NSScrollerKnob];
  CGFloat travel = NSHeight(slot) - NSHeight(knob);
  if (travel <= 0 || self.maximum <= 0) return;
  CGFloat position = self.isFlipped ? point.y - NSMinY(slot) : NSMaxY(slot) - point.y;
  self.doubleValue = fmin(1, fmax(0, (position - self.knobOffset) / travel));
  [self changed:self];
}

- (void)mouseDown:(NSEvent *)event {
  NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
  NSRect knob = [self rectForPart:NSScrollerKnob];
  BOOL onKnob = NSPointInRect(point, knob);
  self.knobOffset = onKnob
    ? (self.isFlipped ? point.y - NSMinY(knob) : NSMaxY(knob) - point.y)
    : NSHeight(knob) / 2;
  self.dragging = YES;
  if (!onKnob) [self trackPoint:point];
}
- (void)mouseDragged:(NSEvent *)event {
  if (self.dragging) [self trackPoint:[self convertPoint:event.locationInWindow fromView:nil]];
}
- (void)mouseUp:(NSEvent *)event { (void)event; self.dragging = NO; [self reveal]; }
@end

// A mark for each command beside the text. A plain view that AppKit repaints by
// itself, so a new mark or a tooltip never redraws the terminal.
@interface KiwiCocoaCommandMap : NSView
@property(nonatomic, assign) int controlID;
- (void)setMarks:(const KiwiCocoaMapMark *)items count:(int)count;
- (NSInteger)markNear:(NSPoint)point;
- (NSInteger)markForRegion:(int)region;
- (NSRect)rectOfMark:(NSInteger)index;
@end

typedef struct { int region, state, y; } KiwiCocoaMark;

@implementation KiwiCocoaCommandMap {
  NSData *marks;
  NSArray<NSString *> *labels;
}
- (BOOL)isFlipped { return YES; }
- (void)scrollWheel:(NSEvent *)event { [self.superview scrollWheel:event]; }

- (void)dealloc {
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  [self removeAllToolTips];
  [marks release];
  [labels release];
  [super dealloc];
}

- (void)setMarks:(const KiwiCocoaMapMark *)items count:(int)count {
  NSMutableData *next = [NSMutableData dataWithLength:(NSUInteger)count * sizeof(KiwiCocoaMark)];
  NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
  KiwiCocoaMark *values = next.mutableBytes;
  for (int index = 0; index < count; ++index) {
    values[index] = (KiwiCocoaMark){ items[index].region, items[index].state, items[index].y };
    [names addObject:(items[index].label != NULL ? [NSString stringWithUTF8String:items[index].label] : nil) ?: @""];
  }
  BOOL moved = ![marks isEqualToData:next];
  if (!moved && [labels isEqualToArray:names]) return;  // scrolling sends the same marks again
  [marks release];
  marks = [next copy];
  [labels release];
  labels = [names copy];
  if (moved) self.needsDisplay = YES;
  [self refreshPointerAreasLater];
}

- (void)setFrameSize:(NSSize)size {
  BOOL changed = !NSEqualSizes(size, self.frame.size);
  [super setFrameSize:size];
  if (changed) [self refreshPointerAreasLater];
}

// Tooltip and cursor areas are one object per mark, so wait until output stops moving the marks.
- (void)refreshPointerAreasLater {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshPointerAreas) object:nil];
  [self performSelector:@selector(refreshPointerAreas) withObject:nil afterDelay:0.25];
}

- (void)refreshPointerAreas {
  [self removeAllToolTips];
  for (NSUInteger index = 0; index < labels.count; ++index) {
    [self addToolTipRect:[self areaOfMark:(NSInteger)index] owner:self userData:NULL];
  }
  [self.window invalidateCursorRectsForView:self];
}

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
  (void)view; (void)tag; (void)data;
  NSInteger index = [self markNear:point];
  return index < 0 ? @"" : labels[(NSUInteger)index];
}

- (void)resetCursorRects {
  for (NSUInteger index = 0; index < labels.count; ++index) {
    [self addCursorRect:[self areaOfMark:(NSInteger)index] cursor:NSCursor.pointingHandCursor];
  }
}

// Failed and running marks are also wider, so they do not depend on color alone.
- (NSRect)rectOfMark:(NSInteger)index {
  const KiwiCocoaMark *mark = (const KiwiCocoaMark *)marks.bytes + index;
  CGFloat width = mark->state == MARK_QUIET ? 3 : 6;
  return NSMakeRect(1, mark->y, width, 3);
}

// The full width and height of the mark's step, for the pointer.
- (NSRect)areaOfMark:(NSInteger)index {
  return NSMakeRect(0, NSMinY([self rectOfMark:index]) - 0.5, NSWidth(self.bounds), 4);
}

- (NSInteger)markNear:(NSPoint)point {
  NSInteger nearest = -1;
  CGFloat distance = 4;  // a mark is small, so a click may miss by a little
  for (NSUInteger index = 0; index < labels.count; ++index) {
    CGFloat away = fabs(point.y - NSMidY([self rectOfMark:(NSInteger)index]));
    if (away < distance) { distance = away; nearest = (NSInteger)index; }
  }
  return nearest;
}

- (NSInteger)markForRegion:(int)region {
  const KiwiCocoaMark *values = marks.bytes;
  for (NSUInteger index = 0; index < labels.count; ++index) {
    if (region > 0 ? values[index].region == region : values[index].state == MARK_FAILED) return (NSInteger)index;
  }
  return -1;
}

- (void)drawRect:(NSRect)dirty {
  const KiwiCocoaMark *values = marks.bytes;
  for (NSUInteger index = 0; index < labels.count; ++index) {
    NSRect rect = [self rectOfMark:(NSInteger)index];
    if (!NSIntersectsRect(rect, dirty)) continue;
    // The gray of the scroll bar's thumb, which shows on light and dark terminals.
    NSColor *color = values[index].state == MARK_FAILED ? NSColor.systemRedColor
      : values[index].state == MARK_RUNNING ? NSColor.systemBlueColor : [NSColor colorWithWhite:0.55 alpha:kiwi_display(2) ? 1 : 0.75];
    [color setFill];
    if (values[index].state == MARK_RUNNING && kiwi_display(3)) {  // two dots, not a line: it still runs
      [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMinX(rect), NSMinY(rect), 2.5, 3)] fill];
      [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMinX(rect) + 3.5, NSMinY(rect), 2.5, 3)] fill];
      continue;
    }
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:1.5 yRadius:1.5] fill];
  }
}

// Only the marks take clicks; the space between them behaves like the window's padding.
- (NSView *)hitTest:(NSPoint)point {
  if (!NSPointInRect(point, self.frame)) return nil;
  return [self markNear:[self convertPoint:point fromView:self.superview]] < 0 ? nil : self;
}

- (void)mouseDown:(NSEvent *)event {
  KiwiCocoaChrome *chrome = (KiwiCocoaChrome *)self.superview;
  NSInteger index = [self markNear:[self convertPoint:event.locationInWindow fromView:nil]];
  if (index < 0 || chrome.callback == NULL) return;
  chrome.callback(COMMAND_MAP, self.controlID, VALUE, ((const KiwiCocoaMark *)marks.bytes)[index].region, 0);
}
- (void)mouseUp:(NSEvent *)event { (void)event; }
- (void)mouseDragged:(NSEvent *)event { (void)event; }
@end

// A program's progress along the top of its pane. Core Animation moves the
// segment by itself, so waiting costs the terminal nothing.
@interface KiwiCocoaProgress : NSView <KiwiRestyled>
- (void)show:(int)state percent:(double)percent;
@end

@implementation KiwiCocoaProgress {
  CALayer *track, *fill;
  CAShapeLayer *gaps;
  int state;
  double percent;
}
- (id)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (self == nil) return nil;
  self.wantsLayer = YES;
  self.layer.masksToBounds = YES;
  track = [CALayer layer];
  fill = [CALayer layer];
  gaps = [CAShapeLayer layer];
  fill.anchorPoint = CGPointMake(0, 0.5);
  [self.layer addSublayer:track];
  [self.layer addSublayer:fill];
  [self.layer addSublayer:gaps];
  [self setAccessibilityElement:YES];
  [self setAccessibilityRole:NSAccessibilityProgressIndicatorRole];
  [self setAccessibilityLabel:@"Program progress"];
  return self;
}
- (void)kiwiRestyle { if (state != 0) [self place]; }

- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }

- (void)place {
  BOOL still = kiwi_display(0);
  NSRect bounds = self.bounds;
  CGFloat width = NSWidth(bounds), middle = NSMidY(bounds);
  BOOL moving = state == 1 && percent < 0;
  __block NSColor *color = nil;
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    NSColor *named = state == 2 ? NSColor.systemRedColor : state == 3 ? NSColor.systemOrangeColor : NSColor.controlAccentColor;
    color = [named colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: named;
  }];
  CGFloat length = moving && !still ? MIN(width * 0.3, 240) : percent < 0 ? width : width * percent / 100;
  [CATransaction begin];
  [CATransaction setDisableActions:still || fill.bounds.size.width == 0 || moving];
  [CATransaction setAnimationDuration:0.25];
  track.opacity = kiwi_display(2) ? 0.5 : 0.22;
  track.backgroundColor = fill.backgroundColor = color.CGColor;
  gaps.path = NULL;
  if (kiwi_display(3) && (state == 2 || state == 3)) {  // dashes for waiting, dots for failed, a whole line while it works
    CGMutablePathRef cuts = CGPathCreateMutable();
    CGFloat step = state == 2 ? 6 : 18;
    for (CGFloat x = step - 3; x < width; x += step) CGPathAddRect(cuts, NULL, CGRectMake(x, 0, 3, NSHeight(bounds)));
    gaps.path = cuts;
    CGPathRelease(cuts);
    gaps.fillColor = NSColor.windowBackgroundColor.CGColor;
  }
  track.frame = bounds;
  fill.bounds = CGRectMake(0, 0, length, NSHeight(bounds));
  fill.position = CGPointMake(0, middle);
  fill.cornerRadius = moving && !still ? NSHeight(bounds) / 2 : 0;
  fill.opacity = moving && still ? 0.6 : state == 3 ? 0.7 : 1; // no movement: a steady line
  [CATransaction commit];
  [fill removeAnimationForKey:@"travel"];
  if (moving && !still) {
    CABasicAnimation *travel = [CABasicAnimation animationWithKeyPath:@"position.x"];
    travel.fromValue = @0;
    travel.toValue = @(width - length);
    travel.duration = 1.1;
    travel.autoreverses = YES;
    travel.repeatCount = HUGE_VALF;
    travel.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [fill addAnimation:travel forKey:@"travel"];
  }
}

- (void)setFrameSize:(NSSize)size {
  BOOL changed = !NSEqualSizes(size, self.frame.size);
  [super setFrameSize:size];
  if (changed && state != 0) [self place];
}
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; if (self.window != nil && state != 0) [self place]; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; if (state != 0) [self place]; }

- (void)show:(int)next percent:(double)value {
  if (state == next && percent == value) return;
  state = next;
  percent = value;
  [self setAccessibilityValue:value >= 0 ? @(value / 100) : nil];
  [self setAccessibilityLabel:next == 2 ? @"Program failed" : next == 3 ? @"Program waiting" : @"Program progress"];
  [self setAccessibilityValueDescription:value >= 0 ? [NSString stringWithFormat:@"%.0f percent", value] : @"no percentage"];
  [self place];
}
@end

static char chrome_key;

static NSView *control_for(KiwiCocoaChrome *chrome, const KiwiCocoaChromeItem *item) {
  if (item->kind == SCROLLBAR) {
    KiwiCocoaScrollback *scroller = [[[KiwiCocoaScrollback alloc] initWithFrame:NSMakeRect(0, 0, 14, 100)] autorelease];
    scroller.controlID = item->id;
    scroller.scrollerStyle = NSScroller.preferredScrollerStyle;
    scroller.controlSize = NSControlSizeSmall;
    scroller.enabled = YES;
    scroller.target = scroller;
    scroller.action = @selector(changed:);
    [scroller setAccessibilityLabel:@"Terminal scrollback"];
    return scroller;
  }
  if (item->kind == COMMAND_MAP) {
    KiwiCocoaCommandMap *map = [[[KiwiCocoaCommandMap alloc] initWithFrame:NSZeroRect] autorelease];
    map.controlID = item->id;
    [map setAccessibilityElement:NO];  // Previous and Next Prompt reach the same places
    return map;
  }
  if (item->kind == PROGRESS) return [[[KiwiCocoaProgress alloc] initWithFrame:NSZeroRect] autorelease];
  if (item->kind == HINT) {
    NSButton *hint = [NSButton buttonWithTitle:@"" target:chrome action:@selector(selectHint:)];
    hint.tag = item->id;
    hint.bezelStyle = NSBezelStyleInline;
    hint.font = [NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightSemibold];
    hint.refusesFirstResponder = YES;
    return hint;
  }
  KiwiCocoaDivider *divider = [[[KiwiCocoaDivider alloc] initWithFrame:NSZeroRect] autorelease];
  divider.kind = item->kind;
  divider.controlID = item->id;
  [divider setAccessibilityElement:NO];
  return divider;
}

static void cancel_divider(KiwiCocoaChrome *chrome, NSView *control) {
  if (![control isKindOfClass:KiwiCocoaDivider.class]) return;
  KiwiCocoaDivider *divider = (KiwiCocoaDivider *)control;
  if (divider.dragging && chrome.callback != NULL) chrome.callback(divider.kind, divider.controlID, CANCEL, 0, 0);
  divider.dragging = NO;
}

static NSNumber *place_control(KiwiCocoaChrome *chrome, const KiwiCocoaChromeItem *item) {
  NSNumber *key = @(((uint64_t)item->kind << 32) | (uint32_t)item->id);
  NSView *control = chrome.controls[key];
  if (control == nil) {
    control = control_for(chrome, item);
    chrome.controls[key] = control;
    [chrome addSubview:control positioned:item->kind == HINT ? NSWindowAbove : NSWindowBelow relativeTo:nil];
  }
  control.frame = NSMakeRect(item->x, item->y, item->width, item->height);
  if (item->kind == SCROLLBAR) {
    KiwiCocoaScrollback *scroller = (KiwiCocoaScrollback *)control;
    scroller.maximum = fmax(0, item->upper - item->page);
    scroller.knobProportion = item->upper > 0 ? fmin(1, fmax(0, item->page / item->upper)) : 1;
    double value = scroller.maximum > 0 ? fmin(1, fmax(0, item->value / scroller.maximum)) : 0;
    if (!scroller.dragging && value != scroller.doubleValue) {
      scroller.doubleValue = value;
      [scroller reveal];
    }
  } else if (item->kind == COMMAND_MAP) {
    [(KiwiCocoaCommandMap *)control setMarks:item->marks count:item->marks != NULL ? item->mark_count : 0];
  } else if (item->kind == PROGRESS) {
    [(KiwiCocoaProgress *)control show:(int)item->upper percent:item->value];
  } else if (item->kind == HINT) {
    NSButton *hint = (NSButton *)control;
    hint.title = item->label != NULL ? [NSString stringWithUTF8String:item->label] ?: @"" : @"";
    hint.contentTintColor = item->value != 0 ? NSColor.controlAccentColor : NSColor.labelColor;
    NSString *name = [NSString stringWithFormat:@"Hint %@", hint.title], *help = [NSString stringWithFormat:@"Press %@", hint.title];
    hint.accessibilityLabel = hint.cell.accessibilityLabel = name;
    hint.accessibilityHelp = hint.cell.accessibilityHelp = help;
  }
  return key;
}

void kiwi_cocoa_workspace_chrome(GLFWwindow *window, const KiwiCocoaChromeItem *items, size_t count,
                                KiwiCocoaChromeAction callback) {
  @autoreleasepool {
    if (window == NULL || count > MAX_CONTROLS || (count > 0 && (items == NULL || callback == NULL))) return;
    NSView *content = glfwGetCocoaView(window);
    if (content == nil) return;
    KiwiCocoaChrome *chrome = objc_getAssociatedObject(content, &chrome_key);
    if (count == 0) {
      if (chrome == nil) return;
      if (callback == NULL) chrome.callback = NULL;
      for (NSView *control in chrome.controls.allValues) cancel_divider(chrome, control);
      chrome.callback = NULL;
      kiwi_cocoa_accessibility_set_chrome(content, nil);
      [chrome removeFromSuperview];
      objc_setAssociatedObject(content, &chrome_key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      return;
    }
    if (chrome == nil) {
      chrome = [[[KiwiCocoaChrome alloc] initWithFrame:content.bounds] autorelease];
      chrome.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
      chrome.controls = [NSMutableDictionary dictionary];
      [chrome setAccessibilityElement:YES];
      [chrome setAccessibilityRole:NSAccessibilityGroupRole];
      [chrome setAccessibilityLabel:@"Terminal controls"];
      [content addSubview:chrome positioned:NSWindowBelow relativeTo:nil];
      objc_setAssociatedObject(content, &chrome_key, chrome, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      kiwi_cocoa_accessibility_set_chrome(content, chrome);
    }
    chrome.callback = callback;
    NSMutableSet<NSNumber *> *seen = [NSMutableSet setWithCapacity:count];
    for (size_t index = 0; index < count; ++index) {
      const KiwiCocoaChromeItem *item = &items[index];
      if (item->kind < SCROLLBAR || item->kind > PROGRESS || item->id <= 0 || item->width <= 0 || item->height <= 0) continue;
      [seen addObject:place_control(chrome, item)];
    }
    for (NSNumber *key in chrome.controls.allKeys) {
      if ([seen containsObject:key]) continue;
      NSView *control = chrome.controls[key];
      cancel_divider(chrome, control);
      [control removeFromSuperview];
      [chrome.controls removeObjectForKey:key];
    }
  }
}

// Every control beside the text, for the checks, in no window. The caller keeps it.
NSView *kiwi_cocoa_chrome_sample(void) {
  @autoreleasepool {
    KiwiCocoaChrome *chrome = [[KiwiCocoaChrome alloc] initWithFrame:NSMakeRect(0, 0, 420, 150)];
    [chrome setAccessibilityElement:YES];
    [chrome setAccessibilityRole:NSAccessibilityGroupRole];
    [chrome setAccessibilityLabel:@"Terminal controls"];
    chrome.controls = [NSMutableDictionary dictionary];
    static const KiwiCocoaMapMark marks[] = { { 1, MARK_QUIET, 20, "ls" }, { 2, MARK_FAILED, 50, "make test, failed" }, { 3, MARK_RUNNING, 100, "npm run dev, running" } };
    const KiwiCocoaChromeItem items[] = {
      { PROGRESS, 1, 0, 0, 400, 3, 60, 1, 0, NULL, NULL, 0 }, { PROGRESS, 2, 0, 12, 400, 3, 60, 2, 0, NULL, NULL, 0 }, { PROGRESS, 3, 0, 24, 400, 3, 60, 3, 0, NULL, NULL, 0 },
      { SCROLLBAR, 4, 406, 0, 14, 150, 100, 400, 100, NULL, NULL, 0 }, { COMMAND_MAP, 5, 396, 0, 9, 150, 0, 0, 0, NULL, marks, 3 },
      { HINT, 6, 20, 60, 26, 18, 1, 0, 0, "a", NULL, 0 }, { HINT, 7, 60, 60, 26, 18, 0, 0, 0, "s", NULL, 0 }, { VERTICAL_DIVIDER, 8, 200, 40, 8, 110, 0, 0, 0, NULL, NULL, 0 },
    };
    for (size_t index = 0; index < sizeof(items) / sizeof(items[0]); ++index) place_control(chrome, &items[index]);
    return chrome;
  }
}

/* Process-local driver for the explicit, windowed parity fixture. */
int kiwi_cocoa_chrome_test_input(GLFWwindow *window, int kind, int id, int invoke, double x, double y) {
  @autoreleasepool {
    NSView *content = window == NULL ? nil : glfwGetCocoaView(window);
    KiwiCocoaChrome *chrome = objc_getAssociatedObject(content, &chrome_key);
    NSNumber *key = @(((uint64_t)kind << 32) | (uint32_t)id);
    NSView *view = chrome.controls[key];
    if (view == nil || view.window == nil || !view.window.visible) return 0;
    NSPoint middle = NSMakePoint(NSMidX(view.bounds), NSMidY(view.bounds));
    if (kind == COMMAND_MAP) {
      // x names a command; 0 takes the first failed one.
      KiwiCocoaCommandMap *map = (KiwiCocoaCommandMap *)view;
      NSInteger index = [map markForRegion:(int)x];
      if (index < 0) return 0;
      middle.y = NSMidY([map rectOfMark:index]);
      x = y = 0;
    }
    if (!invoke) return 1;
    NSPoint center = [view convertPoint:middle toView:nil];
    NSView *hit = [content hitTest:[content convertPoint:center fromView:nil]];
    if (hit != view && ![hit isDescendantOf:view]) return 0;
    if (kind == HINT) { [(NSButton *)view performClick:nil]; return 1; }
    NSPoint start = center;
    NSPoint finish = NSMakePoint(center.x + x, center.y - y);
    if (kind == SCROLLBAR) {
      // Hit a slot endpoint. Allow the knob's centre to move in either direction.
      start = finish = [view convertPoint:NSMakePoint(NSMidX(view.bounds),
        [view isFlipped] ? NSMinY(view.bounds) + 1 : NSMaxY(view.bounds) - 1) toView:nil];
    }
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    for (int phase = PRESS; phase <= RELEASE; ++phase) {
      NSEventType type = phase == PRESS ? NSEventTypeLeftMouseDown
        : phase == DRAG ? NSEventTypeLeftMouseDragged : NSEventTypeLeftMouseUp;
      NSEvent *event = [NSEvent mouseEventWithType:type location:phase == PRESS ? start : finish modifierFlags:0
                                        timestamp:now windowNumber:view.window.windowNumber context:nil
                                      eventNumber:0 clickCount:1 pressure:phase == RELEASE ? 0 : 1];
      if (phase == PRESS) [view mouseDown:event];
      else if (phase == DRAG) [view mouseDragged:event];
      else [view mouseUp:event];
    }
    return 1;
  }
}
