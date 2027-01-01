#define GLFW_EXPOSE_NATIVE_COCOA
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/CATransaction.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>

#include <GLFW/glfw3.h>
#include <GLFW/glfw3native.h>
#include <webgpu/webgpu.h>
#include <errno.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

extern BOOL kiwi_cocoa_tools_edit_action(NSWindow *window, SEL selector);
extern int kiwi_quick_has_keyboard(void);
extern void kiwi_surface_set_error(const char *message);
extern void kiwi_cocoa_accessibility_set_overlay(NSView *view, NSView *overlay);

typedef void (*KiwiCocoaMenuCallback)(void *userdata, uint32_t action);
typedef int (*KiwiCocoaAutomationCallback)(void *userdata, uint32_t action);

typedef struct KiwiCocoaCommandPaletteEntry {
  const char *title;
  const char *description;
  const char *shortcut;
} KiwiCocoaCommandPaletteEntry;

enum {
  KIWI_COCOA_MENU_NEW_TAB = 1,
  KIWI_COCOA_MENU_NEW_WINDOW = 2,
  KIWI_COCOA_MENU_NEXT_TAB = 3,
  KIWI_COCOA_MENU_CLOSE_PANE = 4,
  KIWI_COCOA_MENU_SPLIT_RIGHT = 5,
  KIWI_COCOA_MENU_SPLIT_DOWN = 6,
  KIWI_COCOA_MENU_RELOAD_CONFIGURATION = 7,
  KIWI_COCOA_MENU_MOVE_SESSION_NEW_WINDOW = 8,
  KIWI_COCOA_MENU_MOVE_SESSION_SELECT_WINDOW = 9,
  KIWI_COCOA_MENU_DUPLICATE_SESSION_NEW_WINDOW = 10,
  KIWI_COCOA_MENU_DUPLICATE_SESSION_SELECT_WINDOW = 11,
  KIWI_COCOA_MENU_COMMAND_PALETTE = 12,
  KIWI_COCOA_MENU_OPEN_CONFIGURATION = 13,
  KIWI_COCOA_MENU_SESSION_TARGET_1 = 14,
  KIWI_COCOA_MENU_SESSION_TARGET_15 = 28,
#define KIWI_INTERACTION_ACTION(id, name, slug) KIWI_ACTION_##name = id,
#include "interaction_actions.def"
#undef KIWI_INTERACTION_ACTION
};

@interface KiwiCocoaMenuRegistration : NSObject {
 @public
  KiwiCocoaMenuCallback callback;
  void *userdata;
  NSWindow *owner;
}
@end

@implementation KiwiCocoaMenuRegistration
@end

@interface KiwiCocoaAutomationRegistration : NSObject {
 @public
  KiwiCocoaAutomationCallback callback;
  void *userdata;
}
@end

@implementation KiwiCocoaAutomationRegistration
@end

@interface KiwiCocoaProgressRegistration : NSObject {
 @public
  NSTitlebarAccessoryViewController *controller;
  NSProgressIndicator *indicator;
}
@end

@implementation KiwiCocoaProgressRegistration
@end

@interface KiwiCocoaMenuDispatcher : NSObject <NSToolbarDelegate>
- (void)invokeAction:(id)sender;
@end

@interface KiwiCocoaAutomationDispatcher : NSObject
- (void)handleAppleEvent:(NSAppleEventDescriptor *)event withReplyEvent:(NSAppleEventDescriptor *)reply;
@end

@interface KiwiCocoaPaletteRowView : NSTableRowView
@end

@implementation KiwiCocoaPaletteRowView
// Focus stays in the search field, so draw the selection with the accent colour as
// Spotlight and the Xcode Open Quickly panel do.
- (BOOL)isEmphasized { return YES; }
@end

@interface KiwiCocoaCommandPalette : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate> {
 @public
  KiwiCocoaMenuCallback callback;
  void *userdata;
  NSWindow *_parent;
  NSPanel *_panel;
  NSSearchField *_search;
  NSTableView *_table;
  NSArray *_entries;
  NSMutableArray *_filtered;
  NSTextField *_empty;
  BOOL _invoked;
}
- (id)initWithWindow:(NSWindow *)window entries:(const KiwiCocoaCommandPaletteEntry *)entries count:(size_t)count heading:(NSString *)heading;
- (void)show;
- (void)close;
- (void)invokeSelection:(id)sender;
@end

static NSMutableDictionary *kiwi_cocoa_menu_registrations;
static KiwiCocoaMenuDispatcher *kiwi_cocoa_menu_dispatcher;
static KiwiCocoaMenuRegistration *kiwi_cocoa_active_menu_registration;
static NSMutableDictionary *kiwi_cocoa_automation_registrations;
static KiwiCocoaAutomationDispatcher *kiwi_cocoa_automation_dispatcher;
static KiwiCocoaAutomationRegistration *kiwi_cocoa_active_automation_registration;
static NSMutableDictionary *kiwi_cocoa_notification_registrations;
/* Windows whose notification was clicked and not yet taken by Lua. */
static NSMutableSet *kiwi_cocoa_notification_clicks;
/* "TOKEN TEXT": answers given in a notification and not yet taken by Lua. */
static NSMutableArray<NSString *> *kiwi_cocoa_notification_answers;
static NSString *kiwi_cocoa_notification_answer;
static NSMutableDictionary *kiwi_cocoa_progress_registrations;
static NSMutableDictionary *kiwi_cocoa_command_palette_registrations;
static NSString *const KIWI_COCOA_TABBING_IDENTIFIER = @"io.github.gongahkia.kiwi";
static NSUInteger kiwi_cocoa_next_notification_identifier;

enum {
  KIWI_COCOA_NOTIFICATION_PERMISSION_UNKNOWN,
  KIWI_COCOA_NOTIFICATION_PERMISSION_REQUESTING,
  KIWI_COCOA_NOTIFICATION_PERMISSION_ALLOWED,
  KIWI_COCOA_NOTIFICATION_PERMISSION_DENIED,
};

static int kiwi_cocoa_notification_permission;

static NSString *const KIWI_COCOA_TOOLBAR_IDENTIFIER = @"io.github.gongahkia.kiwi.toolbar";
static NSString *const KIWI_COCOA_TOOLBAR_NEW_TAB = @"io.github.gongahkia.kiwi.toolbar.new-tab";
static NSString *const KIWI_COCOA_TOOLBAR_SPLIT_RIGHT = @"io.github.gongahkia.kiwi.toolbar.split-right";
static NSString *const KIWI_COCOA_TOOLBAR_SPLIT_DOWN = @"io.github.gongahkia.kiwi.toolbar.split-down";
static NSString *const KIWI_COCOA_TOOLBAR_COMMAND_PALETTE = @"io.github.gongahkia.kiwi.toolbar.command-palette";
static NSString *const KIWI_COCOA_TOOLBAR_SETTINGS = @"io.github.gongahkia.kiwi.toolbar.settings";

static int kiwi_cocoa_key_scalar(const UniChar *characters, UniCharCount length, uint32_t *output) {
  if (characters == NULL || output == NULL || length == 0 || length > 2) return 0;
  uint32_t scalar = characters[0];
  if (length == 2) {
    if (characters[0] < 0xd800 || characters[0] > 0xdbff || characters[1] < 0xdc00 || characters[1] > 0xdfff) return 0;
    scalar = 0x10000u + (((uint32_t)characters[0] - 0xd800u) << 10) + ((uint32_t)characters[1] - 0xdc00u);
  } else if (scalar >= 0xd800u && scalar <= 0xdfffu) {
    return 0;
  }
  if (scalar < 0x20u || scalar > 0x10ffffu || (scalar >= 0x7fu && scalar <= 0x9fu)) return 0;
  *output = scalar;
  return 1;
}

static int kiwi_cocoa_key_translate(const UCKeyboardLayout *layout, UInt16 keycode, UInt32 modifiers, uint32_t *output) {
  UInt32 dead_key_state = 0;
  UniChar characters[2] = { 0 };
  UniCharCount length = 0;
  OSStatus status = UCKeyTranslate(layout, keycode, kUCKeyActionDown, modifiers, LMGetKbdType(), kUCKeyTranslateNoDeadKeysBit, &dead_key_state, 2, &length, characters);
  return status == noErr && kiwi_cocoa_key_scalar(characters, length, output);
}

int kiwi_cocoa_key_variants(int scancode, uint32_t *layout_key, uint32_t *shifted_key) {
  @autoreleasepool {
    if (![NSThread isMainThread] || layout_key == NULL || shifted_key == NULL || scancode < 0 || scancode > UINT16_MAX) return 0;
    TISInputSourceRef input_source = TISCopyCurrentKeyboardLayoutInputSource();
    if (input_source == NULL) return 0;
    CFDataRef layout_data = (CFDataRef)TISGetInputSourceProperty(input_source, kTISPropertyUnicodeKeyLayoutData);
    const UCKeyboardLayout *layout = layout_data == NULL ? NULL : (const UCKeyboardLayout *)CFDataGetBytePtr(layout_data);
    uint32_t unshifted = 0;
    uint32_t shifted = 0;
    int translated = layout != NULL && kiwi_cocoa_key_translate(layout, (UInt16)scancode, 0, &unshifted) && kiwi_cocoa_key_translate(layout, (UInt16)scancode, shiftKey >> 8, &shifted);
    CFRelease(input_source);
    if (!translated) return 0;
    *layout_key = unshifted;
    *shifted_key = shifted;
    return 1;
  }
}

static BOOL kiwi_cocoa_menu_action_is_valid(uint32_t action) {
  if (action >= KIWI_COCOA_MENU_NEW_TAB && action <= KIWI_COCOA_MENU_SESSION_TARGET_15) return YES;
  switch (action) {
#define KIWI_INTERACTION_ACTION(id, name, slug) case KIWI_ACTION_##name:
#include "interaction_actions.def"
#undef KIWI_INTERACTION_ACTION
      return YES;
    default:
      return NO;
  }
}

static NSValue *kiwi_cocoa_menu_window_key(GLFWwindow *window) {
  NSWindow *native_window = window == NULL ? nil : glfwGetCocoaWindow(window);
  return native_window == nil ? nil : [NSValue valueWithPointer:native_window];
}

static NSWindow *kiwi_cocoa_native_window(GLFWwindow *window) {
  return window == NULL ? nil : glfwGetCocoaWindow(window);
}

static void kiwi_cocoa_set_notification_permission(int permission) {
  dispatch_async(dispatch_get_main_queue(), ^{
    kiwi_cocoa_notification_permission = permission;
  });
}

static void kiwi_cocoa_request_notification_permission(void) {
  if (kiwi_cocoa_notification_permission == KIWI_COCOA_NOTIFICATION_PERMISSION_REQUESTING ||
      kiwi_cocoa_notification_permission == KIWI_COCOA_NOTIFICATION_PERMISSION_ALLOWED ||
      kiwi_cocoa_notification_permission == KIWI_COCOA_NOTIFICATION_PERMISSION_DENIED) return;
  kiwi_cocoa_notification_permission = KIWI_COCOA_NOTIFICATION_PERMISSION_REQUESTING;
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
    if (settings.authorizationStatus == UNAuthorizationStatusAuthorized) {
      kiwi_cocoa_set_notification_permission(KIWI_COCOA_NOTIFICATION_PERMISSION_ALLOWED);
      return;
    }
    if (settings.authorizationStatus != UNAuthorizationStatusNotDetermined) {
      kiwi_cocoa_set_notification_permission(KIWI_COCOA_NOTIFICATION_PERMISSION_DENIED);
      return;
    }
    [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert
                          completionHandler:^(BOOL granted, NSError *error) {
      (void)error;
      kiwi_cocoa_set_notification_permission(granted
          ? KIWI_COCOA_NOTIFICATION_PERMISSION_ALLOWED
          : KIWI_COCOA_NOTIFICATION_PERMISSION_DENIED);
    }];
  }];
}

static BOOL kiwi_cocoa_valid_notification_text(const char *text, size_t maximum,
                                                BOOL allow_empty) {
  if (text == NULL || (!allow_empty && text[0] == '\0')) return NO;
  size_t length = strlen(text);
  if (length > maximum || strchr(text, '\r') != NULL || strchr(text, '\n') != NULL) return NO;
  NSString *value = [[NSString alloc] initWithBytes:text length:length
                                             encoding:NSUTF8StringEncoding];
  if (value == nil) return NO;
  [value release];
  return YES;
}

static NSValue *kiwi_cocoa_notification_window_key(GLFWwindow *window) {
  NSWindow *native_window = kiwi_cocoa_native_window(window);
  return native_window == nil ? nil : [NSValue valueWithPointer:native_window];
}

static NSString *kiwi_cocoa_notification_identifier(GLFWwindow *window) {
  NSValue *key = kiwi_cocoa_notification_window_key(window);
  if (key == nil) return nil;
  if (kiwi_cocoa_notification_registrations == nil) {
    kiwi_cocoa_notification_registrations = [[NSMutableDictionary alloc] init];
  }
  NSString *identifier = [kiwi_cocoa_notification_registrations objectForKey:key];
  if (identifier != nil) return identifier;
  identifier = [NSString stringWithFormat:@"io.github.gongahkia.kiwi.osc9.%lu",
                (unsigned long)++kiwi_cocoa_next_notification_identifier];
  [kiwi_cocoa_notification_registrations setObject:identifier forKey:key];
  return identifier;
}

static void kiwi_cocoa_notification_remove(GLFWwindow *window) {
  NSValue *key = kiwi_cocoa_notification_window_key(window);
  NSString *identifier = key == nil ? nil :
      [kiwi_cocoa_notification_registrations objectForKey:key];
  /* The notification centre asserts in a process without a bundle identifier. */
  if (identifier != nil && NSBundle.mainBundle.bundleIdentifier != nil) {
    NSArray *identifiers = [NSArray arrayWithObject:identifier];
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    [center removePendingNotificationRequestsWithIdentifiers:identifiers];
    [center removeDeliveredNotificationsWithIdentifiers:identifiers];
  }
  if (key != nil && kiwi_cocoa_notification_registrations != nil) {
    [kiwi_cocoa_notification_registrations removeObjectForKey:key];
  }
  if (key != nil) [kiwi_cocoa_notification_clicks removeObject:key];
}

static NSWindow *kiwi_cocoa_notification_window(NSString *identifier, NSValue **key_out) {
  if (identifier == nil || kiwi_cocoa_notification_registrations == nil) return nil;
  for (NSValue *key in kiwi_cocoa_notification_registrations) {
    if (![[kiwi_cocoa_notification_registrations objectForKey:key] isEqualToString:identifier]) continue;
    NSWindow *window = (NSWindow *)key.pointerValue;
    if (![NSApp.windows containsObject:window]) return nil;
    if (key_out != NULL) *key_out = key;
    return window;
  }
  return nil;
}

/* Bring the window that posted a clicked notification to the front, select its tab, and
   leave a click for the controller to focus the pane that posted it. */
static BOOL kiwi_cocoa_notification_activate(NSString *identifier) {
  NSValue *key = nil;
  NSWindow *window = kiwi_cocoa_notification_window(identifier, &key);
  if (window == nil) return NO;
  if (window.isMiniaturized) [window deminiaturize:nil];
  [NSApp activateIgnoringOtherApps:YES];
  [window makeKeyAndOrderFront:nil];
  if (kiwi_cocoa_notification_clicks == nil) kiwi_cocoa_notification_clicks = [[NSMutableSet alloc] init];
  [kiwi_cocoa_notification_clicks addObject:key];
  glfwPostEmptyEvent();
  return YES;
}

/* Keep an answer for Lua, which decides whether the question is still open. */
static void kiwi_cocoa_notification_answered(id token, NSString *text) {
  if (![token isKindOfClass:NSNumber.class] || ![text isKindOfClass:NSString.class] || text.length > 1000) return;
  NSString *answer = [NSString stringWithFormat:@"%lld %@", [token longLongValue], text];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (kiwi_cocoa_notification_answers == nil) kiwi_cocoa_notification_answers = [[NSMutableArray alloc] init];
    [kiwi_cocoa_notification_answers addObject:answer];
    glfwPostEmptyEvent();
  });
}

/* The next "TOKEN TEXT", valid until the next call, or NULL. */
const char *kiwi_cocoa_notification_take_answer(void) {
  if (kiwi_cocoa_notification_answers.count == 0) return NULL;
  @autoreleasepool {
    [kiwi_cocoa_notification_answer release];
    kiwi_cocoa_notification_answer = [kiwi_cocoa_notification_answers.firstObject retain];
    [kiwi_cocoa_notification_answers removeObjectAtIndex:0];
  }
  return kiwi_cocoa_notification_answer.UTF8String;
}

/* Act as if `text` had been given in a notification for `token`. Used by the live check. */
void kiwi_cocoa_notification_answer_smoke(long long token, const char *text) {
  @autoreleasepool { kiwi_cocoa_notification_answered(@(token), [NSString stringWithUTF8String:text]); }
}

/* Buttons for a question. The Mac must be unlocked to use them, or anyone walking past could
   approve what a program asks. */
static void kiwi_cocoa_notification_categories(void) {
  const UNNotificationActionOptions unlocked = UNNotificationActionOptionAuthenticationRequired;
  UNNotificationAction *yes = [UNNotificationAction actionWithIdentifier:@"yes" title:@"Yes" options:unlocked];
  UNNotificationAction *no = [UNNotificationAction actionWithIdentifier:@"no" title:@"No" options:unlocked];
  UNNotificationAction *reply = [UNTextInputNotificationAction actionWithIdentifier:@"reply" title:@"Reply…" options:unlocked
      textInputButtonTitle:@"Send" textInputPlaceholder:@"Your answer"];
  NSSet *categories = [NSSet setWithObjects:
      [UNNotificationCategory categoryWithIdentifier:@"kiwi.permission" actions:@[ yes, no, reply ] intentIdentifiers:@[] options:0],
      [UNNotificationCategory categoryWithIdentifier:@"kiwi.reply" actions:@[ reply ] intentIdentifiers:@[] options:0], nil];
  [[UNUserNotificationCenter currentNotificationCenter] setNotificationCategories:categories];
}

@interface KiwiCocoaNotificationDelegate : NSObject <UNUserNotificationCenterDelegate>
@end

@implementation KiwiCocoaNotificationDelegate
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
    didReceiveNotificationResponse:(UNNotificationResponse *)response
             withCompletionHandler:(void (^)(void))completionHandler {
  (void)center;
  NSString *identifier = response.notification.request.identifier;
  NSString *action = response.actionIdentifier;
  if ([action isEqualToString:UNNotificationDefaultActionIdentifier]) {
    dispatch_async(dispatch_get_main_queue(), ^{
      kiwi_cocoa_notification_activate(identifier);
    });
  } else {
    NSString *text = [response isKindOfClass:UNTextInputNotificationResponse.class]
        ? ((UNTextInputNotificationResponse *)response).userText : action;
    kiwi_cocoa_notification_answered(response.notification.request.content.userInfo[@"token"], text);
  }
  completionHandler();
}

/* Show the banner unless the window that posted it is already in front. */
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completionHandler {
  (void)center;
  NSString *identifier = notification.request.identifier;
  void (^handler)(UNNotificationPresentationOptions) = [[completionHandler copy] autorelease];
  dispatch_async(dispatch_get_main_queue(), ^{
    NSWindow *window = kiwi_cocoa_notification_window(identifier, NULL);
    BOOL seen = window != nil && NSApp.isActive && window.isKeyWindow;
    UNNotificationPresentationOptions options = UNNotificationPresentationOptionList;
    if (@available(macOS 11.0, *)) options |= UNNotificationPresentationOptionBanner;
    handler(seen ? UNNotificationPresentationOptionNone : options);
  });
}
@end

static KiwiCocoaNotificationDelegate *kiwi_cocoa_notification_delegate;

int kiwi_cocoa_notification_prepare(void) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      kiwi_surface_set_error("Cocoa notification authorization needs the main thread");
      return 0;
    }
    if (kiwi_cocoa_notification_delegate == nil) {
      kiwi_cocoa_notification_delegate = [[KiwiCocoaNotificationDelegate alloc] init];
      [UNUserNotificationCenter currentNotificationCenter].delegate = kiwi_cocoa_notification_delegate;
      kiwi_cocoa_notification_categories();
    }
    kiwi_cocoa_request_notification_permission();
    return 1;
  }
}

/* Return 1 once after a notification posted by this window was clicked. */
/* Polled on every loop turn from Lua, so its lookup key needs a local pool. */
int kiwi_cocoa_notification_take_click(GLFWwindow *window) {
  @autoreleasepool {
    NSValue *key = kiwi_cocoa_notification_window_key(window);
    if (key == nil || ![kiwi_cocoa_notification_clicks containsObject:key]) return 0;
    [kiwi_cocoa_notification_clicks removeObject:key];
    return 1;
  }
}

/* Act as if this window's notification had been clicked. Used by the Cocoa smoke. */
int kiwi_cocoa_notification_click_smoke(GLFWwindow *window) {
  @autoreleasepool {
    if (![NSThread isMainThread]) return 0;
    return kiwi_cocoa_notification_activate(kiwi_cocoa_notification_identifier(window)) ? 1 : 0;
  }
}

/* `token` is the question an answer belongs to, or 0. `permission` adds Yes and No. */
int kiwi_cocoa_notify(GLFWwindow *window, const char *title, const char *body, long long token, int permission) {
  @autoreleasepool {
    if (![NSThread isMainThread] || kiwi_cocoa_native_window(window) == nil ||
        !kiwi_cocoa_valid_notification_text(title, 128, NO) ||
        !kiwi_cocoa_valid_notification_text(body, 1024, YES)) {
      kiwi_surface_set_error("Cocoa notification needs a main-thread window and valid bounded UTF-8 text");
      return 0;
    }
    if (kiwi_cocoa_notification_permission != KIWI_COCOA_NOTIFICATION_PERMISSION_ALLOWED) {
      kiwi_surface_set_error(kiwi_cocoa_notification_permission == KIWI_COCOA_NOTIFICATION_PERMISSION_DENIED
          ? "Cocoa notification permission is denied"
          : "Cocoa notification permission is pending");
      return 0;
    }
    NSString *identifier = kiwi_cocoa_notification_identifier(window);
    NSString *title_value = [NSString stringWithUTF8String:title];
    NSString *body_value = [NSString stringWithUTF8String:body];
    if (identifier == nil || title_value == nil || body_value == nil) {
      kiwi_surface_set_error("Cocoa notification could not create a bounded request");
      return 0;
    }
    UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
    content.title = title_value;
    content.body = body_value;
    if (token > 0) {
      content.userInfo = @{ @"token" : @(token) };
      content.categoryIdentifier = permission ? @"kiwi.permission" : @"kiwi.reply";
    }
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:identifier
        content:content trigger:nil];
    [[UNUserNotificationCenter currentNotificationCenter]
        addNotificationRequest:request withCompletionHandler:^(NSError *error) {
          (void)error;
        }];
    [content release];
    return 1;
  }
}

enum {
  KIWI_COCOA_AUTOMATION_CLASS = UINT32_C(0x4b697769), /* Kiwi */
  KIWI_COCOA_AUTOMATION_NEW_WINDOW = UINT32_C(0x4e576477), /* NWdw */
  KIWI_COCOA_AUTOMATION_NEW_TAB = UINT32_C(0x4e546162), /* NTab */
  KIWI_COCOA_AUTOMATION_NEXT_TAB = UINT32_C(0x4e547874), /* NTxt */
  KIWI_COCOA_AUTOMATION_CLOSE_PANE = UINT32_C(0x43506e65), /* CPne */
  KIWI_COCOA_AUTOMATION_SPLIT_RIGHT = UINT32_C(0x53526774), /* SRgt */
  KIWI_COCOA_AUTOMATION_SPLIT_DOWN = UINT32_C(0x5344776e), /* SDwn */
  KIWI_COCOA_AUTOMATION_RELOAD_CONFIGURATION = UINT32_C(0x52636667), /* Rcfg */
  KIWI_COCOA_AUTOMATION_OPEN_CONFIGURATION = UINT32_C(0x4f636667), /* Ocfg */
};

static uint32_t kiwi_cocoa_automation_action_for_event(uint32_t event) {
  switch (event) {
    case KIWI_COCOA_AUTOMATION_NEW_WINDOW: return KIWI_COCOA_MENU_NEW_WINDOW;
    case KIWI_COCOA_AUTOMATION_NEW_TAB: return KIWI_COCOA_MENU_NEW_TAB;
    case KIWI_COCOA_AUTOMATION_NEXT_TAB: return KIWI_COCOA_MENU_NEXT_TAB;
    case KIWI_COCOA_AUTOMATION_CLOSE_PANE: return KIWI_COCOA_MENU_CLOSE_PANE;
    case KIWI_COCOA_AUTOMATION_SPLIT_RIGHT: return KIWI_COCOA_MENU_SPLIT_RIGHT;
    case KIWI_COCOA_AUTOMATION_SPLIT_DOWN: return KIWI_COCOA_MENU_SPLIT_DOWN;
    case KIWI_COCOA_AUTOMATION_RELOAD_CONFIGURATION: return KIWI_COCOA_MENU_RELOAD_CONFIGURATION;
    case KIWI_COCOA_AUTOMATION_OPEN_CONFIGURATION: return KIWI_COCOA_MENU_OPEN_CONFIGURATION;
    default: return 0;
  }
}

static uint32_t kiwi_cocoa_automation_event_for_action(uint32_t action) {
  switch (action) {
    case KIWI_COCOA_MENU_NEW_WINDOW: return KIWI_COCOA_AUTOMATION_NEW_WINDOW;
    case KIWI_COCOA_MENU_NEW_TAB: return KIWI_COCOA_AUTOMATION_NEW_TAB;
    case KIWI_COCOA_MENU_NEXT_TAB: return KIWI_COCOA_AUTOMATION_NEXT_TAB;
    case KIWI_COCOA_MENU_CLOSE_PANE: return KIWI_COCOA_AUTOMATION_CLOSE_PANE;
    case KIWI_COCOA_MENU_SPLIT_RIGHT: return KIWI_COCOA_AUTOMATION_SPLIT_RIGHT;
    case KIWI_COCOA_MENU_SPLIT_DOWN: return KIWI_COCOA_AUTOMATION_SPLIT_DOWN;
    case KIWI_COCOA_MENU_RELOAD_CONFIGURATION: return KIWI_COCOA_AUTOMATION_RELOAD_CONFIGURATION;
    case KIWI_COCOA_MENU_OPEN_CONFIGURATION: return KIWI_COCOA_AUTOMATION_OPEN_CONFIGURATION;
    default: return 0;
  }
}

@implementation KiwiCocoaCommandPalette

- (id)initWithWindow:(NSWindow *)window entries:(const KiwiCocoaCommandPaletteEntry *)entries count:(size_t)count heading:(NSString *)heading {
  self = [super init];
  if (self == nil) return nil;
  _parent = [window retain];
  _entries = [[NSMutableArray alloc] initWithCapacity:count];
  _filtered = [[NSMutableArray alloc] initWithCapacity:count];
  for (size_t index = 0; index < count; index += 1) {
    NSString *title = [[NSString alloc] initWithUTF8String:entries[index].title];
    NSString *description = [[NSString alloc] initWithUTF8String:entries[index].description];
    NSString *shortcut = [NSString stringWithUTF8String:entries[index].shortcut];
    if (title == nil || description == nil || shortcut == nil || title.length == 0) {
      [title release];
      [description release];
      [self release];
      return nil;
    }
    NSDictionary *entry = [[NSDictionary alloc] initWithObjectsAndKeys:
        @(index + 1), @"row",
        title, @"title", description, @"description", shortcut, @"shortcut", nil];
    [(NSMutableArray *)_entries addObject:entry];
    [entry release];
    [title release];
    [description release];
  }
  // A titled panel keeps key-window behaviour, the shadow and rounded corners; hiding its
  // title bar gives the borderless look of Spotlight and Xcode's Open Quickly.
  _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 520.0, 340.0)
                                        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView)
                                          backing:NSBackingStoreBuffered defer:NO];
  if (_panel == nil) {
    [self release];
    return nil;
  }
  _panel.title = heading ?: @"Command Palette";
  _panel.titleVisibility = NSWindowTitleHidden;
  _panel.titlebarAppearsTransparent = YES;
  _panel.movable = NO;
  for (NSWindowButton button = NSWindowCloseButton; button <= NSWindowZoomButton; button += 1) {
    [_panel standardWindowButton:button].hidden = YES;
  }
  _panel.hidesOnDeactivate = YES;
  _panel.appearance = window.effectiveAppearance; // the window's theme can differ from the system's
  _panel.releasedWhenClosed = NO;
  _panel.delegate = self;
  NSVisualEffectView *content = [[[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 520.0, 340.0)] autorelease];
  content.material = NSVisualEffectMaterialMenu;
  content.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  content.state = NSVisualEffectStateActive;
  _panel.contentView = content;
  _search = [[NSSearchField alloc] initWithFrame:NSMakeRect(12.0, 298.0, 496.0, 30.0)];
  _search.placeholderString = heading != nil && ![heading isEqualToString:@"Command Palette"] ? heading : @"Search Commands";
  _search.font = [NSFont systemFontOfSize:15.0];
  _search.controlSize = NSControlSizeLarge;
  _search.delegate = self;
  _search.target = self;
  _search.action = @selector(searchChanged:);
  [_search setSendsSearchStringImmediately:YES];
  [content addSubview:_search];
  NSBox *separator = [[[NSBox alloc] initWithFrame:NSMakeRect(0.0, 288.0, 520.0, 1.0)] autorelease];
  separator.boxType = NSBoxSeparator;
  [content addSubview:separator];
  _table = [[NSTableView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 504.0, 280.0)];
  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"command"];
  column.width = 488.0;
  [_table addTableColumn:column];
  [column release];
  _table.headerView = nil;
  _table.rowHeight = 44.0;
  _table.intercellSpacing = NSMakeSize(0.0, 2.0);
  _table.backgroundColor = NSColor.clearColor;
  if (@available(macOS 11.0, *)) _table.style = NSTableViewStyleInset;
  _table.dataSource = self;
  _table.delegate = self;
  _table.target = self;
  _table.doubleAction = @selector(invokeSelection:);
  [_table setAccessibilityLabel:@"Commands"];
  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(8.0, 8.0, 504.0, 278.0)];
  scroll.documentView = _table;
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = YES;
  scroll.autohidesScrollers = YES;
  [content addSubview:scroll];
  [scroll release];
  _empty = [[NSTextField labelWithString:@"No Matching Commands"] retain];
  _empty.font = [NSFont systemFontOfSize:15.0 weight:NSFontWeightMedium];
  _empty.textColor = NSColor.secondaryLabelColor;
  _empty.alignment = NSTextAlignmentCenter;
  _empty.frame = NSMakeRect(8.0, 135.0, 504.0, 22.0);
  _empty.hidden = YES;
  [content addSubview:_empty];
  [self refresh];
  return self;
}

- (void)dealloc {
  [self close];
  _panel.delegate = nil;
  [_search release];
  [_table release];
  [_empty release];
  [_panel release];
  [_entries release];
  [_filtered release];
  [_parent release];
  [super dealloc];
}

- (void)refresh {
  NSString *query = _search == nil ? @"" : _search.stringValue;
  [_filtered removeAllObjects];
  for (NSDictionary *entry in _entries) {
    NSString *title = [entry objectForKey:@"title"];
    NSString *description = [entry objectForKey:@"description"];
    if (query.length == 0 || [title rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [description rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound) {
      [_filtered addObject:entry];
    }
  }
  [_table reloadData];
  _empty.hidden = _filtered.count > 0;
  if (_filtered.count > 0) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
}

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
  (void)tableView;
  (void)row;
  return [[[KiwiCocoaPaletteRowView alloc] initWithFrame:NSZeroRect] autorelease];
}

// Like Spotlight, the palette goes away when the user clicks elsewhere.
- (void)windowDidResignKey:(NSNotification *)notification {
  (void)notification;
  if (_panel.visible) [self close];
}

- (void)show {
  [self refresh];
  if (_parent != nil) {
    [_parent addChildWindow:_panel ordered:NSWindowAbove];
    // Upper third of the parent window, where Spotlight-style panels open.
    NSRect parent = _parent.frame;
    NSRect frame = _panel.frame;
    CGFloat top = NSMaxY(parent) - MIN(NSHeight(parent) * 0.18, 140.0);
    frame.origin = NSMakePoint(round(NSMidX(parent) - NSWidth(frame) / 2), round(top - NSHeight(frame)));
    [_panel setFrame:frame display:NO];
  } else {
    [_panel center];
  }
  [_panel makeKeyAndOrderFront:nil];
  [_panel makeFirstResponder:_search];
}

- (void)close {
  if (_parent != nil && _panel != nil && _panel.parentWindow == _parent) [_parent removeChildWindow:_panel];
  [_panel orderOut:nil];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  (void)tableView;
  return (NSInteger)_filtered.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
  (void)column;
  NSTableCellView *cell = [tableView makeViewWithIdentifier:@"kiwi-command-palette-cell" owner:self];
  if (cell == nil) {
    cell = [[[NSTableCellView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 470.0, 42.0)] autorelease];
    cell.identifier = @"kiwi-command-palette-cell";
    NSTextField *title = [[NSTextField alloc] initWithFrame:NSMakeRect(8.0, 20.0, 333.0, 18.0)];
    title.editable = NO;
    title.bezeled = NO;
    title.drawsBackground = NO;
    title.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    title.lineBreakMode = NSLineBreakByTruncatingTail;
    cell.textField = title;
    [cell addSubview:title];
    [title release];
    NSTextField *description = [[NSTextField alloc] initWithFrame:NSMakeRect(8.0, 3.0, 454.0, 16.0)];
    description.tag = 9001;
    description.editable = NO;
    description.bezeled = NO;
    description.drawsBackground = NO;
    description.textColor = NSColor.secondaryLabelColor;
    description.font = [NSFont systemFontOfSize:11.0];
    [cell addSubview:description];
    [description release];
    NSTextField *shortcut = [NSTextField labelWithString:@""];
    shortcut.frame = NSMakeRect(345.0, 12.0, 117.0, 18.0);
    shortcut.tag = 9002;
    shortcut.alignment = NSTextAlignmentRight;
    shortcut.textColor = NSColor.secondaryLabelColor;
    shortcut.font = [NSFont monospacedSystemFontOfSize:12.0 weight:NSFontWeightRegular];
    shortcut.lineBreakMode = NSLineBreakByTruncatingHead;
    [cell addSubview:shortcut];
  }
  NSDictionary *entry = [_filtered objectAtIndex:(NSUInteger)row];
  cell.textField.stringValue = [entry objectForKey:@"title"];
  NSTextField *detail = [cell viewWithTag:9001];
  detail.stringValue = [entry objectForKey:@"description"];
  const BOOL path = [detail.stringValue hasPrefix:@"/"] || [detail.stringValue hasPrefix:@"~"];
  detail.lineBreakMode = path ? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail;
  ((NSTextField *)[cell viewWithTag:9002]).stringValue = [entry objectForKey:@"shortcut"];
  return cell;
}

- (void)searchChanged:(id)sender {
  (void)sender;
  [self refresh];
}

- (void)invokeSelection:(id)sender {
  (void)sender;
  NSInteger row = _table.selectedRow;
  if (row < 0 || row >= (NSInteger)_filtered.count || _invoked) return;
  _invoked = YES;
  NSDictionary *entry = [_filtered objectAtIndex:(NSUInteger)row];
  [[self retain] autorelease];
  [self close];
  if (callback != NULL) callback(userdata, [[entry objectForKey:@"row"] unsignedIntValue]);
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
  (void)control;
  if (textView.hasMarkedText) return NO;
  if ((command == @selector(moveDown:) || command == @selector(moveUp:)) && _filtered.count > 0) {
    NSInteger row = MIN(MAX(0, _table.selectedRow + (command == @selector(moveDown:) ? 1 : -1)),
                        (NSInteger)_filtered.count - 1);
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [_table scrollRowToVisible:row];
    return YES;
  }
  if (command == @selector(insertNewline:)) {
    [self invokeSelection:nil];
    return YES;
  }
  if (command == @selector(cancelOperation:)) {
    [self close];
    return YES;
  }
  return NO;
}
@end

static NSValue *kiwi_cocoa_progress_window_key(GLFWwindow *window) {
  NSWindow *native_window = kiwi_cocoa_native_window(window);
  return native_window == nil ? nil : [NSValue valueWithPointer:native_window];
}

static KiwiCocoaProgressRegistration *kiwi_cocoa_progress_registration(GLFWwindow *window) {
  NSValue *key = kiwi_cocoa_progress_window_key(window);
  return key == nil ? nil : [kiwi_cocoa_progress_registrations objectForKey:key];
}

static const char *kiwi_cocoa_progress_tooltip(uint32_t state) {
  switch (state) {
    case 1: return "Terminal task progress";
    case 2: return "Terminal task failed";
    case 3: return "Terminal task in progress";
    case 4: return "Terminal task paused";
    default: return "";
  }
}

static void kiwi_cocoa_progress_remove(GLFWwindow *window) {
  NSValue *key = kiwi_cocoa_progress_window_key(window);
  KiwiCocoaProgressRegistration *registration = key == nil ? nil : [kiwi_cocoa_progress_registrations objectForKey:key];
  NSWindow *native_window = kiwi_cocoa_native_window(window);
  if (registration != nil && native_window != nil) {
    NSUInteger index = [native_window.titlebarAccessoryViewControllers indexOfObjectIdenticalTo:registration->controller];
    if (index != NSNotFound) [native_window removeTitlebarAccessoryViewControllerAtIndex:index];
  }
  if (key != nil && kiwi_cocoa_progress_registrations != nil) [kiwi_cocoa_progress_registrations removeObjectForKey:key];
}

static KiwiCocoaProgressRegistration *kiwi_cocoa_progress_install(GLFWwindow *window) {
  KiwiCocoaProgressRegistration *existing = kiwi_cocoa_progress_registration(window);
  if (existing != nil) return existing;
  NSWindow *native_window = kiwi_cocoa_native_window(window);
  NSValue *key = kiwi_cocoa_progress_window_key(window);
  if (native_window == nil || key == nil) {
    kiwi_surface_set_error("GLFW did not expose a Cocoa window for terminal progress");
    return nil;
  }
  if (kiwi_cocoa_progress_registrations == nil) kiwi_cocoa_progress_registrations = [[NSMutableDictionary alloc] init];
  NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 88.0, 16.0)];
  NSProgressIndicator *indicator = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0.0, 1.0, 88.0, 14.0)];
  [indicator setControlSize:NSControlSizeSmall];
  [indicator setIndeterminate:NO];
  [indicator setMinValue:0.0];
  [indicator setMaxValue:100.0];
  [container addSubview:indicator];
  NSTitlebarAccessoryViewController *controller = [[NSTitlebarAccessoryViewController alloc] init];
  controller.view = container;
  controller.layoutAttribute = NSLayoutAttributeRight;
  [native_window addTitlebarAccessoryViewController:controller];
  KiwiCocoaProgressRegistration *registration = [[KiwiCocoaProgressRegistration alloc] init];
  registration->controller = controller;
  registration->indicator = indicator;
  [kiwi_cocoa_progress_registrations setObject:registration forKey:key];
  [registration release];
  [controller release];
  [indicator release];
  [container release];
  return kiwi_cocoa_progress_registration(window);
}

int kiwi_cocoa_progress_set(GLFWwindow *window, uint32_t progress, uint32_t state) {
  @autoreleasepool {
    if (![NSThread isMainThread] || window == NULL || progress > 100 || state > 4) {
      kiwi_surface_set_error("Cocoa terminal progress needs a main-thread window, state 0 through 4, and progress 0 through 100");
      return 0;
    }
    if (state == 0) {
      kiwi_cocoa_progress_remove(window);
      return 1;
    }
    if (!(kiwi_cocoa_native_window(window).styleMask & NSWindowStyleMaskTitled)) return 1; /* no title bar to show it in */
    KiwiCocoaProgressRegistration *registration = kiwi_cocoa_progress_install(window);
    if (registration == nil) return 0;
    NSProgressIndicator *indicator = registration->indicator;
    BOOL indeterminate = state == 3;
    [indicator setIndeterminate:indeterminate];
    if (indeterminate) {
      [indicator startAnimation:nil];
    } else {
      [indicator stopAnimation:nil];
      [indicator setDoubleValue:(double)progress];
    }
    NSString *tooltip = [NSString stringWithUTF8String:kiwi_cocoa_progress_tooltip(state)];
    if (!indeterminate) tooltip = [tooltip stringByAppendingFormat:@" (%u%%)", progress];
    [indicator setToolTip:tooltip];
    return 1;
  }
}

int kiwi_cocoa_progress_round_trip(GLFWwindow *window) {
  @autoreleasepool {
    if (!kiwi_cocoa_progress_set(window, 73, 1)) return 0;
    KiwiCocoaProgressRegistration *registration = kiwi_cocoa_progress_registration(window);
    if (registration == nil || registration->indicator == nil || registration->indicator.isIndeterminate ||
        registration->indicator.doubleValue != 73.0) {
      kiwi_surface_set_error("Cocoa terminal progress did not retain a determinate titlebar value");
      return 0;
    }
    if (!kiwi_cocoa_progress_set(window, 73, 2) || registration->indicator.isIndeterminate ||
        registration->indicator.doubleValue != 73.0 || ![registration->indicator.toolTip isEqualToString:@"Terminal task failed (73%)"]) {
      kiwi_surface_set_error("Cocoa terminal progress did not retain an error titlebar state");
      return 0;
    }
    if (!kiwi_cocoa_progress_set(window, 0, 3)) return 0;
    registration = kiwi_cocoa_progress_registration(window);
    if (registration == nil || registration->indicator == nil || !registration->indicator.isIndeterminate) {
      kiwi_surface_set_error("Cocoa terminal progress did not retain an indeterminate titlebar state");
      return 0;
    }
    if (!kiwi_cocoa_progress_set(window, 73, 4) || registration->indicator.isIndeterminate ||
        registration->indicator.doubleValue != 73.0 || ![registration->indicator.toolTip isEqualToString:@"Terminal task paused (73%)"]) {
      kiwi_surface_set_error("Cocoa terminal progress did not retain a paused titlebar state");
      return 0;
    }
    if (!kiwi_cocoa_progress_set(window, 0, 0) || kiwi_cocoa_progress_registration(window) != nil) {
      kiwi_surface_set_error("Cocoa terminal progress did not clear its titlebar accessory");
      return 0;
    }
    return 1;
  }
}

static KiwiCocoaMenuRegistration *kiwi_cocoa_menu_registration(GLFWwindow *window) {
  NSValue *key = kiwi_cocoa_menu_window_key(window);
  return key == nil ? nil : [kiwi_cocoa_menu_registrations objectForKey:key];
}

static KiwiCocoaMenuRegistration *kiwi_cocoa_menu_registration_for_window(NSWindow *window) {
  return window == nil ? nil : [kiwi_cocoa_menu_registrations objectForKey:[NSValue valueWithPointer:window]];
}

static KiwiCocoaAutomationRegistration *kiwi_cocoa_automation_registration(GLFWwindow *window) {
  NSValue *key = kiwi_cocoa_menu_window_key(window);
  return key == nil ? nil : [kiwi_cocoa_automation_registrations objectForKey:key];
}

static KiwiCocoaAutomationRegistration *kiwi_cocoa_automation_registration_for_window(NSWindow *window) {
  return window == nil ? nil : [kiwi_cocoa_automation_registrations objectForKey:[NSValue valueWithPointer:window]];
}

static uint32_t kiwi_cocoa_toolbar_action(NSString *identifier) {
  if ([identifier isEqualToString:KIWI_COCOA_TOOLBAR_NEW_TAB]) return KIWI_COCOA_MENU_NEW_TAB;
  if ([identifier isEqualToString:KIWI_COCOA_TOOLBAR_SPLIT_RIGHT]) return KIWI_COCOA_MENU_SPLIT_RIGHT;
  if ([identifier isEqualToString:KIWI_COCOA_TOOLBAR_SPLIT_DOWN]) return KIWI_COCOA_MENU_SPLIT_DOWN;
  if ([identifier isEqualToString:KIWI_COCOA_TOOLBAR_COMMAND_PALETTE]) return KIWI_COCOA_MENU_COMMAND_PALETTE;
  if ([identifier isEqualToString:KIWI_COCOA_TOOLBAR_SETTINGS]) return KIWI_ACTION_SHOW_SETTINGS;
  return 0;
}

static NSString *kiwi_cocoa_toolbar_label(uint32_t action) {
  switch (action) {
    case KIWI_COCOA_MENU_NEW_TAB: return @"New Tab";
    case KIWI_COCOA_MENU_SPLIT_RIGHT: return @"Split Right";
    case KIWI_COCOA_MENU_SPLIT_DOWN: return @"Split Down";
    case KIWI_COCOA_MENU_COMMAND_PALETTE: return @"Commands";
    case KIWI_ACTION_SHOW_SETTINGS: return @"Settings";
    default: return nil;
  }
}

static NSString *kiwi_cocoa_toolbar_symbol(uint32_t action) {
  switch (action) {
    case KIWI_COCOA_MENU_NEW_TAB: return @"plus";
    case KIWI_COCOA_MENU_SPLIT_RIGHT: return @"square.split.2x1";
    case KIWI_COCOA_MENU_SPLIT_DOWN: return @"square.split.1x2";
    case KIWI_COCOA_MENU_COMMAND_PALETTE: return @"command";
    case KIWI_ACTION_SHOW_SETTINGS: return @"gearshape";
    default: return nil;
  }
}

typedef void (*KiwiCocoaOutputAction)(uint32_t action, const char *query, size_t bytes);

enum {
  KIWI_OUTPUT_QUERY = 1, KIWI_OUTPUT_PREVIOUS, KIWI_OUTPUT_NEXT, KIWI_OUTPUT_FILTER,
  KIWI_OUTPUT_COPY, KIWI_OUTPUT_ESCAPE, KIWI_OUTPUT_CLOSE, KIWI_OUTPUT_PAGE_UP,
  KIWI_OUTPUT_PAGE_DOWN, KIWI_OUTPUT_EDIT,
};

@interface KiwiCocoaOutputBar : NSVisualEffectView <NSSearchFieldDelegate> {
 @public
  KiwiCocoaOutputAction action;
  BOOL scrollback;
  BOOL updating;
  id key_monitor;
  NSSearchField *entry;
  NSTextField *heading;
  NSTextField *status;
  NSButton *previous;
  NSButton *next;
  NSButton *filter;
  NSButton *copy;
  NSButton *close;
}
- (void)configureForScrollback:(BOOL)is_scrollback;
- (void)layoutControls;
- (BOOL)routeEditAction:(uint32_t)identifier;
- (BOOL)routeKeyEquivalent:(NSEvent *)event;
@end

static char kiwi_cocoa_output_bar_key;

static KiwiCocoaOutputBar *kiwi_cocoa_output_bar(NSWindow *window) {
  return objc_getAssociatedObject(window, &kiwi_cocoa_output_bar_key);
}

@implementation KiwiCocoaOutputBar

- (NSButton *)button:(NSString *)title symbol:(NSString *)symbol action:(NSInteger)identifier {
  NSButton *button = [NSButton buttonWithTitle:title target:self action:@selector(pressed:)];
  // The toolbar bezel takes any height and draws symbols at their natural size, like
  // the find bars in Safari and Xcode; the default push bezel clips them to a dot.
  button.bezelStyle = NSBezelStyleTexturedRounded;
  button.controlSize = NSControlSizeRegular;
  if (symbol != nil) {
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title];
    if (image != nil) {
      NSImageSymbolConfiguration *size = [NSImageSymbolConfiguration configurationWithPointSize:12
                                                                                        weight:NSFontWeightMedium];
      button.image = [image imageWithSymbolConfiguration:size] ?: image;
      button.imagePosition = NSImageOnly;
    }
  }
  button.tag = identifier;
  button.toolTip = title;
  [button setAccessibilityLabel:title];
  [self addSubview:button];
  return button;
}

- (id)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (self == nil) return nil;
  self.material = NSVisualEffectMaterialHeaderView;
  self.blendingMode = NSVisualEffectBlendingModeWithinWindow;
  self.state = NSVisualEffectStateActive;
  self.wantsLayer = YES;
  self.layer.cornerRadius = 7;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  self.layer.masksToBounds = YES;

  entry = [[[NSSearchField alloc] initWithFrame:NSZeroRect] autorelease];
  entry.delegate = self;
  entry.sendsSearchStringImmediately = YES;
  [self addSubview:entry];
  heading = [NSTextField labelWithString:@""];
  heading.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium];
  heading.lineBreakMode = NSLineBreakByTruncatingTail;
  [self addSubview:heading];
  status = [NSTextField labelWithString:@""];
  status.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
  status.textColor = NSColor.secondaryLabelColor;
  status.lineBreakMode = NSLineBreakByTruncatingTail;
  [self addSubview:status];
  previous = [self button:@"Previous match" symbol:@"chevron.up" action:KIWI_OUTPUT_PREVIOUS];
  next = [self button:@"Next match" symbol:@"chevron.down" action:KIWI_OUTPUT_NEXT];
  filter = [self button:@"Matching lines" symbol:nil action:KIWI_OUTPUT_FILTER];
  [filter setButtonType:NSButtonTypePushOnPushOff];
  copy = [self button:@"Copy full output" symbol:@"document.on.document" action:KIWI_OUTPUT_COPY];
  close = [self button:@"Done" symbol:nil action:KIWI_OUTPUT_CLOSE];
  [self setAccessibilityElement:YES];
  [self setAccessibilityRole:NSAccessibilityGroupRole];
  return self;
}

- (BOOL)isFlipped { return YES; }

- (void)configureForScrollback:(BOOL)is_scrollback {
  scrollback = is_scrollback;
  heading.hidden = copy.hidden = scrollback;
  [self setAccessibilityLabel:scrollback ? @"Scrollback Find" : @"Command Output"];
  NSString *label = scrollback ? @"Find in scrollback" : @"Find in output";
  entry.placeholderString = label;
  [entry setAccessibilityLabel:label];
  filter.title = scrollback ? @"Regex" : @"Matching lines";
  filter.toolTip = filter.title;
  [filter setAccessibilityLabel:filter.title];
  close.toolTip = scrollback ? @"Close Find" : @"Close Command Output";
  [close setAccessibilityLabel:close.toolTip];
  close.title = @"Done";
  self.accessibilityChildren = scrollback ? @[entry, previous, next, filter, status, close]
                                        : @[heading, copy, close, entry, previous, next, filter, status];
}

- (void)layoutControls {
  CGFloat width = NSWidth(self.bounds);
  BOOL compact_find = scrollback && width < 420;
  CGFloat row = scrollback && !compact_find ? 6 : 39;
  CGFloat filter_width = scrollback ? 62 : 108;
  CGFloat close_width = 54;
  CGFloat status_width = MIN(scrollback ? 145 : 195, 83 + (width - 320) / 2);
  CGFloat entry_width = width - 2 * 8 - 2 * 28 - filter_width - 3 * 4;
  if (scrollback) entry_width -= status_width + close_width + 2 * 4;
  CGFloat x = 8;
  if (compact_find) {
    entry.frame = NSMakeRect(x, 6, width - 2 * 8 - close_width - 4, 24);
    status_width = width - 2 * 8 - 2 * 28 - filter_width - 3 * 4;
  } else {
    entry.frame = NSMakeRect(x, row, entry_width, 24);
    x += entry_width + 4;
  }
  previous.frame = NSMakeRect(x, row, 28, 24);
  x += 32;
  next.frame = NSMakeRect(x, row, 28, 24);
  x += 32;
  filter.frame = NSMakeRect(x, row, filter_width, 24);
  x += filter_width + 4;
  close.frame = NSMakeRect(width - 8 - close_width, 6, close_width, 24);
  if (scrollback) {
    status.frame = NSMakeRect(x, row + 4, status_width, 16);
  } else {
    copy.frame = NSMakeRect(NSMinX(close.frame) - 32, 6, 28, 24);
    status.frame = NSMakeRect(NSMinX(copy.frame) - status_width - 4, 10, status_width, 16);
    heading.frame = NSMakeRect(10, 10, NSMinX(status.frame) - 16, 20);
  }
}

- (void)pressed:(NSButton *)sender {
  if (!updating && action != NULL) action((uint32_t)sender.tag, NULL, 0);
}

- (void)controlTextDidBeginEditing:(NSNotification *)notification {
  (void)notification;
  if (scrollback && !updating && action != NULL) action(KIWI_OUTPUT_EDIT, NULL, 0);
}

- (void)controlTextDidChange:(NSNotification *)notification {
  (void)notification;
  NSTextView *editor = (NSTextView *)entry.currentEditor;
  if (updating || action == NULL || editor.hasMarkedText) return;
  NSString *value = editor ? editor.string : entry.stringValue;
  // Pass enough to signal an over-limit query while keeping the Lua transfer bounded.
  size_t bytes = MIN([value lengthOfBytesUsingEncoding:NSUTF8StringEncoding], 1025);
  action(KIWI_OUTPUT_QUERY, value.UTF8String, bytes);
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)editor doCommandBySelector:(SEL)selector {
  (void)control;
  if (action == NULL || editor.hasMarkedText) return NO;
  uint32_t identifier;
  if (selector == @selector(insertNewline:) || selector == @selector(insertNewlineIgnoringFieldEditor:)) {
    identifier = (NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift) ? KIWI_OUTPUT_PREVIOUS : KIWI_OUTPUT_NEXT;
  } else if (selector == @selector(cancelOperation:)) identifier = KIWI_OUTPUT_ESCAPE;
  else if (!scrollback && selector == @selector(pageUp:)) identifier = KIWI_OUTPUT_PAGE_UP;
  else if (!scrollback && selector == @selector(pageDown:)) identifier = KIWI_OUTPUT_PAGE_DOWN;
  else return NO;
  action(identifier, NULL, 0);
  return YES;
}

- (BOOL)routeEditAction:(uint32_t)identifier {
  NSTextView *editor = (NSTextView *)entry.currentEditor;
  if (action == NULL || editor == nil || self.window.firstResponder != editor) return NO;
  switch (identifier) {
    case KIWI_ACTION_COPY:
      if (!scrollback && editor.selectedRange.length == 0 && !editor.hasMarkedText) action(KIWI_OUTPUT_COPY, NULL, 0);
      else [editor copy:nil];
      return YES;
    case KIWI_ACTION_PASTE: [editor paste:nil]; return YES;
    case KIWI_ACTION_SELECT_ALL: [editor selectAll:nil]; return YES;
    case KIWI_ACTION_SEARCH: return YES;
    case KIWI_ACTION_SEARCH_NEXT:
    case KIWI_ACTION_SEARCH_PREVIOUS:
      if (editor.hasMarkedText) return NO;
      action(identifier == KIWI_ACTION_SEARCH_NEXT ? KIWI_OUTPUT_NEXT : KIWI_OUTPUT_PREVIOUS, NULL, 0);
      return YES;
    default: return NO;
  }
}

- (BOOL)routeKeyEquivalent:(NSEvent *)event {
  NSTextView *editor = (NSTextView *)entry.currentEditor;
  if (action != NULL && editor != nil && self.window.firstResponder == editor) {
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    NSEventModifierFlags modifiers = event.modifierFlags &
      (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
    if (modifiers == NSEventModifierFlagCommand) {
      if ([key isEqualToString:@"c"]) return [self routeEditAction:KIWI_ACTION_COPY];
      if ([key isEqualToString:@"v"]) return [self routeEditAction:KIWI_ACTION_PASTE];
      if ([key isEqualToString:@"a"]) return [self routeEditAction:KIWI_ACTION_SELECT_ALL];
      if ([key isEqualToString:@"f"]) return YES;
      if ([key isEqualToString:@"g"]) return [self routeEditAction:KIWI_ACTION_SEARCH_NEXT];
      if (!scrollback && !editor.hasMarkedText && [key isEqualToString:@"l"]) {
        action(KIWI_OUTPUT_FILTER, NULL, 0);
        return YES;
      }
    } else if (modifiers == (NSEventModifierFlagCommand | NSEventModifierFlagShift) && [key isEqualToString:@"g"]) {
      return [self routeEditAction:KIWI_ACTION_SEARCH_PREVIOUS];
    } else if (scrollback && !editor.hasMarkedText && modifiers == (NSEventModifierFlagCommand | NSEventModifierFlagOption)
               && [key isEqualToString:@"r"]) {
      action(KIWI_OUTPUT_FILTER, NULL, 0);
      return YES;
    }
  }
  return NO;
}
@end

int kiwi_cocoa_output_bar_place(GLFWwindow *window, int x, int y, int width, int height,
                                int scrollback, KiwiCocoaOutputAction callback) {
  @autoreleasepool {
    int bar_height = scrollback && width >= 420 ? 36 : 69;
    if (width < 320 || height < bar_height + 32) return 0;
    NSWindow *owner = kiwi_cocoa_native_window(window);
    NSView *content = owner.contentView;
    if (content == nil || !owner.visible) return -1;
    NSRect bounds = content.bounds;
    CGFloat top = content.isFlipped ? NSMinY(bounds) + y : NSMaxY(bounds) - y - bar_height;
    NSRect bounds_frame = NSMakeRect(NSMinX(bounds) + x, top, width, bar_height);
    KiwiCocoaOutputBar *bar = kiwi_cocoa_output_bar(owner);
    if (bar == nil) {
      bar = [[[KiwiCocoaOutputBar alloc] initWithFrame:bounds_frame] autorelease];
      objc_setAssociatedObject(owner, &kiwi_cocoa_output_bar_key, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [bar configureForScrollback:scrollback != 0];
    bar.frame = bounds_frame;
    [bar layoutControls];
    bar->action = callback;
    if (bar.superview == nil) {
      [content addSubview:bar];
      kiwi_cocoa_accessibility_set_overlay(content, bar);
      NSWindow * __block monitor_owner = owner;
      bar->key_monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        if (event.window != monitor_owner) return event;
        KiwiCocoaOutputBar *active_bar = kiwi_cocoa_output_bar(event.window);
        return [active_bar routeKeyEquivalent:event] ? nil : event;
      }];
    }
    return bar_height;
  }
}

int kiwi_cocoa_output_bar_height(GLFWwindow *window) {
  KiwiCocoaOutputBar *bar = kiwi_cocoa_output_bar(kiwi_cocoa_native_window(window));
  return bar != nil && bar.superview != nil ? (int)NSHeight(bar.frame) : 0;
}

void kiwi_cocoa_output_bar_update(GLFWwindow *window, const char *command, const char *query, const char *status, int filter) {
  @autoreleasepool {
    KiwiCocoaOutputBar *bar = kiwi_cocoa_output_bar(kiwi_cocoa_native_window(window));
    if (bar == nil || bar.superview == nil) return;
    bar->updating = YES;
    NSString *title = [NSString stringWithUTF8String:command] ?: @"";
    bar->heading.stringValue = title;
    bar->heading.toolTip = title;
    NSString *detail = [NSString stringWithUTF8String:status] ?: @"";
    bar->status.stringValue = detail;
    bar->status.toolTip = detail;
    bar->filter.state = filter ? NSControlStateValueOn : NSControlStateValueOff;
    NSTextView *editor = (NSTextView *)bar->entry.currentEditor;
    NSString *value = [NSString stringWithUTF8String:query] ?: @"";
    if (!editor.hasMarkedText && ![value isEqualToString:editor ? editor.string : bar->entry.stringValue]) {
      if (editor != nil) {
        NSUInteger caret = MIN(editor.selectedRange.location, value.length);
        editor.string = value;
        editor.selectedRange = NSMakeRange(caret, 0);
      }
      bar->entry.stringValue = value;
    }
    bar->updating = NO;
  }
}

void kiwi_cocoa_output_bar_focus(GLFWwindow *window, int entry) {
  @autoreleasepool {
    NSWindow *owner = kiwi_cocoa_native_window(window);
    KiwiCocoaOutputBar *bar = kiwi_cocoa_output_bar(owner);
    if (bar == nil || bar.superview == nil) return;
    bar->updating = YES;
    [owner makeFirstResponder:entry ? (NSView *)bar->entry : owner.contentView];
    bar->updating = NO;
  }
}

static BOOL kiwi_cocoa_output_bar_contains_focus(KiwiCocoaOutputBar *bar) {
  if (bar == nil || bar.superview == nil) return NO;
  NSResponder *responder = bar.window.firstResponder;
  NSText *editor = bar->entry.currentEditor;
  return (editor != nil && responder == editor)
    || ([responder isKindOfClass:NSView.class] && [(NSView *)responder isDescendantOf:bar]);
}

int kiwi_cocoa_output_bar_has_focus(GLFWwindow *window) {
  return kiwi_cocoa_output_bar_contains_focus(kiwi_cocoa_output_bar(kiwi_cocoa_native_window(window)));
}

void kiwi_cocoa_output_bar_hide(GLFWwindow *window) {
  @autoreleasepool {
    NSWindow *owner = kiwi_cocoa_native_window(window);
    KiwiCocoaOutputBar *bar = kiwi_cocoa_output_bar(owner);
    if (bar == nil || bar.superview == nil) return;
    bar->action = NULL;
    [NSEvent removeMonitor:bar->key_monitor];
    bar->key_monitor = nil;
    if (kiwi_cocoa_output_bar_contains_focus(bar)) [owner makeFirstResponder:owner.contentView];
    [bar removeFromSuperview];
    kiwi_cocoa_accessibility_set_overlay(owner.contentView, nil);
  }
}

/* Process-local events exercise AppKit without driving the user's desktop or pasteboard. */
int kiwi_cocoa_output_bar_input_smoke(GLFWwindow *window, const char *verb, const char *value) {
  @autoreleasepool {
    NSWindow *owner = kiwi_cocoa_native_window(window);
    KiwiCocoaOutputBar *bar = kiwi_cocoa_output_bar(owner);
    NSString *operation = [NSString stringWithUTF8String:verb];
    NSString *text = [NSString stringWithUTF8String:value];
    BOOL shown = bar != nil && bar.superview != nil;
    NSTextView *editor = shown ? (NSTextView *)bar->entry.currentEditor : nil;
    if ([operation isEqualToString:@"terminal-focus"]) {
      NSResponder *responder = owner.firstResponder;
      return responder == owner.contentView || [responder isKindOfClass:NSClassFromString(@"KiwiCocoaTextInputView")];
    }
    if ([operation isEqualToString:@"ax-group"]) {
      return shown && [owner.contentView.accessibilityChildren containsObject:bar] &&
        [bar.accessibilityRole isEqualToString:NSAccessibilityGroupRole] &&
        [bar.accessibilityChildren containsObject:bar->entry];
    }
    if ([operation isEqualToString:@"selection"]) return editor.selectedRange.length == editor.string.length;
    if ([operation isEqualToString:@"editor-focus"]) return editor != nil && owner.firstResponder == editor;
    if ([operation isEqualToString:@"click"]) {
      if (!shown) return 0;
      NSView *target = bar->entry;
      if ([text isEqualToString:@"next"]) target = bar->next;
      else if ([text isEqualToString:@"previous"]) target = bar->previous;
      else if ([text isEqualToString:@"copy"] && !bar->scrollback) target = bar->copy;
      else if ([text isEqualToString:@"filter"]) target = bar->filter;
      NSPoint location = [target convertPoint:NSMakePoint(NSMidX(target.bounds), NSMidY(target.bounds)) toView:nil];
      NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:location modifierFlags:0
                                        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:owner.windowNumber
                                          context:nil eventNumber:0 clickCount:1 pressure:1];
      NSView *hit = [owner.contentView hitTest:[owner.contentView convertPoint:location fromView:nil]];
      if (hit != target && ![hit isDescendantOf:target]) return 0;
      // Trigger buttons without AppKit's blocking mouse tracking loop.
      if ([target isKindOfClass:NSButton.class]) [(NSButton *)target performClick:nil];
      else {
        NSEvent *release = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:location modifierFlags:0
                                             timestamp:event.timestamp windowNumber:owner.windowNumber context:nil
                                           eventNumber:0 clickCount:1 pressure:0];
        [NSApp postEvent:release atStart:YES];
        [owner sendEvent:event];
      }
      return 1;
    }
    if ([operation isEqualToString:@"paste"] || [operation isEqualToString:@"compose"]) {
      if (editor == nil) return 0;
      if ([operation isEqualToString:@"compose"]) {
        [editor setMarkedText:text selectedRange:NSMakeRange(text.length, 0) replacementRange:NSMakeRange(NSNotFound, 0)];
        if (!editor.hasMarkedText) return 0;
        [editor insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
        return !editor.hasMarkedText;
      }
      NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
      [board setString:text forType:NSPasteboardTypeString];
      BOOL result = [editor readSelectionFromPasteboard:board];
      [board releaseGlobally];
      return result;
    }
    NSEventModifierFlags flags = 0;
    unsigned short key = 0;
    if ([operation isEqualToString:@"find"]) {
      text = @"f"; flags = NSEventModifierFlagCommand; key = kVK_ANSI_F;
    } else if ([operation isEqualToString:@"select-all"]) {
      text = @"a"; flags = NSEventModifierFlagCommand; key = kVK_ANSI_A;
    } else if ([operation isEqualToString:@"escape"]) {
      text = @"\033"; key = kVK_Escape;
    } else if ([operation isEqualToString:@"enter"]) {
      text = @"\r"; key = kVK_Return;
    } else if (![operation isEqualToString:@"type"] || editor == nil) return 0;
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags
                                   timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:owner.windowNumber
                                     context:nil characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:key];
    // A terminal Find shortcut should reach the test-owned terminal even when
    // another AppKit window just became key during a pane or tab transition.
    BOOL terminalFind = editor == nil && [operation isEqualToString:@"find"];
    NSEvent *release = [NSEvent keyEventWithType:NSEventTypeKeyUp location:NSZeroPoint modifierFlags:flags
                                      timestamp:event.timestamp windowNumber:owner.windowNumber context:nil
                                     characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:key];
    if (terminalFind) {
      [owner sendEvent:event];
      [owner sendEvent:release];
    } else {
      [NSApp sendEvent:event];
      [NSApp sendEvent:release];
    }
    return 1;
  }
}

static BOOL kiwi_cocoa_output_bar_edit_action(NSWindow *window, uint32_t action) {
  return [kiwi_cocoa_output_bar(window) routeEditAction:action];
}

@interface KiwiCocoaClipboardToast : NSVisualEffectView {
  NSTextField *_message;
  NSTimer *_expiry;
}
@property(nonatomic, readonly) int kind;
- (void)presentInView:(NSView *)view kind:(int)kind;
- (void)presentInView:(NSView *)view text:(NSString *)text kind:(int)kind;
- (void)dismiss;
@end

static char kiwi_cocoa_clipboard_toast_key;

@implementation KiwiCocoaClipboardToast
- (id)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (self == nil) return nil;
  self.material = NSVisualEffectMaterialHUDWindow;
  self.blendingMode = NSVisualEffectBlendingModeWithinWindow;
  self.state = NSVisualEffectStateActive;
  self.wantsLayer = YES;
  self.layer.cornerRadius = 8;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  self.layer.masksToBounds = YES;
  [self setAccessibilityElement:NO];
  _message = [NSTextField labelWithString:@""];
  _message.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
  _message.alignment = NSTextAlignmentCenter;
  _message.autoresizingMask = NSViewWidthSizable;
  [self addSubview:_message];
  return self;
}

- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }

- (void)dismiss {
  [_expiry invalidate];
  _expiry = nil;
  _kind = 0;
  [self removeFromSuperview];
}

- (void)expired:(NSTimer *)timer {
  if (timer != _expiry) return;
  if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) { [self dismiss]; return; }
  _expiry = nil;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
    context.duration = 0.25;
    self.animator.alphaValue = 0;
  } completionHandler:^{ if (self->_expiry == nil) [self dismiss]; }]; // unless another message came meanwhile
}

- (void)presentInView:(NSView *)view kind:(int)kind {
  NSArray<NSString *> *texts = @[ @"Copied", @"Pasted", @"Too much text to copy", @"Couldn't copy", @"Too much text to paste",
    @"Couldn't paste", @"No text to paste", @"Not sent: the program isn't reading input",
    @"Folds as it leaves the screen", @"No finished output to fold", @"Finished output folded", @"Folded output opened",
    @"No finished command to pin", @"Can't pin: this shell doesn't say what ran", @"Can't pin: it didn't run on this Mac",
    @"No room for another pane" ];
  [self presentInView:view text:texts[(NSUInteger)kind - 1] kind:kind];
}

- (void)presentInView:(NSView *)view text:(NSString *)text kind:(int)kind {
  [_expiry invalidate];
  _kind = kind;
  _message.stringValue = text;
  [_message sizeToFit];
  CGFloat width = MAX(92, NSWidth(_message.frame) + 24);
  CGFloat height = 30;
  NSRect bounds = view.bounds;
  CGFloat y = view.isFlipped ? NSMaxY(bounds) - height - 14 : NSMinY(bounds) + 14;
  NSRect place = NSMakeRect(NSMidX(bounds) - width / 2, y, width, height);
  for (NSView *other in view.subviews) { // above rewind's timeline
    if (![NSStringFromClass(other.class) hasSuffix:@"KiwiRewindBar"] || !NSIntersectsRect(other.frame, place)) continue;
    place.origin.y = view.isFlipped ? NSMinY(other.frame) - height - 10 : NSMaxY(other.frame) + 10;
  }
  self.frame = place;
  self.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin |
    (view.isFlipped ? NSViewMinYMargin : NSViewMaxYMargin);
  _message.frame = NSMakeRect(0, floor((height - NSHeight(_message.frame)) / 2), width, NSHeight(_message.frame));
  if (self.superview == nil) {
    self.alphaValue = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 1 : 0;
    [view addSubview:self];
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
    context.duration = 0.12;
    self.animator.alphaValue = 1;
  } completionHandler:nil];
  _expiry = [NSTimer timerWithTimeInterval:1.7 target:self selector:@selector(expired:) userInfo:nil repeats:NO];
  [[NSRunLoop mainRunLoop] addTimer:_expiry forMode:NSRunLoopCommonModes];
  NSAccessibilityPostNotificationWithUserInfo(view, NSAccessibilityAnnouncementRequestedNotification, @{
    NSAccessibilityAnnouncementKey: text,
    NSAccessibilityPriorityKey: @(NSAccessibilityPriorityLow),
  });
}
@end

static void kiwi_cocoa_toast(GLFWwindow *window, int kind, const char *words) {
  @autoreleasepool {
    NSWindow *owner = kiwi_cocoa_native_window(window);
    if (owner == nil) return;
    KiwiCocoaClipboardToast *toast = objc_getAssociatedObject(owner, &kiwi_cocoa_clipboard_toast_key);
    NSString *text = words == NULL ? nil : [NSString stringWithUTF8String:words];
    if (text == nil && (kind < 1 || kind > 16)) { [toast dismiss]; return; }
    if (!owner.visible || owner.miniaturized || owner.contentView == nil) return;
    if (toast == nil) {
      toast = [[[KiwiCocoaClipboardToast alloc] initWithFrame:NSZeroRect] autorelease];
      objc_setAssociatedObject(owner, &kiwi_cocoa_clipboard_toast_key, toast, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (text != nil) [toast presentInView:owner.contentView text:text kind:kind];
    else [toast presentInView:owner.contentView kind:kind];
  }
}

void kiwi_cocoa_clipboard_toast(GLFWwindow *window, int kind) { kiwi_cocoa_toast(window, kind, NULL); }

// The same small message with any text. The check sees it as kind 100.
void kiwi_cocoa_notice(GLFWwindow *window, const char *text) { kiwi_cocoa_toast(window, 100, text); }

void kiwi_cocoa_hide_pointer(void) { [NSCursor setHiddenUntilMouseMoves:YES]; }

int kiwi_cocoa_reduce_motion(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 1 : 0; }

int kiwi_cocoa_clipboard_toast_test_kind(GLFWwindow *window) {
  KiwiCocoaClipboardToast *toast = objc_getAssociatedObject(kiwi_cocoa_native_window(window), &kiwi_cocoa_clipboard_toast_key);
  return toast.superview == nil ? 0 : toast.kind;
}

int kiwi_inbox_edit_action(void *window, const char *selector); // native/inbox.swift
int kiwi_text_edit_action(void *window, const char *name); // native/notes.swift
static int (*kiwi_browser_edit)(void *window, const char *name); // native/browser, once it is loaded
void kiwi_cocoa_set_browser_edit(void *edit) { kiwi_browser_edit = (int (*)(void *, const char *))edit; }

@implementation KiwiCocoaMenuDispatcher
- (void)windowDidBecomeKey:(NSNotification *)notification {
  KiwiCocoaMenuRegistration *registration = kiwi_cocoa_menu_registration_for_window(notification.object);
  if (registration != nil) kiwi_cocoa_active_menu_registration = registration;
}

- (void)invokeAction:(id)sender {
  if (sender == nil || ![sender respondsToSelector:@selector(tag)]) return;
  NSInteger tag = [sender tag];
  if (tag <= 0 || tag > UINT32_MAX) return;
  uint32_t action = (uint32_t)tag;
  if (!kiwi_cocoa_menu_action_is_valid(action)) return;
  NSWindow *key_window = NSApp.keyWindow ?: NSApp.mainWindow;
  KiwiCocoaMenuRegistration *registration = kiwi_cocoa_menu_registration_for_window(key_window);
  if (registration == nil) registration = kiwi_cocoa_active_menu_registration ?:
      kiwi_cocoa_menu_registrations.allValues.firstObject; // only a hidden quick terminal may be left
  const char *text_edit = action == KIWI_ACTION_COPY ? "copy" : action == KIWI_ACTION_PASTE ? "paste" : action == KIWI_ACTION_SELECT_ALL ? "selectAll"
    : action == KIWI_ACTION_SEARCH ? "search" : action == KIWI_ACTION_SEARCH_NEXT ? "search-next" : action == KIWI_ACTION_SEARCH_PREVIOUS ? "search-previous"
    : action == KIWI_COCOA_MENU_CLOSE_PANE ? "close" : NULL;
  if (text_edit != NULL && kiwi_browser_edit != NULL && kiwi_browser_edit((__bridge void *)key_window, text_edit)) return;
  if (text_edit != NULL && kiwi_text_edit_action(key_window, text_edit)) return;
  SEL edit = action == KIWI_ACTION_COPY ? @selector(copy:)
    : action == KIWI_ACTION_PASTE ? @selector(paste:)
    : action == KIWI_ACTION_SELECT_ALL ? @selector(selectAll:) : NULL;
  if (edit != NULL || action == KIWI_ACTION_SEARCH || action == KIWI_ACTION_SEARCH_NEXT ||
      action == KIWI_ACTION_SEARCH_PREVIOUS) {
    if (kiwi_cocoa_tools_edit_action(key_window, edit)) return;
    if (registration != nil && key_window != registration->owner &&
        kiwi_cocoa_tools_edit_action(registration->owner, edit)) return;
  }
  if (edit != NULL && kiwi_inbox_edit_action(key_window, sel_getName(edit))) return;
  if (kiwi_cocoa_output_bar_edit_action(key_window, action)) return;
  if (registration != nil && registration->callback != NULL) {
    registration->callback(registration->userdata, action);
  }
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
  (void)toolbar;
  return @[
      KIWI_COCOA_TOOLBAR_NEW_TAB,
      KIWI_COCOA_TOOLBAR_SPLIT_RIGHT,
      KIWI_COCOA_TOOLBAR_SPLIT_DOWN,
      KIWI_COCOA_TOOLBAR_COMMAND_PALETTE,
      KIWI_COCOA_TOOLBAR_SETTINGS,
      NSToolbarFlexibleSpaceItemIdentifier,
  ];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
  (void)toolbar;
  return @[
      KIWI_COCOA_TOOLBAR_NEW_TAB,
      KIWI_COCOA_TOOLBAR_SPLIT_RIGHT,
      KIWI_COCOA_TOOLBAR_SPLIT_DOWN,
      NSToolbarFlexibleSpaceItemIdentifier,
      KIWI_COCOA_TOOLBAR_COMMAND_PALETTE,
      KIWI_COCOA_TOOLBAR_SETTINGS,
  ];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
    itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
willBeInsertedIntoToolbar:(BOOL)willBeInserted {
  (void)toolbar;
  (void)willBeInserted;
  uint32_t action = kiwi_cocoa_toolbar_action(identifier);
  NSString *label = kiwi_cocoa_toolbar_label(action);
  if (label == nil) return nil;
  NSToolbarItem *item = [[[NSToolbarItem alloc] initWithItemIdentifier:identifier] autorelease];
  item.label = label;
  item.paletteLabel = label;
  item.toolTip = label;
  if (@available(macOS 11.0, *)) {
    // Small, medium-weight symbols in a bordered item match the compact
    // toolbars of Apple's own apps rather than the oversized default.
    NSImageSymbolConfiguration *configuration =
        [NSImageSymbolConfiguration configurationWithPointSize:13
                                                        weight:NSFontWeightMedium
                                                         scale:NSImageSymbolScaleSmall];
    item.image = [[NSImage imageWithSystemSymbolName:kiwi_cocoa_toolbar_symbol(action)
                           accessibilityDescription:label] imageWithSymbolConfiguration:configuration];
    item.bordered = YES;
  }
  item.tag = (NSInteger)action;
  item.target = self;
  item.action = @selector(invokeAction:);
  return item;
}
@end

@implementation KiwiCocoaAutomationDispatcher
- (void)handleAppleEvent:(NSAppleEventDescriptor *)event withReplyEvent:(NSAppleEventDescriptor *)reply {
  if (event == nil || reply == nil || event.eventClass != KIWI_COCOA_AUTOMATION_CLASS) return;
  uint32_t action = kiwi_cocoa_automation_action_for_event(event.eventID);
  NSWindow *key_window = NSApp.keyWindow ?: NSApp.mainWindow;
  KiwiCocoaAutomationRegistration *registration = kiwi_cocoa_automation_registration_for_window(key_window);
  if (registration == nil) registration = kiwi_cocoa_active_automation_registration;
  BOOL accepted = action != 0 && registration != nil && registration->callback != NULL && registration->callback(registration->userdata, action) != 0;
  [reply setParamDescriptor:[NSAppleEventDescriptor descriptorWithBoolean:accepted] forKeyword:keyDirectObject];
  if (!accepted) {
    [reply setParamDescriptor:[NSAppleEventDescriptor descriptorWithInt32:errAEEventFailed] forKeyword:keyErrorNumber];
    [reply setParamDescriptor:[NSAppleEventDescriptor descriptorWithString:@"Kiwi could not perform the requested automation action."] forKeyword:keyErrorString];
  }
}
@end

static void kiwi_cocoa_install_automation(void) {
  if (kiwi_cocoa_automation_dispatcher != nil) return;
  static const uint32_t event_identifiers[] = {
      KIWI_COCOA_AUTOMATION_NEW_WINDOW,
      KIWI_COCOA_AUTOMATION_NEW_TAB,
      KIWI_COCOA_AUTOMATION_NEXT_TAB,
      KIWI_COCOA_AUTOMATION_CLOSE_PANE,
      KIWI_COCOA_AUTOMATION_SPLIT_RIGHT,
      KIWI_COCOA_AUTOMATION_SPLIT_DOWN,
      KIWI_COCOA_AUTOMATION_RELOAD_CONFIGURATION,
      KIWI_COCOA_AUTOMATION_OPEN_CONFIGURATION,
  };
  kiwi_cocoa_automation_registrations = [[NSMutableDictionary alloc] init];
  kiwi_cocoa_automation_dispatcher = [[KiwiCocoaAutomationDispatcher alloc] init];
  NSAppleEventManager *manager = [NSAppleEventManager sharedAppleEventManager];
  for (size_t index = 0; index < sizeof(event_identifiers) / sizeof(event_identifiers[0]); index += 1) {
    [manager setEventHandler:kiwi_cocoa_automation_dispatcher
                 andSelector:@selector(handleAppleEvent:withReplyEvent:)
               forEventClass:KIWI_COCOA_AUTOMATION_CLASS andEventID:event_identifiers[index]];
  }
}

int kiwi_cocoa_automation_install(GLFWwindow *window, KiwiCocoaAutomationCallback callback, void *userdata) {
  @autoreleasepool {
    if (![NSThread isMainThread] || window == NULL || callback == NULL) {
      kiwi_surface_set_error("Cocoa automation installation needs a main-thread window and callback");
      return 0;
    }
    NSValue *key = kiwi_cocoa_menu_window_key(window);
    if (key == nil) {
      kiwi_surface_set_error("GLFW did not expose a Cocoa window for automation");
      return 0;
    }
    kiwi_cocoa_install_automation();
    KiwiCocoaAutomationRegistration *registration = [[KiwiCocoaAutomationRegistration alloc] init];
    registration->callback = callback;
    registration->userdata = userdata;
    [kiwi_cocoa_automation_registrations setObject:registration forKey:key];
    if (NSApp.keyWindow == glfwGetCocoaWindow(window) || kiwi_cocoa_active_automation_registration == nil) {
      kiwi_cocoa_active_automation_registration = registration;
    }
    [registration release];
    return 1;
  }
}

void kiwi_cocoa_automation_remove(GLFWwindow *window) {
  @autoreleasepool {
    NSValue *key = kiwi_cocoa_menu_window_key(window);
    KiwiCocoaAutomationRegistration *registration = key == nil ? nil : [kiwi_cocoa_automation_registrations objectForKey:key];
    if (registration == kiwi_cocoa_active_automation_registration) kiwi_cocoa_active_automation_registration = nil;
    if (key != nil && kiwi_cocoa_automation_registrations != nil) [kiwi_cocoa_automation_registrations removeObjectForKey:key];
  }
}

int kiwi_cocoa_automation_invoke_smoke(GLFWwindow *window, uint32_t action) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      kiwi_surface_set_error("Cocoa automation smoke needs the main thread");
      return 0;
    }
    uint32_t event_identifier = kiwi_cocoa_automation_event_for_action(action);
    KiwiCocoaAutomationRegistration *registration = kiwi_cocoa_automation_registration(window);
    if (event_identifier == 0 || registration == nil || registration->callback == NULL || kiwi_cocoa_automation_dispatcher == nil) {
      kiwi_surface_set_error("Cocoa automation smoke needs an installed bounded action callback");
      return 0;
    }
    kiwi_cocoa_active_automation_registration = registration;
    NSAppleEventDescriptor *event = [NSAppleEventDescriptor appleEventWithEventClass:KIWI_COCOA_AUTOMATION_CLASS
                                                                              eventID:event_identifier
                                                                     targetDescriptor:nil
                                                                             returnID:kAutoGenerateReturnID
                                                                        transactionID:kAnyTransactionID];
    NSAppleEventDescriptor *reply = [NSAppleEventDescriptor recordDescriptor];
    [kiwi_cocoa_automation_dispatcher handleAppleEvent:event withReplyEvent:reply];
    NSAppleEventDescriptor *result = [reply paramDescriptorForKeyword:keyDirectObject];
    if (result != nil && result.booleanValue) return 1;
    kiwi_surface_set_error("Cocoa automation smoke action was rejected by the live controller");
    return 0;
  }
}

static NSMenuItem *kiwi_cocoa_menu_item(NSString *title, uint32_t action) {
  NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:title action:@selector(invokeAction:)
                                            keyEquivalent:@""] autorelease];
  item.target = kiwi_cocoa_menu_dispatcher;
  item.tag = (NSInteger)action;
  return item;
}

static void kiwi_cocoa_install_window_toolbar(NSWindow *window) {
  if (window == nil || kiwi_cocoa_menu_dispatcher == nil || !(window.styleMask & NSWindowStyleMaskTitled)) return;
  NSToolbar *existing = window.toolbar;
  if ([existing.identifier isEqualToString:KIWI_COCOA_TOOLBAR_IDENTIFIER]) return;
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:KIWI_COCOA_TOOLBAR_IDENTIFIER];
  toolbar.delegate = kiwi_cocoa_menu_dispatcher;
  toolbar.allowsUserCustomization = NO;
  toolbar.autosavesConfiguration = NO;
  if (@available(macOS 11.0, *)) toolbar.displayMode = NSToolbarDisplayModeIconOnly;
  else toolbar.displayMode = NSToolbarDisplayModeLabelOnly;
  window.toolbar = toolbar;
  if ([window respondsToSelector:@selector(setToolbarStyle:)]) {
    window.toolbarStyle = NSWindowToolbarStyleUnifiedCompact;
  }
  [toolbar release];
}

static NSMenuItem *kiwi_cocoa_standard_item(NSString *title, SEL action, NSString *key,
                                            NSEventModifierFlags modifiers) {
  NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key] autorelease];
  item.keyEquivalentModifierMask = modifiers;
  return item;
}

static NSMenu *kiwi_cocoa_add_menu(NSMenu *bar, NSString *title) {
  NSMenuItem *holder = [[[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""] autorelease];
  NSMenu *menu = [[[NSMenu alloc] initWithTitle:title] autorelease];
  holder.submenu = menu;
  [bar addItem:holder];
  return menu;
}

/* Secure event input is one switch for the whole Mac: while any app holds it, no app can
   watch the keyboard and other apps' global shortcuts stop. Hold it only while Kiwi is in
   front, and keep every Enable matched by one Disable. */
static NSMenuItem *kiwi_secure_input_item; /* owned by the main menu, which is never replaced */
static BOOL kiwi_secure_input_wanted, kiwi_secure_input_holding;

static void kiwi_secure_input_sync(BOOL active) {
  const BOOL hold = kiwi_secure_input_wanted && active;
  if (hold == kiwi_secure_input_holding) return;
  if (hold) kiwi_secure_input_holding = EnableSecureEventInput() == noErr;
  else {
    DisableSecureEventInput();
    kiwi_secure_input_holding = NO;
  }
}

int kiwi_cocoa_secure_input(int wanted, int checked) {
  @autoreleasepool {
    if (![NSThread isMainThread]) return 0;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
      [center addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:nil
                      usingBlock:^(NSNotification *note) { (void)note; kiwi_secure_input_sync(YES); }];
      for (NSNotificationName name in @[NSApplicationWillResignActiveNotification, NSApplicationWillTerminateNotification])
        [center addObserverForName:name object:nil queue:nil
                        usingBlock:^(NSNotification *note) { (void)note; kiwi_secure_input_sync(NO); }];
    });
    kiwi_secure_input_wanted = wanted != 0;
    kiwi_secure_input_item.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
    kiwi_secure_input_sync(NSApp.isActive || kiwi_quick_has_keyboard());
    return kiwi_secure_input_holding;
  }
}

int kiwi_cocoa_secure_input_holding(void) { return kiwi_secure_input_holding; }

// Started from a shell there is no app bundle, so the Dock and alerts would show a blank icon.
static void kiwi_cocoa_set_icon(void) {
  if ([NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleIconFile"] != nil) return;
  NSString *root = NSProcessInfo.processInfo.environment[@"KIWI_ROOT"] ?: NSFileManager.defaultManager.currentDirectoryPath;
  for (NSString *path in @[@"Kiwi.app/Contents/Resources/Kiwi.icns", @"packaging/macos/Kiwi.icns"]) {
    NSImage *icon = [[NSImage alloc] initWithContentsOfFile:[root stringByAppendingPathComponent:path]];
    if (icon == nil) continue;
    for (NSImageRep *size in icon.representations.copy) if (size.pixelsWide > 256) [icon removeRepresentation:size]; // several MiB each
    NSApp.applicationIconImage = icon;
    return;
  }
}

static NSMenuItem *kiwi_menu_bar_menu_item, *kiwi_notch_menu_item;
static NSControlStateValue kiwi_notch_checked;
static NSControlStateValue kiwi_menu_bar_checked; /* settings are read before the menu exists */

static void kiwi_cocoa_install_main_menu(void) {
  if (kiwi_cocoa_menu_dispatcher != nil) return;
  // after the first window, which should not wait for it
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ kiwi_cocoa_set_icon(); });
  kiwi_cocoa_menu_registrations = [[NSMutableDictionary alloc] init];
  kiwi_cocoa_menu_dispatcher = [[KiwiCocoaMenuDispatcher alloc] init];
  [[NSNotificationCenter defaultCenter] addObserver:kiwi_cocoa_menu_dispatcher
                                           selector:@selector(windowDidBecomeKey:)
                                               name:NSWindowDidBecomeKeyNotification object:nil];

  NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Kiwi"];
  NSEventModifierFlags command = NSEventModifierFlagCommand;

  // Application menu, in the order of the macOS Human Interface Guidelines.
  NSMenu *application_menu = kiwi_cocoa_add_menu(menu, @"Kiwi");
  [application_menu addItem:kiwi_cocoa_standard_item(@"About Kiwi", @selector(orderFrontStandardAboutPanel:), @"", 0)];
  [application_menu addItem:[NSMenuItem separatorItem]];
  [application_menu addItem:kiwi_cocoa_menu_item(@"Settings…", KIWI_ACTION_SHOW_SETTINGS)];
  [application_menu addItem:kiwi_cocoa_menu_item(@"Open Settings File", KIWI_COCOA_MENU_OPEN_CONFIGURATION)];
  [application_menu addItem:kiwi_cocoa_menu_item(@"Reload Configuration", KIWI_COCOA_MENU_RELOAD_CONFIGURATION)];
  [application_menu addItem:[NSMenuItem separatorItem]];
  kiwi_secure_input_item = kiwi_cocoa_menu_item(@"Secure Keyboard Entry", KIWI_ACTION_TOGGLE_SECURE_INPUT);
  [application_menu addItem:kiwi_secure_input_item];
  kiwi_menu_bar_menu_item = kiwi_cocoa_menu_item(@"Show in Menu Bar", KIWI_ACTION_TOGGLE_MENU_BAR_ITEM);
  kiwi_menu_bar_menu_item.state = kiwi_menu_bar_checked;
  [application_menu addItem:kiwi_menu_bar_menu_item];
  kiwi_notch_menu_item = kiwi_cocoa_menu_item(@"Show in the Notch", KIWI_ACTION_TOGGLE_NOTCH_PANEL);
  kiwi_notch_menu_item.state = kiwi_notch_checked;
  [application_menu addItem:kiwi_notch_menu_item];
  [application_menu addItem:[NSMenuItem separatorItem]];
  NSMenuItem *services = kiwi_cocoa_standard_item(@"Services", nil, @"", 0);
  NSMenu *services_menu = [[[NSMenu alloc] initWithTitle:@"Services"] autorelease];
  services.submenu = services_menu;
  [application_menu addItem:services];
  NSApp.servicesMenu = services_menu;
  [application_menu addItem:[NSMenuItem separatorItem]];
  [application_menu addItem:kiwi_cocoa_standard_item(@"Hide Kiwi", @selector(hide:), @"h", command)];
  [application_menu addItem:kiwi_cocoa_standard_item(@"Hide Others", @selector(hideOtherApplications:), @"h",
                                                     command | NSEventModifierFlagOption)];
  [application_menu addItem:kiwi_cocoa_standard_item(@"Show All", @selector(unhideAllApplications:), @"", 0)];
  [application_menu addItem:[NSMenuItem separatorItem]];
  NSMenuItem *quit = kiwi_cocoa_menu_item(@"Quit Kiwi", KIWI_ACTION_QUIT_APPLICATION);
  quit.keyEquivalent = @"q";
  quit.keyEquivalentModifierMask = command;
  [application_menu addItem:quit];

  NSMenu *file_menu = kiwi_cocoa_add_menu(menu, @"File");
  [file_menu addItem:kiwi_cocoa_menu_item(@"New Window", KIWI_COCOA_MENU_NEW_WINDOW)];
  [file_menu addItem:kiwi_cocoa_menu_item(@"New Tab", KIWI_COCOA_MENU_NEW_TAB)];
  [file_menu addItem:[NSMenuItem separatorItem]];
  [file_menu addItem:kiwi_cocoa_menu_item(@"Open Project…", KIWI_ACTION_OPEN_PROJECT)];
  [file_menu addItem:kiwi_cocoa_menu_item(@"Save Project…", KIWI_ACTION_SAVE_PROJECT)];
  [file_menu addItem:[NSMenuItem separatorItem]];
  [file_menu addItem:kiwi_cocoa_menu_item(@"Split Right", KIWI_COCOA_MENU_SPLIT_RIGHT)];
  [file_menu addItem:kiwi_cocoa_menu_item(@"Split Down", KIWI_COCOA_MENU_SPLIT_DOWN)];
  [file_menu addItem:[NSMenuItem separatorItem]];
  [file_menu addItem:kiwi_cocoa_menu_item(@"Close", KIWI_COCOA_MENU_CLOSE_PANE)];
  [file_menu addItem:kiwi_cocoa_standard_item(@"Close Window", @selector(performClose:), @"w",
                                              command | NSEventModifierFlagShift)];

  NSMenu *edit_menu = kiwi_cocoa_add_menu(menu, @"Edit");
  [edit_menu addItem:kiwi_cocoa_menu_item(@"Copy", KIWI_ACTION_COPY)];
  [edit_menu addItem:kiwi_cocoa_menu_item(@"Paste", KIWI_ACTION_PASTE)];
  [edit_menu addItem:kiwi_cocoa_menu_item(@"Select All", KIWI_ACTION_SELECT_ALL)];
  [edit_menu addItem:[NSMenuItem separatorItem]];
  NSMenuItem *compare = kiwi_cocoa_standard_item(@"Compare", nil, @"", 0);
  compare.submenu = [[[NSMenu alloc] initWithTitle:@"Compare"] autorelease];
  [compare.submenu addItem:kiwi_cocoa_menu_item(@"Compare From Here", KIWI_ACTION_COMPARE_FROM)];
  [compare.submenu addItem:kiwi_cocoa_menu_item(@"Compare With This", KIWI_ACTION_COMPARE_WITH)];
  [compare.submenu addItem:kiwi_cocoa_menu_item(@"Compare With Clipboard", KIWI_ACTION_COMPARE_CLIPBOARD)];
  [compare.submenu addItem:kiwi_cocoa_menu_item(@"Compare Texts…", KIWI_ACTION_COMPARE_TEXTS)];
  [edit_menu addItem:compare];
  [edit_menu addItem:kiwi_cocoa_menu_item(@"Add to Notes", KIWI_ACTION_ADD_TO_NOTES)];
  [edit_menu addItem:[NSMenuItem separatorItem]];
  [edit_menu addItem:kiwi_cocoa_menu_item(@"Clear Scrollback", KIWI_ACTION_CLEAR_SCROLLBACK)];
  [edit_menu addItem:[NSMenuItem separatorItem]];
  NSMenuItem *find = kiwi_cocoa_standard_item(@"Find", nil, @"", 0);
  NSMenu *find_menu = [[[NSMenu alloc] initWithTitle:@"Find"] autorelease];
  [find_menu addItem:kiwi_cocoa_menu_item(@"Find…", KIWI_ACTION_SEARCH)];
  [find_menu addItem:kiwi_cocoa_menu_item(@"Search All Tabs", KIWI_ACTION_SEARCH_ALL_TABS)];
  [find_menu addItem:kiwi_cocoa_menu_item(@"Find Regular Expression…", KIWI_ACTION_SEARCH_REGEX)];
  [find_menu addItem:kiwi_cocoa_menu_item(@"Find Next", KIWI_ACTION_SEARCH_NEXT)];
  [find_menu addItem:kiwi_cocoa_menu_item(@"Find Previous", KIWI_ACTION_SEARCH_PREVIOUS)];
  find.submenu = find_menu;
  [edit_menu addItem:find];

  NSMenu *view_menu = kiwi_cocoa_add_menu(menu, @"View");
  [view_menu addItem:kiwi_cocoa_menu_item(@"Command Palette…", KIWI_COCOA_MENU_COMMAND_PALETTE)];
  [view_menu addItem:[NSMenuItem separatorItem]];
  [view_menu addItem:kiwi_cocoa_menu_item(@"Bigger", KIWI_ACTION_INCREASE_FONT_SIZE)];
  [view_menu addItem:kiwi_cocoa_menu_item(@"Smaller", KIWI_ACTION_DECREASE_FONT_SIZE)];
  [view_menu addItem:kiwi_cocoa_menu_item(@"Actual Size", KIWI_ACTION_RESET_FONT_SIZE)];
  [view_menu addItem:[NSMenuItem separatorItem]];
  [view_menu addItem:kiwi_cocoa_menu_item(@"Scroll to Top", KIWI_ACTION_SCROLL_TO_TOP)];
  [view_menu addItem:kiwi_cocoa_menu_item(@"Scroll to Bottom", KIWI_ACTION_SCROLL_TO_BOTTOM)];
  [view_menu addItem:kiwi_cocoa_menu_item(@"Rewind", KIWI_ACTION_REWIND)];
  [view_menu addItem:[NSMenuItem separatorItem]];
  // AppKit appends Show Tab Bar, Show All Tabs and Enter Full Screen to a menu titled View.

  NSMenu *window_menu = kiwi_cocoa_add_menu(menu, @"Window");
  [window_menu addItem:kiwi_cocoa_standard_item(@"Minimize", @selector(performMiniaturize:), @"m", command)];
  [window_menu addItem:kiwi_cocoa_standard_item(@"Zoom", @selector(performZoom:), @"", 0)];
  [window_menu addItem:[NSMenuItem separatorItem]];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Show Next Tab", KIWI_COCOA_MENU_NEXT_TAB)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Show Previous Tab", KIWI_ACTION_PREVIOUS_TAB)];
  [window_menu addItem:kiwi_cocoa_standard_item(@"Move Tab to New Window", @selector(moveTabToNewWindow:), @"", 0)];
  [window_menu addItem:kiwi_cocoa_standard_item(@"Merge All Windows", @selector(mergeAllWindows:), @"", 0)];
  [window_menu addItem:[NSMenuItem separatorItem]];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Select Next Pane", KIWI_ACTION_NEXT_PANE)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Select Previous Pane", KIWI_ACTION_PREVIOUS_PANE)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Zoom Pane", KIWI_ACTION_TOGGLE_PANE_ZOOM)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Equalize Panes", KIWI_ACTION_EQUALIZE_SPLITS)];
  [window_menu addItem:[NSMenuItem separatorItem]];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Move Session to New Window", KIWI_COCOA_MENU_MOVE_SESSION_NEW_WINDOW)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Move Session to Window…", KIWI_COCOA_MENU_MOVE_SESSION_SELECT_WINDOW)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Duplicate Session to New Window", KIWI_COCOA_MENU_DUPLICATE_SESSION_NEW_WINDOW)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Duplicate Session to Window…", KIWI_COCOA_MENU_DUPLICATE_SESSION_SELECT_WINDOW)];
  [window_menu addItem:[NSMenuItem separatorItem]];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Pane Overview", KIWI_ACTION_SHOW_OVERVIEW)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Quick Terminal", KIWI_ACTION_TOGGLE_QUICK_TERMINAL)];
  [window_menu addItem:[NSMenuItem separatorItem]];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Inbox", KIWI_ACTION_SHOW_INBOX)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Notes", KIWI_ACTION_SHOW_NOTES)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Preview", KIWI_ACTION_SHOW_BROWSER)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Switch Between Page and Shell", KIWI_ACTION_FOCUS_BROWSER)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Show Pane Waiting for You", KIWI_ACTION_SHOW_WAITING_PANE)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Files Changed by Agent", KIWI_ACTION_SHOW_AGENT_CHANGES)];
  [window_menu addItem:kiwi_cocoa_menu_item(@"Agent Timeline", KIWI_ACTION_SHOW_AGENT_TIMELINE)];
  [window_menu addItem:[NSMenuItem separatorItem]];
  [window_menu addItem:kiwi_cocoa_standard_item(@"Bring All to Front", @selector(arrangeInFront:), @"", 0)];

  NSMenu *help_menu = kiwi_cocoa_add_menu(menu, @"Help");

  NSApp.mainMenu = menu;
  NSApp.windowsMenu = window_menu;
  NSApp.helpMenu = help_menu;
  [menu release];
}

static void kiwi_cocoa_menu_visit(NSMenu *menu, void (^visit)(NSMenuItem *item)) {
  for (NSMenuItem *item in menu.itemArray) {
    if (item.submenu != nil) kiwi_cocoa_menu_visit(item.submenu, visit);
    else visit(item);
  }
}

void kiwi_cocoa_notch_checked(int checked) {
  kiwi_notch_checked = checked ? NSControlStateValueOn : NSControlStateValueOff;
  kiwi_notch_menu_item.state = kiwi_notch_checked;
}

void kiwi_cocoa_menu_bar_checked(int checked) {
  kiwi_menu_bar_checked = checked ? NSControlStateValueOn : NSControlStateValueOff;
  kiwi_menu_bar_menu_item.state = kiwi_menu_bar_checked;
}

/* Mirror the active keybindings as menu key equivalents. Only Kiwi's own items change,
   so the fixed system shortcuts (⌘Q, ⌘H, ⌘M, ⇧⌘W) stay put. Returns the items updated. */
int kiwi_cocoa_menu_set_shortcut(uint32_t action, const char *key, uint32_t modifiers) {
  @autoreleasepool {
    if (![NSThread isMainThread] || NSApp.mainMenu == nil || kiwi_cocoa_menu_dispatcher == nil) return 0;
    if (action == KIWI_ACTION_QUIT_APPLICATION) return 0;
    NSString *equivalent = key == NULL ? @"" : [NSString stringWithUTF8String:key];
    if (equivalent == nil || equivalent.length > 1) equivalent = @"";
    NSEventModifierFlags mask = 0;
    if (modifiers & 1) mask |= NSEventModifierFlagShift;
    if (modifiers & 2) mask |= NSEventModifierFlagControl;
    if (modifiers & 4) mask |= NSEventModifierFlagOption;
    if (modifiers & 8) mask |= NSEventModifierFlagCommand;
    if (equivalent.length == 0) mask = 0;
    __block int updated = 0;
    kiwi_cocoa_menu_visit(NSApp.mainMenu, ^(NSMenuItem *item) {
      if (item.target != kiwi_cocoa_menu_dispatcher || item.action != @selector(invokeAction:) ||
          (uint32_t)item.tag != action) return;
      item.keyEquivalent = equivalent;
      item.keyEquivalentModifierMask = mask;
      updated += 1;
    });
    return updated;
  }
}

/* Report one item's equivalent for the menu smoke: "<modifiers> <key>" or "" when unset. */
int kiwi_cocoa_menu_shortcut(uint32_t action, char *output, size_t capacity) {
  @autoreleasepool {
    if (output == NULL || capacity == 0) return 0;
    output[0] = '\0';
    __block NSMenuItem *found = nil;
    kiwi_cocoa_menu_visit(NSApp.mainMenu, ^(NSMenuItem *item) {
      if (found == nil && item.target == kiwi_cocoa_menu_dispatcher && (uint32_t)item.tag == action) found = item;
    });
    if (found == nil) return 0;
    NSEventModifierFlags mask = found.keyEquivalentModifierMask;
    unsigned bits = ((mask & NSEventModifierFlagShift) ? 1u : 0u) | ((mask & NSEventModifierFlagControl) ? 2u : 0u) |
                    ((mask & NSEventModifierFlagOption) ? 4u : 0u) | ((mask & NSEventModifierFlagCommand) ? 8u : 0u);
    snprintf(output, capacity, "%u %s", bits, found.keyEquivalent.UTF8String ?: "");
    return 1;
  }
}

/* AppKit shows the "+" button in a window's tab bar when the window answers
   newWindowForTab:. GLFW owns the window class, so add the method at runtime and route it
   to Kiwi's New Tab action for that window. */
static void kiwi_cocoa_new_window_for_tab(id self, SEL command, id sender) {
  (void)command;
  (void)sender;
  KiwiCocoaMenuRegistration *registration = kiwi_cocoa_menu_registration_for_window((NSWindow *)self);
  if (registration != nil && registration->callback != NULL) {
    registration->callback(registration->userdata, KIWI_COCOA_MENU_NEW_TAB);
  }
}

static void kiwi_cocoa_enable_tab_bar_new_button(NSWindow *window) {
  if (window == nil) return;
  Class window_class = object_getClass(window);
  if (class_getInstanceMethod(window_class, @selector(newWindowForTab:)) != NULL) return;
  class_addMethod(window_class, @selector(newWindowForTab:), (IMP)kiwi_cocoa_new_window_for_tab, "v@:@");
}

/* Give a new, still hidden terminal window its final shape before its shell starts:
   the unified toolbar, and a frame that fits the screen. Otherwise AppKit shrinks the
   window when it is shown, the shell receives SIGWINCH during startup, and zsh leaves a
   partial-line marker above the first prompt. */
int kiwi_cocoa_prepare_window(GLFWwindow *window) {
  @autoreleasepool {
    if (![NSThread isMainThread] || window == NULL) return 0;
    NSWindow *native_window = glfwGetCocoaWindow(window);
    if (native_window == nil) return 0;
    kiwi_cocoa_install_main_menu();
    kiwi_cocoa_install_window_toolbar(native_window);
    NSScreen *screen = native_window.screen ?: NSScreen.mainScreen;
    if (screen == nil) return 1;
    NSRect visible = screen.visibleFrame;
    NSRect frame = native_window.frame;
    if (NSWidth(frame) <= NSWidth(visible) && NSHeight(frame) <= NSHeight(visible) &&
        NSContainsRect(visible, frame)) return 1;
    frame.size.width = MIN(NSWidth(frame), NSWidth(visible));
    frame.size.height = MIN(NSHeight(frame), NSHeight(visible));
    frame.origin.x = NSMinX(visible) + floor((NSWidth(visible) - NSWidth(frame)) / 2);
    frame.origin.y = NSMinY(visible) + floor((NSHeight(visible) - NSHeight(frame)) / 2);
    [native_window setFrame:frame display:NO];
    return 1;
  }
}

@interface KiwiCocoaContextMenuChoice : NSObject {
 @public
  NSInteger chosen;
}
- (void)choose:(id)sender;
@end

@implementation KiwiCocoaContextMenuChoice
- (void)choose:(id)sender {
  chosen = [sender tag];
}
@end

/* Show the terminal context menu at the pointer and return the chosen action id, or 0.
   The spec is "id<TAB>enabled<TAB>title" lines with "-" for a separator. The choice is
   returned rather than dispatched so that Lua is not re-entered during menu tracking. */
static uint32_t kiwi_cocoa_context_menu_run(GLFWwindow *window, const char *spec, NSInteger smoke_index) {
  @autoreleasepool {
    if (![NSThread isMainThread] || window == NULL || spec == NULL) return 0;
    NSWindow *native_window = glfwGetCocoaWindow(window);
    NSView *view = native_window.contentView;
    if (view == nil) return 0;
    KiwiCocoaContextMenuChoice *choice = [[[KiwiCocoaContextMenuChoice alloc] init] autorelease];
    NSMenu *menu = [[[NSMenu alloc] initWithTitle:@""] autorelease];
    menu.autoenablesItems = NO;
    NSString *text = [NSString stringWithUTF8String:spec] ?: @"";
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
      if ([line isEqualToString:@"-"]) {
        [menu addItem:[NSMenuItem separatorItem]];
        continue;
      }
      NSArray<NSString *> *fields = [line componentsSeparatedByString:@"\t"];
      if (fields.count != 3) continue;
      NSInteger identifier = fields[0].integerValue;
      if (identifier <= 0) continue;
      NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:fields[2] action:@selector(choose:)
                                              keyEquivalent:@""] autorelease];
      item.target = choice;
      item.tag = identifier;
      item.enabled = [fields[1] isEqualToString:@"1"];
      [menu addItem:item];
    }
    if (menu.numberOfItems == 0) return 0;
    NSPoint location = [view convertPoint:[native_window mouseLocationOutsideOfEventStream] fromView:nil];
    if (smoke_index >= 0) {
      /* The smoke picks an item from inside menu tracking, as a click would. */
      NSTimer *timer = [NSTimer timerWithTimeInterval:0.2 repeats:NO block:^(NSTimer *unused) {
        (void)unused;
        if (smoke_index < menu.numberOfItems) [menu performActionForItemAtIndex:smoke_index];
        [menu cancelTracking];
      }];
      [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    }
    [menu popUpMenuPositioningItem:nil atLocation:location inView:view];
    return choice->chosen > 0 && choice->chosen <= UINT32_MAX ? (uint32_t)choice->chosen : 0;
  }
}

uint32_t kiwi_cocoa_context_menu(GLFWwindow *window, const char *spec) {
  return kiwi_cocoa_context_menu_run(window, spec, -1);
}

uint32_t kiwi_cocoa_context_menu_smoke(GLFWwindow *window, const char *spec, uint32_t index) {
  return kiwi_cocoa_context_menu_run(window, spec, (NSInteger)index);
}

/* Answer the terminal bell: the system alert sound when audible, and a Dock bounce when
   the bell rang in a window the user is not looking at. */
int kiwi_cocoa_bell(GLFWwindow *window, int audible, int seen) {
  @autoreleasepool {
    if (![NSThread isMainThread]) return 0;
    if (audible) NSBeep();
    NSWindow *native_window = window == NULL ? nil : glfwGetCocoaWindow(window);
    if (!seen || !NSApp.isActive || (native_window != nil && !native_window.isKeyWindow)) {
      [NSApp requestUserAttention:NSInformationalRequest];
    }
    return 1;
  }
}

/* Show on the Dock icon how many panes wait for the user; zero removes the badge. */
void kiwi_cocoa_dock_badge(int count) {
  @autoreleasepool {
    if (![NSThread isMainThread]) return;
    NSApp.dockTile.badgeLabel = count > 0 ? [NSString stringWithFormat:@"%d", count] : nil;
  }
}

/* Ask before closing something that would terminate a running job, as Terminal does.
   With a visible window the alert is a sheet; the call still waits for the answer so the
   Lua caller can act on it. Returns 1 to close, 0 to keep, -1 when no alert can be shown. */
int kiwi_cocoa_confirm_close(GLFWwindow *window, const char *message, const char *informative, const char *button) {
  @autoreleasepool {
    if (![NSThread isMainThread] || message == NULL || button == NULL) return -1;
    NSWindow *native_window = window == NULL ? nil : glfwGetCocoaWindow(window);
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = [NSString stringWithUTF8String:message] ?: @"";
    if (informative != NULL) alert.informativeText = [NSString stringWithUTF8String:informative] ?: @"";
    NSButton *confirm = [alert addButtonWithTitle:[NSString stringWithUTF8String:button] ?: @"Terminate"];
    if (@available(macOS 11.0, *)) confirm.hasDestructiveAction = YES;
    [alert addButtonWithTitle:@"Cancel"]; /* NSAlert gives a button titled Cancel the Escape key. */
    NSModalResponse response;
    /* A hidden window (an automated run) or one already showing a sheet closes without asking. */
    if (window != NULL && (native_window == nil || !native_window.isVisible || native_window.attachedSheet != nil)) return -1;
    if (window == NULL) {
      BOOL any_visible = NO;
      for (NSWindow *candidate in NSApp.windows) any_visible = any_visible || candidate.isVisible;
      if (!any_visible) return -1;
      [NSApp activateIgnoringOtherApps:YES];
    }
    if (native_window != nil) {
      [NSApp activateIgnoringOtherApps:YES];
      [native_window makeKeyAndOrderFront:nil];
      [alert beginSheetModalForWindow:native_window completionHandler:^(NSModalResponse code) {
        [NSApp stopModalWithCode:code];
      }];
      response = [NSApp runModalForWindow:alert.window];
      [alert.window orderOut:nil]; /* AppKit can leave neither window key once the modal loop is stopped. */
      if (native_window.isVisible) [native_window makeKeyAndOrderFront:nil];
    } else {
      response = [alert runModal];
    }
    return response == NSAlertFirstButtonReturn ? 1 : 0;
  }
}

/* Press the confirming button or Cancel on the sheet that opens next, from inside its modal loop. */
void kiwi_cocoa_confirm_answer_smoke(GLFWwindow *window, int accept, double delay) {
  @autoreleasepool {
    NSWindow *native_window = glfwGetCocoaWindow(window);
    NSTimer *timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *unused) {
      (void)unused;
      NSMutableArray<NSView *> *views = [NSMutableArray array];
      if (native_window.attachedSheet.contentView != nil) [views addObject:native_window.attachedSheet.contentView];
      for (NSUInteger index = 0; index < views.count; index++) {
        NSButton *button = (NSButton *)views[index];
        /* Newer AppKit takes Return away from a destructive button, so its key cannot identify it. */
        if ([button isKindOfClass:NSButton.class] && (accept ? button.hasDestructiveAction : [button.keyEquivalent isEqualToString:@"\e"])) {
          [button performClick:nil];
          return;
        }
        [views addObjectsFromArray:views[index].subviews];
      }
    }];
    [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSModalPanelRunLoopMode];
  }
}

int kiwi_cocoa_menu_install(GLFWwindow *window, KiwiCocoaMenuCallback callback, void *userdata) {
  @autoreleasepool {
    if (![NSThread isMainThread] || window == NULL || callback == NULL) {
      kiwi_surface_set_error("Cocoa menu installation needs a main-thread window and callback");
      return 0;
    }
    NSValue *key = kiwi_cocoa_menu_window_key(window);
    if (key == nil) {
      kiwi_surface_set_error("GLFW did not expose a Cocoa window for the menu");
      return 0;
    }
    kiwi_cocoa_install_main_menu();
    KiwiCocoaMenuRegistration *registration = [[KiwiCocoaMenuRegistration alloc] init];
    registration->callback = callback;
    registration->userdata = userdata;
    registration->owner = kiwi_cocoa_native_window(window);
    [kiwi_cocoa_menu_registrations setObject:registration forKey:key];
    kiwi_cocoa_install_window_toolbar(glfwGetCocoaWindow(window));
    kiwi_cocoa_enable_tab_bar_new_button(glfwGetCocoaWindow(window));
    if (NSApp.keyWindow == glfwGetCocoaWindow(window) || kiwi_cocoa_active_menu_registration == nil) {
      kiwi_cocoa_active_menu_registration = registration;
    }
    [registration release];
    return 1;
  }
}

void kiwi_cocoa_window_set_subtitle(GLFWwindow *window, const char *text) {
  @autoreleasepool {
    if (@available(macOS 11.0, *)) {
      kiwi_cocoa_native_window(window).subtitle = (text != NULL ? [NSString stringWithUTF8String:text] : nil) ?: @"";
    }
  }
}

int kiwi_cocoa_window_covered(GLFWwindow *window) {
  NSWindow *native_window = kiwi_cocoa_native_window(window);
  return native_window != nil && (native_window.occlusionState & NSWindowOcclusionStateVisible) == 0;
}

int kiwi_cocoa_toolbar_invoke_smoke(GLFWwindow *window, uint32_t action) {
  @autoreleasepool {
    if (![NSThread isMainThread] || !kiwi_cocoa_menu_action_is_valid(action)) {
      kiwi_surface_set_error("Cocoa toolbar smoke received an invalid action");
      return 0;
    }
    KiwiCocoaMenuRegistration *registration = kiwi_cocoa_menu_registration(window);
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    NSToolbarItem *item = nil;
    for (NSToolbarItem *candidate in native_window.toolbar.items) {
      if ((uint32_t)candidate.tag == action) {
        item = candidate;
        break;
      }
    }
    if (registration == nil || registration->callback == NULL || item == nil ||
        native_window.toolbar.delegate != kiwi_cocoa_menu_dispatcher) {
      kiwi_surface_set_error("Cocoa toolbar smoke needs an installed native toolbar action");
      return 0;
    }
    kiwi_cocoa_active_menu_registration = registration;
    [kiwi_cocoa_menu_dispatcher invokeAction:item];
    return 1;
  }
}

static BOOL kiwi_cocoa_is_local_file_url(NSURL *url) {
  if (url == nil || !url.isFileURL || ![url.path hasPrefix:@"/"]) return NO;
  NSString *host = url.host;
  if (host == nil || host.length == 0 || [host caseInsensitiveCompare:@"localhost"] == NSOrderedSame) return YES;
  NSString *local_host = NSProcessInfo.processInfo.hostName;
  if ([host caseInsensitiveCompare:local_host] == NSOrderedSame) return YES;
  NSString *local_short_host = [local_host componentsSeparatedByString:@"."].firstObject;
  return local_short_host.length > 0 && [host caseInsensitiveCompare:local_short_host] == NSOrderedSame;
}

int kiwi_cocoa_window_set_represented_directory(GLFWwindow *window, const char *uri) {
  @autoreleasepool {
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    if (![NSThread isMainThread] || native_window == nil) {
      kiwi_surface_set_error("Cocoa proxy URL needs a main-thread window");
      return 0;
    }
    if (uri == NULL || uri[0] == '\0') {
      native_window.representedURL = nil;
      return 1;
    }
    if (strlen(uri) > 2048) {
      kiwi_surface_set_error("Cocoa proxy URL exceeds the bounded OSC 7 directory length");
      return 0;
    }
    NSString *value = [NSString stringWithUTF8String:uri];
    NSURL *url = value == nil ? nil : [NSURL URLWithString:value];
    if (url == nil || !url.isFileURL || ![url.path hasPrefix:@"/"]) {
      kiwi_surface_set_error("Cocoa proxy URL needs an absolute file URI");
      return 0;
    }
    // An OSC 7 remote host is metadata, not a path available to Finder.
    native_window.representedURL = kiwi_cocoa_is_local_file_url(url) ? url : nil;
    return 1;
  }
}

int kiwi_cocoa_window_directory_round_trip(GLFWwindow *window) {
  @autoreleasepool {
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    if (!kiwi_cocoa_window_set_represented_directory(window, "file://localhost/private/tmp/kiwi-cocoa-smoke") ||
        native_window == nil || native_window.representedURL == nil ||
        ![native_window.representedURL.path isEqualToString:@"/private/tmp/kiwi-cocoa-smoke"]) {
      if (native_window != nil && native_window.representedURL != nil) {
        kiwi_surface_set_error("Cocoa proxy URL smoke did not retain the local directory path");
      }
      return 0;
    }
    if (!kiwi_cocoa_window_set_represented_directory(window, "file://remote.example/private/tmp/kiwi-cocoa-smoke") ||
        native_window.representedURL != nil) {
      if (native_window.representedURL != nil) {
        kiwi_surface_set_error("Cocoa proxy URL smoke exposed a remote directory as local");
      }
      return 0;
    }
    return 1;
  }
}

int kiwi_cocoa_window_represented_directory_matches(GLFWwindow *window, const char *path) {
  @autoreleasepool {
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    if (![NSThread isMainThread] || native_window == nil) {
      kiwi_surface_set_error("Cocoa proxy URL inspection needs a main-thread window");
      return 0;
    }
    if (path == NULL) return native_window.representedURL == nil;
    NSString *expected_path = [NSString stringWithUTF8String:path];
    if (expected_path == nil || ![expected_path hasPrefix:@"/"]) {
      kiwi_surface_set_error("Cocoa proxy URL inspection needs an absolute path");
      return 0;
    }
    return native_window.representedURL != nil && [native_window.representedURL.path isEqualToString:expected_path];
  }
}

void kiwi_cocoa_menu_remove(GLFWwindow *window) {
  @autoreleasepool {
    NSValue *key = kiwi_cocoa_menu_window_key(window);
    KiwiCocoaMenuRegistration *registration = key == nil ? nil : [kiwi_cocoa_menu_registrations objectForKey:key];
    if (registration == kiwi_cocoa_active_menu_registration) kiwi_cocoa_active_menu_registration = nil;
    if (key != nil && kiwi_cocoa_menu_registrations != nil) [kiwi_cocoa_menu_registrations removeObjectForKey:key];
    // Detach Kiwi's toolbar before the window closes. A closed tab otherwise
    // kept its toolbar, items and images: about 0.57 MiB per closed tab
    // (docs/evidence/2026-12-10-daily-use-soak.md).
    NSWindow *native_window = window == NULL ? nil : glfwGetCocoaWindow(window);
    NSToolbar *toolbar = native_window.toolbar;
    if ([toolbar.identifier isEqualToString:KIWI_COCOA_TOOLBAR_IDENTIFIER]) {
      // Without a toolbar AppKit keeps the content size and shrinks the frame,
      // and every window in the tab group follows it: each closed tab took
      // the toolbar's height off the window it was grouped with.
      NSRect frame = native_window.frame;
      toolbar.delegate = nil;
      native_window.toolbar = nil;
      if (!NSEqualRects(native_window.frame, frame)) [native_window setFrame:frame display:NO];
    }
  }
}

int kiwi_cocoa_command_palette_show(GLFWwindow *window,
                                    const KiwiCocoaCommandPaletteEntry *entries,
                                    size_t count, const char *heading, KiwiCocoaMenuCallback callback,
                                    void *userdata) {
  @autoreleasepool {
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    NSValue *key = kiwi_cocoa_menu_window_key(window);
    if (![NSThread isMainThread] || native_window == nil || key == nil || entries == NULL ||
        callback == NULL || count == 0 || count > 80) {
      kiwi_surface_set_error("Cocoa command palette needs a main-thread window, callback, and one through 64 entries");
      return 0;
    }
    NSString *title = heading != NULL && strlen(heading) <= 256 ? [NSString stringWithUTF8String:heading] : nil;
    if (heading != NULL && title == nil) {
      kiwi_surface_set_error("Cocoa command palette heading must be bounded UTF-8");
      return 0;
    }
    for (size_t index = 0; index < count; index += 1) {
      if (entries[index].title == NULL || entries[index].description == NULL || entries[index].shortcut == NULL ||
          entries[index].title[0] == '\0' || strlen(entries[index].title) > 128 ||
          strlen(entries[index].description) > 256 || strlen(entries[index].shortcut) > 128) {
        kiwi_surface_set_error("Cocoa command palette received an invalid bounded entry");
        return 0;
      }
    }
    if (kiwi_cocoa_command_palette_registrations == nil) {
      kiwi_cocoa_command_palette_registrations = [[NSMutableDictionary alloc] init];
    }
    KiwiCocoaCommandPalette *existing = [kiwi_cocoa_command_palette_registrations objectForKey:key];
    if (existing != nil) {
      [existing close];
      [kiwi_cocoa_command_palette_registrations removeObjectForKey:key];
    }
    KiwiCocoaCommandPalette *palette = [[KiwiCocoaCommandPalette alloc] initWithWindow:native_window entries:entries count:count heading:title];
    if (palette == nil) {
      kiwi_surface_set_error("Cocoa command palette could not copy valid UTF-8 entries");
      return 0;
    }
    palette->callback = callback;
    palette->userdata = userdata;
    [kiwi_cocoa_command_palette_registrations setObject:palette forKey:key];
    [palette show];
    [palette release];
    return 1;
  }
}

void kiwi_cocoa_command_palette_remove(GLFWwindow *window) {
  @autoreleasepool {
    NSValue *key = kiwi_cocoa_menu_window_key(window);
    KiwiCocoaCommandPalette *palette = key == nil ? nil : [kiwi_cocoa_command_palette_registrations objectForKey:key];
    if (palette != nil) [palette close];
    if (key != nil && kiwi_cocoa_command_palette_registrations != nil) {
      [kiwi_cocoa_command_palette_registrations removeObjectForKey:key];
    }
  }
}

int kiwi_cocoa_command_palette_invoke_smoke(GLFWwindow *window) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      kiwi_surface_set_error("Cocoa command palette smoke needs the main thread");
      return 0;
    }
    NSValue *key = kiwi_cocoa_menu_window_key(window);
    KiwiCocoaCommandPalette *palette = key == nil ? nil : [kiwi_cocoa_command_palette_registrations objectForKey:key];
    if (palette == nil || !palette->_panel.isVisible || palette->_filtered.count == 0) {
      kiwi_surface_set_error("Cocoa command palette smoke needs a visible palette with an entry");
      return 0;
    }
    [palette invokeSelection:nil];
    return 1;
  }
}

int kiwi_cocoa_palette_test_select(GLFWwindow *window, const char *label, int invoke) {
  @autoreleasepool {
    NSValue *key = kiwi_cocoa_menu_window_key(window);
    KiwiCocoaCommandPalette *palette = key == nil ? nil : [kiwi_cocoa_command_palette_registrations objectForKey:key];
    NSString *query = label != NULL ? [NSString stringWithUTF8String:label] : nil;
    if (palette == nil || !palette->_panel.visible || query.length == 0) return 0;
    palette->_search.stringValue = query;
    [palette searchChanged:nil];
    for (NSUInteger index = 0; index < palette->_filtered.count; ++index) {
      if (![[palette->_filtered[index] objectForKey:@"title"] isEqualToString:query]) continue;
      [palette->_table selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
      if (invoke) [palette invokeSelection:nil];
      return 1;
    }
    return 0;
  }
}

typedef struct {
  double content_width, content_height, backing_width, backing_height;
  double display_width, display_height;
  int window_number, key, active, visible, terminal_responder;
  // Every window AppKit still holds, and those of them not on screen; a
  // closed window that stays here was never freed.
  int app_windows, hidden_windows;
  double frame_width, frame_height;
  int tab_bar_visible;
} KiwiCocoaDesktopProbe;

int kiwi_cocoa_desktop_probe(GLFWwindow *window, KiwiCocoaDesktopProbe *probe) {
  @autoreleasepool {
    NSWindow *owner = kiwi_cocoa_native_window(window);
    NSView *view = owner.contentView;
    if (view == nil || probe == NULL) return 0;
    NSRect bounds = view.bounds;
    NSRect backing = [view convertRectToBacking:bounds];
    NSRect display = owner.screen.visibleFrame;
    NSResponder *responder = owner.firstResponder;
    *probe = (KiwiCocoaDesktopProbe){
      NSWidth(bounds), NSHeight(bounds), NSWidth(backing), NSHeight(backing),
      NSWidth(display), NSHeight(display), (int)owner.windowNumber,
      owner.isKeyWindow, NSApp.isActive, owner.visible,
      [responder isKindOfClass:NSView.class] && [(NSView *)responder isDescendantOf:view],
      (int)NSApp.windows.count, 0, NSWidth(owner.frame), NSHeight(owner.frame),
      owner.tabGroup.tabBarVisible
    };
    for (NSWindow *candidate in NSApp.windows) {
      if (!candidate.visible) probe->hidden_windows += 1;
    }
    return 1;
  }
}

typedef struct {
  uint32_t display;
  uint32_t pixel_width, pixel_height;
  double scale, mode_hz, maximum_hz;
} KiwiCocoaDisplayTiming;

int kiwi_cocoa_display_timing(GLFWwindow *window, KiwiCocoaDisplayTiming *timing) {
  @autoreleasepool {
    NSScreen *screen = kiwi_cocoa_native_window(window).screen;
    NSNumber *number = screen.deviceDescription[@"NSScreenNumber"];
    if (number == nil || timing == NULL) return 0;
    *timing = (KiwiCocoaDisplayTiming){ .display = number.unsignedIntValue, .scale = screen.backingScaleFactor };
    if (@available(macOS 12.0, *)) timing->maximum_hz = screen.maximumFramesPerSecond;
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(timing->display);
    if (mode != NULL) {
      timing->mode_hz = CGDisplayModeGetRefreshRate(mode);
      timing->pixel_width = (uint32_t)CGDisplayModeGetPixelWidth(mode);
      timing->pixel_height = (uint32_t)CGDisplayModeGetPixelHeight(mode);
      CGDisplayModeRelease(mode);
    }
    return 1;
  }
}

int kiwi_cocoa_tab_test_reorder(GLFWwindow *window, unsigned int index) {
  @autoreleasepool {
    NSWindow *owner = kiwi_cocoa_native_window(window);
    NSWindowTabGroup *group = owner.tabGroup;
    NSArray<NSWindow *> *members = group.windows;
    if (index < 1 || index > members.count || members.count < 3 || members[index - 1] == owner) return 0;
    // Keep two tabs in the group while the chosen tab changes position.
    NSWindow *selected = group.selectedWindow;
    [[owner retain] autorelease];
    [group removeWindow:owner];
    [group insertWindow:owner atIndex:index - 1];
    if (selected != nil) group.selectedWindow = selected;
    return group.windows.count == members.count && group.windows[index - 1] == owner;
  }
}

void kiwi_cocoa_progress_remove_bridge(GLFWwindow *window) {
  @autoreleasepool {
    kiwi_cocoa_progress_remove(window);
  }
}

void kiwi_cocoa_notification_remove_bridge(GLFWwindow *window) {
  @autoreleasepool {
    kiwi_cocoa_notification_remove(window);
  }
}

int kiwi_cocoa_menu_invoke_smoke(GLFWwindow *window, uint32_t action) {
  @autoreleasepool {
    if (![NSThread isMainThread] || !kiwi_cocoa_menu_action_is_valid(action)) {
      kiwi_surface_set_error("Cocoa menu smoke received an invalid action");
      return 0;
    }
    KiwiCocoaMenuRegistration *registration = kiwi_cocoa_menu_registration(window);
    if (registration == nil || registration->callback == NULL ||
        kiwi_cocoa_menu_dispatcher == nil || NSApp.mainMenu.numberOfItems < 3) {
      kiwi_surface_set_error("Cocoa menu smoke needs an installed window callback");
      return 0;
    }
    kiwi_cocoa_active_menu_registration = registration;
    NSMenuItem *item = kiwi_cocoa_menu_item(@"Kiwi menu smoke", action);
    [kiwi_cocoa_menu_dispatcher invokeAction:item];
    return 1;
  }
}

int kiwi_cocoa_window_present(GLFWwindow *window, GLFWwindow *source, int tabs_enabled) {
  @autoreleasepool {
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    if (![NSThread isMainThread] || native_window == nil) {
      kiwi_surface_set_error("Cocoa window presentation needs a main-thread window");
      return 0;
    }
    // AppKit owns tab membership, including pointer-driven detachment and reattachment.
    // New Window always starts independent. New Tab joins only its originating window.
    NSWindow.allowsAutomaticWindowTabbing = NO;
    native_window.tabbingIdentifier = KIWI_COCOA_TABBING_IDENTIFIER;
    native_window.tabbingMode = tabs_enabled ? NSWindowTabbingModePreferred : NSWindowTabbingModeDisallowed;
    NSWindow *source_window = kiwi_cocoa_native_window(source);
    BOOL joining = tabs_enabled && source_window != nil && source_window != native_window &&
        source_window.tabbingMode != NSWindowTabbingModeDisallowed &&
        [source_window.tabbingIdentifier isEqualToString:KIWI_COCOA_TABBING_IDENTIFIER];
    NSWindowAnimationBehavior behavior = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion
        ? NSWindowAnimationBehaviorNone : NSWindowAnimationBehaviorDefault;
    native_window.animationBehavior = joining ? NSWindowAnimationBehaviorNone : behavior;
    if (joining) {
      [source_window addTabbedWindow:native_window ordered:NSWindowAbove];
      native_window.tabGroup.selectedWindow = native_window;
    }
    if (![NSApp isActive]) [NSApp activateIgnoringOtherApps:YES];
    [native_window makeKeyAndOrderFront:nil];
    native_window.animationBehavior = behavior;
    return 1;
  }
}

int kiwi_cocoa_window_select_tab(GLFWwindow *window, unsigned int index);

int kiwi_cocoa_window_tabs_round_trip(GLFWwindow *first, GLFWwindow *second) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      kiwi_surface_set_error("Cocoa window-tab smoke needs the main thread");
      return 0;
    }
    NSWindow *first_window = kiwi_cocoa_native_window(first);
    NSWindow *second_window = kiwi_cocoa_native_window(second);
    if (first_window == nil || second_window == nil || first_window == second_window ||
        ![first_window.tabbingIdentifier isEqualToString:KIWI_COCOA_TABBING_IDENTIFIER] ||
        ![second_window.tabbingIdentifier isEqualToString:KIWI_COCOA_TABBING_IDENTIFIER] ||
        ![first_window.tabbedWindows containsObject:second_window]) {
      kiwi_surface_set_error("Cocoa native windows did not join Kiwi's tab group");
      return 0;
    }
    NSArray<NSWindow *> *tabs = first_window.tabbedWindows;
    for (unsigned int index = 1; index <= 2; index++) {
      if (kiwi_cocoa_window_select_tab(first, index) < 0 || first_window.tabGroup.selectedWindow != tabs[index - 1]) {
        kiwi_surface_set_error("Cocoa numbered-tab selection chose the wrong window");
        return 0;
      }
    }
    if (kiwi_cocoa_window_select_tab(first, 9) != 0 || first_window.tabGroup.selectedWindow != tabs[1]) return 0;
    return 1;
  }
}

int kiwi_cocoa_window_is_standalone(GLFWwindow *window) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      kiwi_surface_set_error("Cocoa standalone-window inspection needs the main thread");
      return 0;
    }
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    if (native_window == nil || native_window.tabbedWindows.count > 1) {
      kiwi_surface_set_error("Cocoa window belongs to a group with multiple tabs");
      return 0;
    }
    return 1;
  }
}

uintptr_t kiwi_cocoa_window_tab_membership(GLFWwindow *window, unsigned int *index, unsigned int *count, int *selected) {
  @autoreleasepool {
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    if (![NSThread isMainThread] || native_window == nil || index == NULL || count == NULL || selected == NULL) return 0;
    NSWindowTabGroup *group = native_window.tabGroup;
    NSArray<NSWindow *> *members = group.windows;
    if (members.count < 2 || members.count > 16) return 0;
    NSUInteger position = [members indexOfObjectIdenticalTo:native_window];
    if (position == NSNotFound) return 0;
    *index = (unsigned int)position + 1;
    *count = (unsigned int)members.count;
    *selected = group.selectedWindow == native_window;
    return (uintptr_t)group;
  }
}

int kiwi_cocoa_precise_scroll_delta(GLFWwindow *window, double *delta_y) {
  @autoreleasepool {
    if (![NSThread isMainThread] || delta_y == NULL) return 0;
    NSEvent *event = NSApp.currentEvent;
    if (event == nil || event.type != NSEventTypeScrollWheel || !event.hasPreciseScrollingDeltas
        || event.window == nil || event.window != kiwi_cocoa_native_window(window)) return 0;
    *delta_y = event.scrollingDeltaY;
    return 1;
  }
}

int kiwi_cocoa_window_detach_tab(GLFWwindow *window) {
  @autoreleasepool {
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    if (![NSThread isMainThread] || native_window == nil || native_window.tabbedWindows.count < 2) return 0;
    [native_window moveTabToNewWindow:nil];
    return 1;
  }
}

int kiwi_cocoa_window_move_tab(GLFWwindow *window, GLFWwindow *destination, int anchored, int before) {
  @autoreleasepool {
    if (![NSThread isMainThread]) return 0;
    NSWindow *source = kiwi_cocoa_native_window(window);
    NSWindow *target = kiwi_cocoa_native_window(destination);
    if (source == nil || target == nil || source.tabbingMode == NSWindowTabbingModeDisallowed ||
        target.tabbingMode == NSWindowTabbingModeDisallowed) return 0;
    if (source == target) return 1;
    NSWindowTabGroup *group = target.tabGroup;
    NSArray<NSWindow *> *members = group.windows;
    if (source.tabGroup != group && members.count >= 16) return 0;

    // Removing a tab from a pair can dissolve its group.
    NSMutableArray<NSWindow *> *remaining = [NSMutableArray arrayWithArray:members.count ? members : @[target]];
    [remaining removeObjectIdenticalTo:source];
    NSUInteger anchor = [remaining indexOfObjectIdenticalTo:target];
    if (anchor == NSNotFound) return 0;
    NSUInteger index = anchored ? anchor + (before ? 0 : 1) : remaining.count;
    if ([members indexOfObjectIdenticalTo:source] == index && source.tabGroup == group) return 1;

    [[source retain] autorelease];
    if (source.tabGroup.windows.count > 1) [source.tabGroup removeWindow:source];
    group = target.tabGroup;
    if (group.windows.count > 1) {
      [group insertWindow:source atIndex:index];
    } else {
      [target addTabbedWindow:source ordered:index == 0 ? NSWindowBelow : NSWindowAbove];
    }
    source.tabGroup.selectedWindow = source;
    [source makeKeyAndOrderFront:nil];
    return source.tabGroup == target.tabGroup && [target.tabGroup.windows indexOfObjectIdenticalTo:source] == index;
  }
}

void kiwi_cocoa_focus_window(GLFWwindow *window) {
  @autoreleasepool {
    NSWindow *owner = kiwi_cocoa_native_window(window);
    if (![NSThread isMainThread] || owner == nil) return;
    if (owner.miniaturized) [owner deminiaturize:nil];
    owner.tabGroup.selectedWindow = owner;
    [NSApp activateIgnoringOtherApps:YES];
    [owner makeKeyAndOrderFront:nil];
  }
}

int kiwi_cocoa_window_select_tab(GLFWwindow *window, unsigned int index) {
  @autoreleasepool {
    if (![NSThread isMainThread] || index < 1 || index > 16) {
      kiwi_surface_set_error("Cocoa tab selection needs the main thread and an index from 1 through 16");
      return -1;
    }
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    if (native_window == nil) return -1;
    NSArray<NSWindow *> *tabs = native_window.tabbedWindows;
    if (index > tabs.count) return 0;
    NSWindow *target = tabs[index - 1];
    if (native_window.tabGroup.selectedWindow == target) return 0;
    native_window.tabGroup.selectedWindow = target;
    [target makeKeyAndOrderFront:nil];
    return 1;
  }
}

int kiwi_cocoa_window_select_next_tab(GLFWwindow *window) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      kiwi_surface_set_error("Cocoa native-tab selection needs the main thread");
      return 0;
    }
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    if (native_window == nil || native_window.tabbedWindows.count < 2) {
      kiwi_surface_set_error("Cocoa native-tab selection needs at least two Kiwi windows");
      return 0;
    }
    [native_window selectNextTab:nil];
    return 1;
  }
}

int kiwi_cocoa_window_select_previous_tab(GLFWwindow *window) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      kiwi_surface_set_error("Cocoa native-tab selection needs the main thread");
      return 0;
    }
    NSWindow *native_window = kiwi_cocoa_native_window(window);
    if (native_window == nil || native_window.tabbedWindows.count < 2) {
      kiwi_surface_set_error("Cocoa native-tab selection needs at least two Kiwi windows");
      return 0;
    }
    [native_window selectPreviousTab:nil];
    return 1;
  }
}

WGPUSurface kiwi_surface_from_glfw(WGPUInstance instance, GLFWwindow *window) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      kiwi_surface_set_error("Cocoa surface creation must run on the main thread");
      return NULL;
    }

    NSView *view = glfwGetCocoaView(window);
    if (view == nil) {
      kiwi_surface_set_error("GLFW did not expose a Cocoa content view");
      return NULL;
    }
    CAMetalLayer *layer = nil;
    if ([view.layer isKindOfClass:[CAMetalLayer class]]) {
      layer = (CAMetalLayer *)view.layer;
    } else {
      view.wantsLayer = YES;
      layer = [CAMetalLayer layer];
      layer.opaque = NO;
      layer.contentsScale = view.window.backingScaleFactor > 0.0 ? view.window.backingScaleFactor : 1.0;
      layer.drawableSize = CGSizeMake(view.bounds.size.width * layer.contentsScale, view.bounds.size.height * layer.contentsScale);
      view.layer = layer;
    }

    layer.opaque = NO;
    view.window.opaque = NO;
    view.window.backgroundColor = [NSColor clearColor];
    WGPUSurfaceSourceMetalLayer source = WGPU_SURFACE_SOURCE_METAL_LAYER_INIT;
    WGPUSurfaceDescriptor descriptor = WGPU_SURFACE_DESCRIPTOR_INIT;
    source.layer = (__bridge void *)layer;
    descriptor.nextInChain = (WGPUChainedStruct *)&source;
    WGPUSurface surface = wgpuInstanceCreateSurface(instance, &descriptor);
    if (surface == NULL) kiwi_surface_set_error("wgpu failed to create a Metal-layer surface");
    return surface;
  }
}

// A closed window's Metal layer can be kept and given to the next window,
// with the wgpu surface made from it. Closing a window that had drawn and
// freeing its layer loses GPU-private memory that neither wgpu nor Metal's
// allocation count reports (docs/evidence/2026-12-10-daily-use-soak.md).
// take returns the layer with a +1 retain and detaches it from the view.
void *kiwi_surface_take_layer(GLFWwindow *window) {
  @autoreleasepool {
    if (![NSThread isMainThread] || window == NULL) return NULL;
    NSView *view = glfwGetCocoaView(window);
    if (view == nil || ![view.layer isKindOfClass:[CAMetalLayer class]]) return NULL;
    CAMetalLayer *layer = [(CAMetalLayer *)view.layer retain];
    view.layer = nil;
    [layer removeFromSuperlayer];
    // AppKit makes the view the layer's delegate; the view is about to go.
    layer.delegate = nil;
    return layer;
  }
}

// Gives a layer from kiwi_surface_take_layer to this window's view, and
// consumes the retain take returned.
int kiwi_surface_adopt_layer(GLFWwindow *window, void *handle) {
  @autoreleasepool {
    CAMetalLayer *layer = (CAMetalLayer *)handle;
    if (![NSThread isMainThread] || window == NULL || layer == nil) return 0;
    NSView *view = glfwGetCocoaView(window);
    if (view == nil) return 0;
    view.wantsLayer = YES;
    layer.contentsScale = view.window.backingScaleFactor > 0.0 ? view.window.backingScaleFactor : 1.0;
    layer.drawableSize = CGSizeMake(view.bounds.size.width * layer.contentsScale, view.bounds.size.height * layer.contentsScale);
    layer.opaque = NO;
    view.layer = layer;
    view.window.opaque = NO;
    view.window.backgroundColor = [NSColor clearColor];
    [layer release];
    return 1;
  }
}

// Drops the image a closing window's layer last showed, when clear is set, and
// commits Core Animation's transaction. Without this each closed tab keeps one
// window-sized buffer until the process exits.
int kiwi_surface_flush_layer(GLFWwindow *window, int clear) {
  @autoreleasepool {
    if (![NSThread isMainThread] || window == NULL) return 0;
    NSView *view = glfwGetCocoaView(window);
    if (view == nil || ![view.layer isKindOfClass:[CAMetalLayer class]]) return 0;
    if (clear) view.layer.contents = nil;
    [CATransaction flush];
    return 1;
  }
}

void kiwi_surface_release_layer(void *handle) {
  @autoreleasepool {
    [(CAMetalLayer *)handle release];
  }
}

int kiwi_surface_set_drawable_size(GLFWwindow *window, uint32_t width, uint32_t height) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      kiwi_surface_set_error("Cocoa drawable-size updates must run on the main thread");
      return 0;
    }
    NSView *view = glfwGetCocoaView(window);
    CAMetalLayer *layer = [view.layer isKindOfClass:[CAMetalLayer class]] ? (CAMetalLayer *)view.layer : nil;
    if (view == nil || layer == nil || width == 0 || height == 0) {
      kiwi_surface_set_error("GLFW did not expose a configured Cocoa Metal layer");
      return 0;
    }
    layer.contentsScale = view.window.backingScaleFactor > 0.0 ? view.window.backingScaleFactor : 1.0;
    layer.drawableSize = CGSizeMake(width, height);
    return 1;
  }
}

static BOOL kiwi_cocoa_was_woken;
static void kiwi_cocoa_woken(void *unused) { (void)unused; kiwi_cocoa_was_woken = YES; }

static CFRunLoopSourceRef kiwi_cocoa_wake_source(void) {
  static CFRunLoopSourceRef source;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    CFRunLoopSourceContext context = { .perform = kiwi_cocoa_woken };
    source = CFRunLoopSourceCreate(NULL, 0, &context);
    CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopDefaultMode);
  });
  return source;
}

// Put the content's top left where a saved layout had it, in GLFW coordinates.
// If the title bar would be out of reach, as on a display that is gone, fit the
// window to the main one instead. Returns whether the saved place was kept.
int kiwi_cocoa_restore_position(GLFWwindow *window, int x, int y) {
  NSWindow *native_window = window == NULL ? nil : glfwGetCocoaWindow(window);
  if (native_window == nil) return 0;
  glfwSetWindowPos(window, x, y);
  NSRect frame = native_window.frame;
  const NSRect handle = NSMakeRect(NSMinX(frame), NSMaxY(frame) - 28, NSWidth(frame), 28);
  for (NSScreen *screen in NSScreen.screens) {
    const NSRect reach = NSIntersectionRect(handle, screen.visibleFrame);
    if (NSWidth(reach) >= 100 && NSHeight(reach) >= 14) return 1;
  }
  const NSRect room = (NSScreen.mainScreen ?: NSScreen.screens.firstObject).visibleFrame;
  if (NSIsEmptyRect(room)) return 0;
  frame.size = NSMakeSize(MIN(NSWidth(frame), NSWidth(room)), MIN(NSHeight(frame), NSHeight(room)));
  frame.origin = NSMakePoint(NSMidX(room) - NSWidth(frame) / 2, NSMidY(room) - NSHeight(frame) / 2);
  [native_window setFrame:frame display:NO];
  return 0;
}

// Any thread. An event posted to AppKit instead can take a frame to arrive.
void kiwi_cocoa_wake(void) {
  CFRunLoopSourceSignal(kiwi_cocoa_wake_source());
  CFRunLoopWakeUp(CFRunLoopGetMain());
}

// Sleep until an event or a wake, or for the given seconds. The caller then polls events.
void kiwi_cocoa_wait(double seconds) {
  @autoreleasepool {
    kiwi_cocoa_wake_source();
    const CFAbsoluteTime deadline = CFAbsoluteTimeGetCurrent() + seconds;
    // other sources also end a run: go back to sleep unless there is something to do
    while (!kiwi_cocoa_was_woken
        && ![NSApp nextEventMatchingMask:NSEventMaskAny untilDate:nil inMode:NSDefaultRunLoopMode dequeue:NO]) {
      if (kiwi_cocoa_was_woken) break; // looking for events runs the loop, which can deliver the wake
      const CFTimeInterval left = deadline - CFAbsoluteTimeGetCurrent();
      if (left <= 0 || CFRunLoopRunInMode(kCFRunLoopDefaultMode, left, true) == kCFRunLoopRunTimedOut) break;
    }
    kiwi_cocoa_was_woken = NO;
  }
}

// Call before AppKit starts. Without an app bundle the menu bar would show the name of the Lua binary.
void kiwi_cocoa_name_app(void) {
  @autoreleasepool {
    NSMutableDictionary *information = (NSMutableDictionary *)NSBundle.mainBundle.infoDictionary;
    if (information[@"CFBundleName"] == nil && [information isKindOfClass:NSMutableDictionary.class]) information[@"CFBundleName"] = @"Kiwi";
  }
}

// 1 dark, 0 light, -1 follow macOS
void kiwi_cocoa_set_appearance(GLFWwindow *window, int dark) {
  @autoreleasepool {
    NSWindow *target = [NSThread isMainThread] && window ? glfwGetCocoaWindow(window) : nil;
    target.appearance = dark < 0 ? nil : [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
  }
}

int kiwi_cocoa_system_appearance(GLFWwindow *window) {
  @autoreleasepool {
    if (![NSThread isMainThread] || window == NULL) return -1;
    NSView *view = glfwGetCocoaView(window);
    if (view == nil) return -1;
    // the window's own appearance can be set by window-theme
    NSString *name = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[
      NSAppearanceNameAqua,
      NSAppearanceNameDarkAqua,
    ]];
    if (name == nil) return -1;
    return [name isEqualToString:NSAppearanceNameDarkAqua] ? 1 : 0;
  }
}

int kiwi_cocoa_private_pasteboard_round_trip(const char *text, size_t text_bytes) {
  @autoreleasepool {
    if (![NSThread isMainThread]) {
      kiwi_surface_set_error("Cocoa pasteboard checks must run on the main thread");
      return 0;
    }
    if (text == NULL || text_bytes == 0 || text_bytes > 4096 || memchr(text, '\0', text_bytes) != NULL) {
      kiwi_surface_set_error("invalid bounded Cocoa pasteboard text");
      return 0;
    }
    NSString *expected = [[[NSString alloc] initWithBytes:text length:text_bytes encoding:NSUTF8StringEncoding] autorelease];
    if (expected == nil) {
      kiwi_surface_set_error("Cocoa pasteboard text is not valid UTF-8");
      return 0;
    }
    NSPasteboard *pasteboard = [NSPasteboard pasteboardWithUniqueName];
    if (pasteboard == nil || ![pasteboard clearContents] || ![pasteboard setString:expected forType:NSPasteboardTypeString]) {
      kiwi_surface_set_error("could not write the private Cocoa pasteboard");
      return 0;
    }
    NSString *actual = [pasteboard stringForType:NSPasteboardTypeString];
    if (actual == nil || ![actual isEqualToString:expected]) {
      kiwi_surface_set_error("private Cocoa pasteboard round trip did not preserve text");
      return 0;
    }
    return 1;
  }
}
