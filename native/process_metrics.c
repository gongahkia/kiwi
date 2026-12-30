#define _DARWIN_C_SOURCE 1
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>
#include <mach/mach.h>

/* Internal benchmark observations, not peak RSS or system-wide memory. */
uint64_t kiwi_process_resident_bytes(void) {
  mach_task_basic_info_data_t info;
  mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
  if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
  return info.resident_size;
}

double kiwi_process_monotonic_seconds(void) {
  struct timespec value;
  /* Darwin CLOCK_MONOTONIC is calendar/boot-time based and microsecond-grained.
   * The raw continuous clock is unadjusted and includes system sleep. */
  if (clock_gettime(CLOCK_MONOTONIC_RAW, &value) != 0) return -1;
  return (double)value.tv_sec + (double)value.tv_nsec / 1000000000.0;
}

const char *kiwi_process_monotonic_clock(void) {
  return "CLOCK_MONOTONIC_RAW";
}
