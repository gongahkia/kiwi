#undef NDEBUG
#include "tree_watch.h"
#include <assert.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

static void write_file(const char *path, const char *text) {
  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  assert(fd >= 0 && write(fd, text, strlen(text)) == (ssize_t)strlen(text));
  assert(close(fd) == 0);
}

/* Whether a path ending in name is reported within the time given. */
static int reported(KiwiTreeWatch *watch, const char *name, int milliseconds) {
  static char buffer[65536];
  for (int waited = 0; waited <= milliseconds; waited += 50) {
    struct pollfd descriptor = { .fd = kiwi_tree_watch_fd(watch), .events = POLLIN };
    if (poll(&descriptor, 1, 50) != 1) continue;
    int missed = 0;
    size_t bytes = kiwi_tree_watch_take(watch, buffer, sizeof(buffer), &missed);
    for (size_t at = 0; at < bytes; at += strlen(buffer + at) + 1) {
      size_t length = strlen(buffer + at), wanted = strlen(name);
      if (length >= wanted && strcmp(buffer + at + length - wanted, name) == 0) return 1;
    }
  }
  return 0;
}

int main(void) {
  char directory[] = "/tmp/kiwi-tree-watch-XXXXXX", real[PATH_MAX], path[PATH_MAX + 64];
  assert(mkdtemp(directory) && realpath(directory, real));
  assert(!kiwi_tree_watch_create(NULL, 0.05) && !kiwi_tree_watch_create("relative", 0.05));
  snprintf(path, sizeof(path), "%s/deep", real);
  assert(mkdir(path, 0700) == 0);
  usleep(300000);
  KiwiTreeWatch *watch = kiwi_tree_watch_create(real, 0.05);
  assert(watch);
  assert(fcntl(kiwi_tree_watch_fd(watch), F_GETFD) & FD_CLOEXEC);
  snprintf(path, sizeof(path), "%s/deep/one.txt", real);
  write_file(path, "one");
  assert(reported(watch, "/deep/one.txt", 5000)); // below the directory, without naming it
  reported(watch, "nothing", 500);
  write_file(path, "two");
  assert(reported(watch, "/deep/one.txt", 5000));
  assert(unlink(path) == 0);
  assert(reported(watch, "/deep/one.txt", 5000));
  snprintf(path, sizeof(path), "%s/deep", real);
  assert(rmdir(path) == 0);
  kiwi_tree_watch_destroy(watch);
  assert(rmdir(real) == 0);
  for (int i = 0; i < 50; ++i) { // starting and stopping leaves nothing behind
    watch = kiwi_tree_watch_create("/tmp", 0.05);
    assert(watch && kiwi_tree_watch_fd(watch) < 32);
    kiwi_tree_watch_destroy(watch);
  }
  puts("Kiwi tree watch passed.");
  return 0;
}
