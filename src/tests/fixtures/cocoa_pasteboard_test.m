#import <AppKit/AppKit.h>
#include "cocoa_pasteboard.h"
#include <assert.h>
#include <string.h>

int main(void) {
  @autoreleasepool {
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    assert(board != nil);
    const char *name = board.name.UTF8String;
    int64_t initial_revision = kiwi_cocoa_pasteboard_revision(name);
    assert(initial_revision >= 0);
    const char image[] = { 0, (char)0xff, 'p', 'n', 'g' };
    const KiwiCocoaPasteboardItem items[] = {
      { "public.utf8-plain-text", "Kiwi 日", sizeof("Kiwi 日") - 1 },
      { "public.html", "<b>Kiwi</b>", sizeof("<b>Kiwi</b>") - 1 },
      { "public.png", image, sizeof(image) },
      { "io.github.gongahkia.kiwi.mime.6170702f78", image, sizeof(image) },
    };
    assert(kiwi_cocoa_pasteboard_write(name, items, 4) == KIWI_PASTEBOARD_OK);
    int64_t revision = kiwi_cocoa_pasteboard_revision(name);
    assert(revision > initial_revision);
    assert([[board stringForType:NSPasteboardTypeString] isEqualToString:@"Kiwi 日"]);
    assert(board.pasteboardItems.count == 1);
    size_t length = 0;
    char formats[1024];
    assert(kiwi_cocoa_pasteboard_formats(name, formats, 1, &length) == KIWI_PASTEBOARD_TOO_LARGE);
    assert(kiwi_cocoa_pasteboard_formats(name, formats, sizeof(formats), &length) == KIWI_PASTEBOARD_OK);
    assert(length > 0 && formats[length - 1] == '\0');
    KiwiCocoaPasteboardData data;
    for (size_t index = 0; index < 4; ++index) {
      BOOL found = NO;
      for (size_t at = 0; at < length; at += strlen(formats + at) + 1)
        if (strcmp(formats + at, items[index].type) == 0) found = YES;
      assert(found);
      assert(kiwi_cocoa_pasteboard_read(name, items[index].type, items[index].length, &data) == KIWI_PASTEBOARD_OK);
      assert(data.length == items[index].length && memcmp(data.bytes, items[index].bytes, data.length) == 0);
      kiwi_cocoa_pasteboard_release(&data);
      assert(data.storage == NULL);
    }
    assert(kiwi_cocoa_pasteboard_read(name, "public.png", 4, &data) == KIWI_PASTEBOARD_TOO_LARGE);
    assert(kiwi_cocoa_pasteboard_read(name, "public.jpeg", 16, &data) == KIWI_PASTEBOARD_MISSING);
    const KiwiCocoaPasteboardItem invalid[] = { items[0], items[0] };
    assert(kiwi_cocoa_pasteboard_write(name, invalid, 2) == KIWI_PASTEBOARD_INVALID);
    const KiwiCocoaPasteboardItem oversized = { "public.png", "x", 64 * 1024 * 1024 + 1 };
    assert(kiwi_cocoa_pasteboard_write(name, &oversized, 1) == KIWI_PASTEBOARD_TOO_LARGE);
    assert(kiwi_cocoa_pasteboard_revision(name) == revision);

    const KiwiCocoaPasteboardItem empty = { "public.html", "", 0 };
    assert(kiwi_cocoa_pasteboard_write(name, &empty, 1) == KIWI_PASTEBOARD_OK);
    assert(kiwi_cocoa_pasteboard_read(name, empty.type, 0, &data) == KIWI_PASTEBOARD_OK);
    assert(data.length == 0);
    kiwi_cocoa_pasteboard_release(&data);
    [board releaseGlobally];
  }
  puts("Cocoa private pasteboard passed: text interoperability, binary representations, revisions, and bounded reads and writes.");
  return 0;
}
