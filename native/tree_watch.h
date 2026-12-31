#ifndef KIWI_TREE_WATCH_H
#define KIWI_TREE_WATCH_H
#include <stddef.h>

/* What changed anywhere below one directory, through FSEvents. The descriptor
 * becomes readable when there is something to take. Paths are absolute, resolved
 * and separated by NUL. Owned by one thread. */
typedef struct KiwiTreeWatch KiwiTreeWatch;
KiwiTreeWatch *kiwi_tree_watch_create(const char *directory, double latency);
int kiwi_tree_watch_fd(const KiwiTreeWatch *watch);
/* Copies whole paths into buffer and returns the bytes used. missed is set when
 * more changed than could be kept, or the system dropped events. */
size_t kiwi_tree_watch_take(KiwiTreeWatch *watch, char *buffer, size_t capacity, int *missed);
void kiwi_tree_watch_destroy(KiwiTreeWatch *watch);
#endif
