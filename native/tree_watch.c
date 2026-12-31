#define _DARWIN_C_SOURCE
#include "tree_watch.h"
#include <CoreServices/CoreServices.h>
#include <dispatch/dispatch.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define KEPT_BYTES 65536

struct KiwiTreeWatch {
  FSEventStreamRef stream;
  dispatch_queue_t queue;
  pthread_mutex_t lock;
  int wake[2], missed;
  size_t used;
  char kept[KEPT_BYTES];
};

static void changed(ConstFSEventStreamRef stream, void *context, size_t count, void *paths,
                    const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
  (void)stream; (void)ids;
  KiwiTreeWatch *watch = context;
  const FSEventStreamEventFlags content = kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved |
    kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemModified;
  const FSEventStreamEventFlags lost = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped |
    kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged;
  int seen = 0;
  pthread_mutex_lock(&watch->lock);
  for (size_t i = 0; i < count; ++i) {
    const char *path = ((const char **)paths)[i];
    size_t bytes = strlen(path) + 1;
    if (flags[i] & lost) { watch->missed = seen = 1; continue; }
    if (!(flags[i] & content)) continue; // attributes, such as when it was last opened
    seen = 1;
    if (watch->used + bytes > KEPT_BYTES) { watch->missed = 1; continue; }
    memcpy(watch->kept + watch->used, path, bytes);
    watch->used += bytes;
  }
  pthread_mutex_unlock(&watch->lock);
  if (seen) (void)!write(watch->wake[1], "", 1); // a full pipe is already readable
}

KiwiTreeWatch *kiwi_tree_watch_create(const char *directory, double latency) {
  if (!directory || directory[0] != '/') return NULL;
  KiwiTreeWatch *watch = calloc(1, sizeof(*watch));
  if (!watch) return NULL;
  watch->wake[0] = watch->wake[1] = -1;
  pthread_mutex_init(&watch->lock, NULL);
  int ready = pipe(watch->wake) == 0;
  for (int end = 0; ready && end < 2; ++end) {
    ready = fcntl(watch->wake[end], F_SETFD, FD_CLOEXEC) == 0 && fcntl(watch->wake[end], F_SETFL, O_NONBLOCK) == 0;
  }
  CFStringRef path = ready ? CFStringCreateWithFileSystemRepresentation(NULL, directory) : NULL;
  CFArrayRef paths = path ? CFArrayCreate(NULL, (const void **)&path, 1, &kCFTypeArrayCallBacks) : NULL;
  if (paths) {
    FSEventStreamContext context = {0, watch, NULL, NULL, NULL};
    watch->stream = FSEventStreamCreate(NULL, changed, &context, paths, kFSEventStreamEventIdSinceNow, latency,
      kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer);
  }
  if (paths) CFRelease(paths);
  if (path) CFRelease(path);
  if (watch->stream) {
    watch->queue = dispatch_queue_create("kiwi.tree-watch", DISPATCH_QUEUE_SERIAL);
    FSEventStreamSetDispatchQueue(watch->stream, watch->queue);
    if (FSEventStreamStart(watch->stream)) return watch;
  }
  kiwi_tree_watch_destroy(watch);
  return NULL;
}

int kiwi_tree_watch_fd(const KiwiTreeWatch *watch) { return watch ? watch->wake[0] : -1; }

size_t kiwi_tree_watch_take(KiwiTreeWatch *watch, char *buffer, size_t capacity, int *missed) {
  char wakes[64];
  while (read(watch->wake[0], wakes, sizeof(wakes)) > 0) {}
  pthread_mutex_lock(&watch->lock);
  size_t bytes = watch->used <= capacity ? watch->used : 0;
  *missed = watch->missed || bytes < watch->used;
  memcpy(buffer, watch->kept, bytes);
  watch->used = 0;
  watch->missed = 0;
  pthread_mutex_unlock(&watch->lock);
  return bytes;
}

static void nothing(void *context) { (void)context; }

void kiwi_tree_watch_destroy(KiwiTreeWatch *watch) {
  if (!watch) return;
  if (watch->stream) {
    FSEventStreamStop(watch->stream);
    FSEventStreamInvalidate(watch->stream);
    if (watch->queue) dispatch_sync_f(watch->queue, NULL, nothing); // let a running callback leave
    FSEventStreamRelease(watch->stream);
  }
  if (watch->queue) dispatch_release(watch->queue);
  for (int end = 0; end < 2; ++end) if (watch->wake[end] >= 0) close(watch->wake[end]);
  pthread_mutex_destroy(&watch->lock);
  free(watch);
}
