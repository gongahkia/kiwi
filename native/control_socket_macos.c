#define _DARWIN_C_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

static int configure(int fd) {
  const int enabled = 1;
  if (fd < 0) return -1;
  if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 || fcntl(fd, F_SETFL, O_NONBLOCK) < 0 ||
      setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, sizeof(enabled)) < 0) {
    close(fd);
    return -1;
  }
  return fd;
}

static int same_user(int fd) {
  uid_t uid;
  gid_t gid;
  return getpeereid(fd, &uid, &gid) == 0 && uid == geteuid();
}

/* A Kiwi that was killed leaves its socket file behind, and nobody answers there. A busy one can refuse too, so ask more than once. */
static int abandoned(const struct sockaddr_un *address) {
  struct stat information;
  if (lstat(address->sun_path, &information) != 0 || !S_ISSOCK(information.st_mode) || information.st_uid != geteuid()) return 0;
  for (int attempt = 0; attempt < 4; ++attempt) {
    if (attempt > 0) usleep(50000);
    int fd = configure(socket(AF_UNIX, SOCK_STREAM, 0));
    if (fd < 0) return 0;
    int refused = connect(fd, (const struct sockaddr *)address, address->sun_len) < 0 && errno == ECONNREFUSED;
    close(fd);
    if (!refused) return 0;
  }
  return 1;
}

int kiwi_darwin_control_open(const char *name, int server, char *path, size_t size) {
  char directory[64];
  snprintf(directory, sizeof(directory), "/tmp/kiwi-control-%lu", (unsigned long)geteuid());
  if (server && mkdir(directory, 0700) < 0 && errno != EEXIST) return -1;
  struct stat information;
  if (lstat(directory, &information) != 0 || !S_ISDIR(information.st_mode) ||
      (information.st_mode & 0777) != 0700 || information.st_uid != geteuid()) return -1;

  struct sockaddr_un address = { .sun_family = AF_UNIX };
  int length = snprintf(address.sun_path, sizeof(address.sun_path), "%s/%s.sock", directory, name);
  if (length < 0 || (size_t)length >= sizeof(address.sun_path) || (size_t)length >= size) return -1;
  address.sun_len = SUN_LEN(&address);
  memcpy(path, address.sun_path, (size_t)length + 1);
  int fd = configure(socket(AF_UNIX, SOCK_STREAM, 0));
  if (fd < 0) return -1;
  if (server) {
    int bound = bind(fd, (struct sockaddr *)&address, address.sun_len);
    if (bound < 0 && errno == EADDRINUSE && abandoned(&address) && unlink(path) == 0) bound = bind(fd, (struct sockaddr *)&address, address.sun_len);
    if (bound == 0) {
      if (listen(fd, 128) == 0) return fd;
      unlink(path);
    }
  } else if (connect(fd, (struct sockaddr *)&address, address.sun_len) == 0 && same_user(fd)) {
    return fd;
  }
  close(fd);
  return -1;
}

/* Whether the other side has closed. End-of-stream does not tell: clients close their sending half after the request. */
int kiwi_darwin_control_gone(int fd) {
  struct sockaddr_un address;
  socklen_t size = sizeof(address);
  return getpeername(fd, (struct sockaddr *)&address, &size) != 0;
}

/* The names in this user's folder, one per line. Nobody may answer there any more. Returns how many fit. */
int kiwi_darwin_control_names(char *names, size_t size) {
  char directory[64];
  snprintf(directory, sizeof(directory), "/tmp/kiwi-control-%lu", (unsigned long)geteuid());
  struct stat information;
  if (lstat(directory, &information) != 0 || !S_ISDIR(information.st_mode) || information.st_uid != geteuid()) return 0;
  DIR *opened = opendir(directory);
  if (!opened) return 0;
  int count = 0;
  size_t used = 0;
  for (struct dirent *entry; (entry = readdir(opened)) != NULL;) {
    size_t length = strlen(entry->d_name);
    if (length < 6 || strcmp(entry->d_name + length - 5, ".sock") != 0 || used + length - 4 >= size) continue;
    memcpy(names + used, entry->d_name, length - 5);
    used += length - 5;
    names[used++] = '\n';
    ++count;
  }
  closedir(opened);
  names[used] = 0;
  return count;
}

int kiwi_darwin_control_accept(int listener) {
  int fd = configure(accept(listener, NULL, NULL));
  if (fd < 0 || same_user(fd)) return fd;
  close(fd);
  return -1;
}
