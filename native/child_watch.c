#include "child_watch.h"
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/event.h>

int kiwi_child_watch_open(int pid) {
  if (pid <= 0) { errno = EINVAL; return -1; }
  int fd = kqueue();
  if (fd < 0) return -1;
  struct kevent event;
  EV_SET(&event, (uintptr_t)pid, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
  if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 || kevent(fd, &event, 1, NULL, 0, NULL) < 0) {
    int saved_errno = errno;
    close(fd);
    errno = saved_errno;
    return -1;
  }
  return fd;
}
