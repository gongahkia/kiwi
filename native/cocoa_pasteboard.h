#ifndef KIWI_COCOA_PASTEBOARD_H
#define KIWI_COCOA_PASTEBOARD_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
  const char *type;
  const char *bytes;
  size_t length;
} KiwiCocoaPasteboardItem;

typedef struct {
  void *storage;
  const char *bytes;
  size_t length;
} KiwiCocoaPasteboardData;

enum {
  KIWI_PASTEBOARD_OK = 1,
  KIWI_PASTEBOARD_MISSING = 0,
  KIWI_PASTEBOARD_UNAVAILABLE = -1,
  KIWI_PASTEBOARD_TOO_LARGE = -2,
  KIWI_PASTEBOARD_CHANGED = -3,
  KIWI_PASTEBOARD_INVALID = -4,
};

/* A null name selects the general pasteboard. Named boards allow isolated
 * bridge tests without launching Kiwi or touching the user's clipboard. */
int64_t kiwi_cocoa_pasteboard_revision(const char *name);
int kiwi_cocoa_pasteboard_formats(const char *name, char *buffer, size_t capacity, size_t *length);
int kiwi_cocoa_pasteboard_read(const char *name, const char *type, size_t maximum, KiwiCocoaPasteboardData *output);
void kiwi_cocoa_pasteboard_release(KiwiCocoaPasteboardData *data);
int kiwi_cocoa_pasteboard_write(const char *name, const KiwiCocoaPasteboardItem *items, size_t count);

#endif
