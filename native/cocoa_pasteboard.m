#import <AppKit/AppKit.h>
#include "cocoa_pasteboard.h"
#include <string.h>
#include <stdlib.h>

enum {
  MAX_TYPE_BYTES = 320,
  MAX_ADVERTISED_TYPES = 64,
  MAX_PUBLISHED_TYPES = 16,
  MAX_READ_BYTES = 16 * 1024 * 1024,
  MAX_WRITE_BYTES = 64 * 1024 * 1024,
};

static NSPasteboard *pasteboard(const char *name) {
  if (name == NULL) return NSPasteboard.generalPasteboard;
  NSString *value = [NSString stringWithUTF8String:name];
  return value.length == 0 ? nil : [NSPasteboard pasteboardWithName:value];
}

static NSString *type_name(const char *type) {
  return type == NULL || type[0] == '\0' || strnlen(type, MAX_TYPE_BYTES + 1) > MAX_TYPE_BYTES
    ? nil : [NSString stringWithUTF8String:type];
}

int64_t kiwi_cocoa_pasteboard_revision(const char *name) {
  @autoreleasepool {
    NSPasteboard *board = pasteboard(name);
    return board == nil ? -1 : (int64_t)board.changeCount;
  }
}

int kiwi_cocoa_pasteboard_formats(const char *name, char *buffer, size_t capacity, size_t *length) {
  @autoreleasepool {
    if (buffer == NULL || length == NULL) return KIWI_PASTEBOARD_INVALID;
    *length = 0;
    NSPasteboard *board = pasteboard(name);
    if (board == nil) return KIWI_PASTEBOARD_UNAVAILABLE;
    NSInteger revision = board.changeCount;
    NSUInteger count = 0;
    for (NSString *type in board.types) {
      if (count == MAX_ADVERTISED_TYPES) break;
      const char *bytes = type.UTF8String;
      size_t size = bytes != NULL ? strnlen(bytes, MAX_TYPE_BYTES + 1) : 0;
      if (size == 0 || size > MAX_TYPE_BYTES) continue;
      if (size + 1 > capacity - *length) return KIWI_PASTEBOARD_TOO_LARGE;
      memcpy(buffer + *length, bytes, size + 1);
      *length += size + 1;
      ++count;
    }
    return board.changeCount == revision ? KIWI_PASTEBOARD_OK : KIWI_PASTEBOARD_CHANGED;
  }
}

int kiwi_cocoa_pasteboard_read(const char *name, const char *type, size_t maximum, KiwiCocoaPasteboardData *output) {
  @autoreleasepool {
    if (output == NULL) return KIWI_PASTEBOARD_INVALID;
    *output = (KiwiCocoaPasteboardData){0};
    NSString *format = type_name(type);
    if (format == nil || maximum > MAX_READ_BYTES) return KIWI_PASTEBOARD_INVALID;
    NSPasteboard *board = pasteboard(name);
    if (board == nil) return KIWI_PASTEBOARD_UNAVAILABLE;
    NSInteger revision = board.changeCount;
    NSData *data = [board dataForType:format];
    if (board.changeCount != revision) return KIWI_PASTEBOARD_CHANGED;
    if (data == nil) return KIWI_PASTEBOARD_MISSING;
    if (data.length > maximum) return KIWI_PASTEBOARD_TOO_LARGE;
    output->storage = [data retain];
    output->bytes = data.bytes;
    output->length = data.length;
    return KIWI_PASTEBOARD_OK;
  }
}

void kiwi_cocoa_pasteboard_release(KiwiCocoaPasteboardData *data) {
  if (data == NULL) return;
  [(NSData *)data->storage release];
  *data = (KiwiCocoaPasteboardData){0};
}

int kiwi_cocoa_pasteboard_write(const char *name, const KiwiCocoaPasteboardItem *items, size_t count) {
  @autoreleasepool {
    if (items == NULL || count == 0 || count > MAX_PUBLISHED_TYPES) return KIWI_PASTEBOARD_INVALID;
    NSPasteboard *board = pasteboard(name);
    if (board == nil) return KIWI_PASTEBOARD_UNAVAILABLE;

    NSPasteboardItem *item = [[[NSPasteboardItem alloc] init] autorelease];
    NSMutableSet<NSString *> *used = [NSMutableSet setWithCapacity:count];
    size_t total = 0;
    for (size_t index = 0; index < count; ++index) {
      NSString *type = type_name(items[index].type);
      if (type == nil || [used containsObject:type] || (items[index].bytes == NULL && items[index].length != 0))
        return KIWI_PASTEBOARD_INVALID;
      if (items[index].length > MAX_WRITE_BYTES - total) return KIWI_PASTEBOARD_TOO_LARGE;
      total += items[index].length;
      [used addObject:type];
    }
    // Validate and stage every representation before replacing the current item.
    for (size_t index = 0; index < count; ++index) {
      NSData *data = [NSData dataWithBytes:items[index].bytes length:items[index].length];
      if (![item setData:data forType:type_name(items[index].type)]) return KIWI_PASTEBOARD_INVALID;
    }
    [board clearContents];
    return [board writeObjects:@[item]] ? KIWI_PASTEBOARD_OK : KIWI_PASTEBOARD_UNAVAILABLE;
  }
}

char *kiwi_cocoa_test_pasteboard_create(void) {
  @autoreleasepool {
    const char *name = [NSPasteboard pasteboardWithUniqueName].name.UTF8String;
    return name != NULL ? strdup(name) : NULL;
  }
}

void kiwi_cocoa_test_pasteboard_destroy(char *name) {
  @autoreleasepool {
    if (name == NULL) return;
    [pasteboard(name) releaseGlobally];
    free(name);
  }
}
