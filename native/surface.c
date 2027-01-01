#include <GLFW/glfw3.h>
#include <webgpu/webgpu.h>
#include "kiwi_render_model.h"
#include "pty_watch.h"

void kiwi_cocoa_wake(void);

static void kiwi_glfw_pty_ready(void *userdata) {
  (void)userdata;
  kiwi_cocoa_wake();
}

KiwiPtyWatch *kiwi_surface_create_pty_watch(void) {
  return kiwi_pty_watch_create(kiwi_glfw_pty_ready, NULL);
}

#include <webgpu/wgpu.h>
#include <signal.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdint.h>
#include <fcntl.h>
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <termios.h>
#include <unistd.h>

extern char **environ;

static char kiwi_surface_error[2048];

void kiwi_surface_set_error(const char *message) {
  if (message == NULL) {
    kiwi_surface_error[0] = '\0';
    return;
  }
  snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "%s", message);
}

static void kiwi_copy_message(WGPUStringView message) {
  size_t length = message.length;
  if (message.data == NULL) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "no native error message supplied");
    return;
  }
  if (length >= sizeof(kiwi_surface_error)) {
    length = sizeof(kiwi_surface_error) - 1;
  }
  snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "%.*s", (int)length, message.data);
}

typedef struct KiwiRequestResult {
  WGPUAdapter adapter;
  WGPUDevice device;
  uint32_t status;
} KiwiRequestResult;

static int kiwi_wait_for_request(WGPUInstance instance, KiwiRequestResult *result) {
  const struct timespec delay = {.tv_sec = 0, .tv_nsec = 1000000};
  for (int attempt = 0; attempt < 10000; ++attempt) {
    wgpuInstanceProcessEvents(instance);
    if (result->status != 0) {
      return 1;
    }
    nanosleep(&delay, NULL);
  }
  return 0;
}

static void kiwi_adapter_callback(WGPURequestAdapterStatus status, WGPUAdapter adapter,
                                  WGPUStringView message, void *userdata1, void *userdata2) {
  (void)userdata2;
  KiwiRequestResult *result = userdata1;
  result->status = status;
  result->adapter = adapter;
  if (status != WGPURequestAdapterStatus_Success) {
    kiwi_copy_message(message);
  }
}

static void kiwi_device_callback(WGPURequestDeviceStatus status, WGPUDevice device,
                                 WGPUStringView message, void *userdata1, void *userdata2) {
  (void)userdata2;
  KiwiRequestResult *result = userdata1;
  result->status = status;
  result->device = device;
  if (status != WGPURequestDeviceStatus_Success) {
    kiwi_copy_message(message);
  }
}

typedef struct KiwiMapResult {
  WGPUMapAsyncStatus status;
} KiwiMapResult;

enum { KIWI_TIMESTAMP_SLOT_COUNT = 3, KIWI_TIMESTAMP_MAX_PASSES = 64 };

typedef struct KiwiTimestampMapState {
  WGPUMapAsyncStatus status;
  int detached;
} KiwiTimestampMapState;

typedef struct KiwiTimestampSlot {
  WGPUBuffer resolve_buffer;
  WGPUBuffer read_buffer;
  KiwiTimestampMapState *map;
  uint64_t frame;
  struct timespec submitted_at;
  int occupied;
  int map_requested;
} KiwiTimestampSlot;

typedef struct KiwiTimestampTracker {
  WGPUInstance instance;
  WGPUQuerySet queries;
  WGPUPassTimestampWrites *writes;
  uint32_t pass_count;
  uint64_t byte_size;
  int active_slot;
  uint32_t dropped_frames;
  KiwiTimestampSlot slots[KIWI_TIMESTAMP_SLOT_COUNT];
} KiwiTimestampTracker;

typedef struct KiwiTimestampSample {
  uint64_t frame;
  uint32_t pass_index;
  uint64_t begin_ticks;
  uint64_t end_ticks;
  uint64_t map_latency_ns;
} KiwiTimestampSample;

/*
 * Framebuffer capture is deliberately an opt-in diagnostic path.  It copies a
 * presented surface texture into a bounded MAP_READ buffer so the native
 * Kitty-media smoke tests inspect pixels produced by the compositor, rather
 * than image-upload or pass-registration metadata.
 */
enum { KIWI_FRAMEBUFFER_SLOT_COUNT = 3, KIWI_FRAMEBUFFER_MAX_BYTES = 32 * 1024 * 1024 };

typedef struct KiwiFramebufferMapState {
  WGPUMapAsyncStatus status;
  int detached;
} KiwiFramebufferMapState;

typedef struct KiwiFramebufferSlot {
  WGPUBuffer read_buffer;
  KiwiFramebufferMapState *map;
  uint64_t frame;
  int occupied;
  int map_requested;
} KiwiFramebufferSlot;

typedef struct KiwiFramebufferCapture {
  WGPUInstance instance;
  uint32_t width;
  uint32_t height;
  uint32_t format;
  uint32_t bytes_per_row;
  uint64_t byte_size;
  uint8_t expected_red;
  uint8_t expected_green;
  uint8_t expected_blue;
  uint8_t expected_tolerance;
  int expected_rgb_enabled;
  int active_slot;
  uint32_t dropped_frames;
  KiwiFramebufferSlot slots[KIWI_FRAMEBUFFER_SLOT_COUNT];
} KiwiFramebufferCapture;

typedef struct KiwiFramebufferSample {
  uint64_t frame;
  uint64_t checksum;
  uint64_t opaque_pixels;
  uint64_t fully_opaque_pixels;
  uint64_t transparent_pixels;
  uint64_t red_dominant_pixels;
  uint64_t blue_dominant_pixels;
  uint64_t expected_rgb_pixels;
  uint32_t modal_rgb;
  uint64_t modal_rgb_pixels;
} KiwiFramebufferSample;

void kiwi_framebuffer_capture_destroy(KiwiFramebufferCapture *capture);

void kiwi_timestamp_tracker_destroy(KiwiTimestampTracker *tracker);

static void kiwi_buffer_map_callback(WGPUMapAsyncStatus status, WGPUStringView message,
                                     void *userdata1, void *userdata2) {
  (void)userdata2;
  KiwiMapResult *result = userdata1;
  result->status = status;
  if (status != WGPUMapAsyncStatus_Success) {
    kiwi_copy_message(message);
  }
}

static void kiwi_timestamp_map_callback(WGPUMapAsyncStatus status, WGPUStringView message,
                                        void *userdata1, void *userdata2) {
  (void)userdata2;
  KiwiTimestampMapState *map = userdata1;
  map->status = status;
  if (status != WGPUMapAsyncStatus_Success) {
    kiwi_copy_message(message);
  }
  if (map->detached) free(map);
}

static void kiwi_framebuffer_map_callback(WGPUMapAsyncStatus status, WGPUStringView message,
                                          void *userdata1, void *userdata2) {
  (void)userdata2;
  KiwiFramebufferMapState *map = userdata1;
  map->status = status;
  if (status != WGPUMapAsyncStatus_Success) kiwi_copy_message(message);
  if (map->detached) free(map);
}

static void kiwi_uncaptured_error(const WGPUDevice *device, WGPUErrorType type,
                                  WGPUStringView message, void *userdata1, void *userdata2) {
  (void)device;
  (void)userdata1;
  (void)userdata2;
  snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "wgpu error %d: ", type);
  size_t prefix = strlen(kiwi_surface_error);
  if (message.data != NULL && prefix < sizeof(kiwi_surface_error) - 1) {
    size_t length = message.length;
    size_t available = sizeof(kiwi_surface_error) - prefix - 1;
    if (length > available) {
      length = available;
    }
    memcpy(kiwi_surface_error + prefix, message.data, length);
    kiwi_surface_error[prefix + length] = '\0';
  }
}

static void kiwi_device_lost(const WGPUDevice *device, WGPUDeviceLostReason reason,
                             WGPUStringView message, void *userdata1, void *userdata2) {
  (void)device;
  (void)userdata1;
  (void)userdata2;
  snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "wgpu device lost %d: ", reason);
  size_t prefix = strlen(kiwi_surface_error);
  if (message.data != NULL && prefix < sizeof(kiwi_surface_error) - 1) {
    size_t length = message.length;
    size_t available = sizeof(kiwi_surface_error) - prefix - 1;
    if (length > available) {
      length = available;
    }
    memcpy(kiwi_surface_error + prefix, message.data, length);
    kiwi_surface_error[prefix + length] = '\0';
  }
}

const char *kiwi_surface_last_error(void) {
  return kiwi_surface_error;
}

void kiwi_surface_clear_error(void) {
  kiwi_surface_error[0] = '\0';
}



uint32_t kiwi_native_backend_type(void) {
  return WGPUBackendType_Metal;
}

const char *kiwi_native_backend_name(void) {
  return "Metal";
}

WGPUAdapter kiwi_request_adapter_sync(WGPUInstance instance, WGPUSurface surface) {
  KiwiRequestResult result = {0};
  WGPURequestAdapterOptions options = WGPU_REQUEST_ADAPTER_OPTIONS_INIT;
  WGPURequestAdapterCallbackInfo callback = WGPU_REQUEST_ADAPTER_CALLBACK_INFO_INIT;

  kiwi_surface_error[0] = '\0';
  options.featureLevel = WGPUFeatureLevel_Core;
  options.backendType = kiwi_native_backend_type();
  options.compatibleSurface = surface;
  callback.mode = WGPUCallbackMode_AllowProcessEvents;
  callback.callback = kiwi_adapter_callback;
  callback.userdata1 = &result;
  (void)wgpuInstanceRequestAdapter(instance, &options, callback);
  if (!kiwi_wait_for_request(instance, &result)) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timed out waiting for wgpu adapter request");
    return NULL;
  }
  if (result.status != WGPURequestAdapterStatus_Success || result.adapter == NULL) {
    if (kiwi_surface_error[0] == '\0') {
      snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "wgpu adapter request failed with status %d", result.status);
    }
    return NULL;
  }
  return result.adapter;
}

static WGPUDevice kiwi_request_device_sync_with_features(WGPUInstance instance, WGPUAdapter adapter,
                                                         const WGPUFeatureName *features, size_t feature_count) {
  KiwiRequestResult result = {0};
  WGPUDeviceDescriptor descriptor = WGPU_DEVICE_DESCRIPTOR_INIT;
  WGPURequestDeviceCallbackInfo callback = WGPU_REQUEST_DEVICE_CALLBACK_INFO_INIT;

  kiwi_surface_error[0] = '\0';
  descriptor.label = (WGPUStringView){.data = "kiwi-m0-device", .length = WGPU_STRLEN};
  descriptor.requiredFeatures = features;
  descriptor.requiredFeatureCount = feature_count;
  descriptor.deviceLostCallbackInfo.callback = kiwi_device_lost;
  descriptor.uncapturedErrorCallbackInfo.callback = kiwi_uncaptured_error;
  callback.mode = WGPUCallbackMode_AllowProcessEvents;
  callback.callback = kiwi_device_callback;
  callback.userdata1 = &result;
  (void)wgpuAdapterRequestDevice(adapter, &descriptor, callback);
  if (!kiwi_wait_for_request(instance, &result)) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timed out waiting for wgpu device request");
    return NULL;
  }
  if (result.status != WGPURequestDeviceStatus_Success || result.device == NULL) {
    if (kiwi_surface_error[0] == '\0') {
      snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "wgpu device request failed with status %d", result.status);
    }
    return NULL;
  }
  return result.device;
}

WGPUDevice kiwi_request_device_sync(WGPUInstance instance, WGPUAdapter adapter) {
  return kiwi_request_device_sync_with_features(instance, adapter, NULL, 0);
}

WGPUDevice kiwi_request_timestamp_device_sync(WGPUInstance instance, WGPUAdapter adapter) {
  const WGPUFeatureName features[] = {WGPUFeatureName_TimestampQuery};
  return kiwi_request_device_sync_with_features(instance, adapter, features, 1);
}

int kiwi_timestamp_query_probe(WGPUInstance instance, WGPUAdapter adapter) {
  if (!wgpuAdapterHasFeature(adapter, WGPUFeatureName_TimestampQuery)) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "adapter does not expose timestamp-query");
    return 0;
  }

  const WGPUFeatureName features[] = {WGPUFeatureName_TimestampQuery};
  WGPUDevice device = kiwi_request_device_sync_with_features(instance, adapter, features, 1);
  if (device == NULL) {
    return 0;
  }

  WGPUQuerySetDescriptor query_descriptor = WGPU_QUERY_SET_DESCRIPTOR_INIT;
  query_descriptor.label = (WGPUStringView){.data = "kiwi-timestamp-probe", .length = WGPU_STRLEN};
  query_descriptor.type = WGPUQueryType_Timestamp;
  query_descriptor.count = 2;
  WGPUQuerySet queries = wgpuDeviceCreateQuerySet(device, &query_descriptor);
  if (queries == NULL) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp query set creation returned null");
    wgpuDeviceDestroy(device);
    wgpuDeviceRelease(device);
    return 0;
  }

  WGPUBufferDescriptor resolve_descriptor = WGPU_BUFFER_DESCRIPTOR_INIT;
  resolve_descriptor.label = (WGPUStringView){.data = "kiwi-timestamp-probe-resolve", .length = WGPU_STRLEN};
  resolve_descriptor.size = 2 * sizeof(uint64_t);
  resolve_descriptor.usage = WGPUBufferUsage_QueryResolve | WGPUBufferUsage_CopySrc;
  WGPUBuffer resolve_buffer = wgpuDeviceCreateBuffer(device, &resolve_descriptor);
  WGPUBufferDescriptor read_descriptor = WGPU_BUFFER_DESCRIPTOR_INIT;
  read_descriptor.label = (WGPUStringView){.data = "kiwi-timestamp-probe-read", .length = WGPU_STRLEN};
  read_descriptor.size = resolve_descriptor.size;
  read_descriptor.usage = WGPUBufferUsage_MapRead | WGPUBufferUsage_CopyDst;
  WGPUBuffer read_buffer = wgpuDeviceCreateBuffer(device, &read_descriptor);
  WGPUCommandEncoder encoder = wgpuDeviceCreateCommandEncoder(device, NULL);
  WGPUTextureDescriptor texture_descriptor = WGPU_TEXTURE_DESCRIPTOR_INIT;
  texture_descriptor.label = (WGPUStringView){.data = "kiwi-timestamp-probe-target", .length = WGPU_STRLEN};
  texture_descriptor.usage = WGPUTextureUsage_RenderAttachment;
  texture_descriptor.dimension = WGPUTextureDimension_2D;
  texture_descriptor.size = (WGPUExtent3D){.width = 1, .height = 1, .depthOrArrayLayers = 1};
  texture_descriptor.format = WGPUTextureFormat_R8Unorm;
  texture_descriptor.mipLevelCount = 1;
  texture_descriptor.sampleCount = 1;
  WGPUTexture target_texture = wgpuDeviceCreateTexture(device, &texture_descriptor);
  WGPUTextureView target_view = target_texture == NULL ? NULL : wgpuTextureCreateView(target_texture, NULL);
  if (resolve_buffer == NULL || read_buffer == NULL || encoder == NULL || target_texture == NULL || target_view == NULL) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp probe resource creation returned null");
    if (target_view != NULL) wgpuTextureViewRelease(target_view);
    if (target_texture != NULL) wgpuTextureRelease(target_texture);
    if (encoder != NULL) wgpuCommandEncoderRelease(encoder);
    if (read_buffer != NULL) wgpuBufferRelease(read_buffer);
    if (resolve_buffer != NULL) wgpuBufferRelease(resolve_buffer);
    wgpuQuerySetRelease(queries);
    wgpuDeviceDestroy(device);
    wgpuDeviceRelease(device);
    return 0;
  }

  WGPUPassTimestampWrites timestamp_writes = WGPU_PASS_TIMESTAMP_WRITES_INIT;
  timestamp_writes.querySet = queries;
  timestamp_writes.beginningOfPassWriteIndex = 0;
  timestamp_writes.endOfPassWriteIndex = 1;
  WGPURenderPassColorAttachment attachment = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
  attachment.view = target_view;
  attachment.loadOp = WGPULoadOp_Clear;
  attachment.storeOp = WGPUStoreOp_Store;
  WGPURenderPassDescriptor pass_descriptor = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
  pass_descriptor.colorAttachmentCount = 1;
  pass_descriptor.colorAttachments = &attachment;
  pass_descriptor.timestampWrites = &timestamp_writes;
  WGPURenderPassEncoder pass = wgpuCommandEncoderBeginRenderPass(encoder, &pass_descriptor);
  if (pass == NULL) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp probe render pass creation returned null");
    wgpuTextureViewRelease(target_view);
    wgpuTextureRelease(target_texture);
    wgpuCommandEncoderRelease(encoder);
    wgpuBufferRelease(read_buffer);
    wgpuBufferRelease(resolve_buffer);
    wgpuQuerySetRelease(queries);
    wgpuDeviceDestroy(device);
    wgpuDeviceRelease(device);
    return 0;
  }
  wgpuRenderPassEncoderEnd(pass);
  wgpuRenderPassEncoderRelease(pass);
  wgpuCommandEncoderResolveQuerySet(encoder, queries, 0, 2, resolve_buffer, 0);
  wgpuCommandEncoderCopyBufferToBuffer(encoder, resolve_buffer, 0, read_buffer, 0, resolve_descriptor.size);
  WGPUCommandBuffer commands = wgpuCommandEncoderFinish(encoder, NULL);
  if (commands == NULL) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp probe command encoding returned null");
    wgpuTextureViewRelease(target_view);
    wgpuTextureRelease(target_texture);
    wgpuCommandEncoderRelease(encoder);
    wgpuBufferRelease(read_buffer);
    wgpuBufferRelease(resolve_buffer);
    wgpuQuerySetRelease(queries);
    wgpuDeviceDestroy(device);
    wgpuDeviceRelease(device);
    return 0;
  }
  WGPUQueue queue = wgpuDeviceGetQueue(device);
  wgpuQueueSubmit(queue, 1, &commands);

  KiwiMapResult map = {0};
  WGPUBufferMapCallbackInfo callback = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
  callback.mode = WGPUCallbackMode_AllowProcessEvents;
  callback.callback = kiwi_buffer_map_callback;
  callback.userdata1 = &map;
  struct timespec map_start;
  clock_gettime(CLOCK_MONOTONIC, &map_start);
  (void)wgpuBufferMapAsync(read_buffer, WGPUMapMode_Read, 0, resolve_descriptor.size, callback);
  const struct timespec delay = {.tv_sec = 0, .tv_nsec = 1000000};
  for (int attempt = 0; attempt < 10000 && map.status == 0; ++attempt) {
    wgpuInstanceProcessEvents(instance);
    nanosleep(&delay, NULL);
  }

  int result = 0;
  if (map.status == WGPUMapAsyncStatus_Success) {
    const uint64_t *timestamps = wgpuBufferGetConstMappedRange(read_buffer, 0, resolve_descriptor.size);
    if (timestamps != NULL) {
      struct timespec map_end;
      clock_gettime(CLOCK_MONOTONIC, &map_end);
      const double map_latency_ms = (map_end.tv_sec - map_start.tv_sec) * 1000.0 + (map_end.tv_nsec - map_start.tv_nsec) / 1000000.0;
      snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp query probe succeeded: delta=%llu ticks map-latency=%.3fms", (unsigned long long)(timestamps[1] - timestamps[0]), map_latency_ms);
      result = 1;
    } else {
      snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp query probe mapped range was null");
    }
    wgpuBufferUnmap(read_buffer);
  } else if (map.status == 0) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp query probe timed out waiting for asynchronous map callback");
  }

  wgpuCommandBufferRelease(commands);
  wgpuCommandEncoderRelease(encoder);
  wgpuTextureViewRelease(target_view);
  wgpuTextureRelease(target_texture);
  wgpuBufferRelease(read_buffer);
  wgpuBufferRelease(resolve_buffer);
  wgpuQuerySetRelease(queries);
  wgpuQueueRelease(queue);
  wgpuDeviceDestroy(device);
  wgpuDeviceRelease(device);
  return result;
}

KiwiTimestampTracker *kiwi_timestamp_tracker_new(WGPUInstance instance, WGPUDevice device, uint32_t pass_count) {
  if (pass_count == 0 || pass_count > KIWI_TIMESTAMP_MAX_PASSES) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp tracker pass count %u is outside 1..%u", pass_count, KIWI_TIMESTAMP_MAX_PASSES);
    return NULL;
  }
  KiwiTimestampTracker *tracker = calloc(1, sizeof(*tracker));
  if (tracker == NULL) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp tracker allocation failed");
    return NULL;
  }
  tracker->instance = instance;
  tracker->pass_count = pass_count;
  tracker->byte_size = 2 * pass_count * sizeof(uint64_t);
  tracker->active_slot = -1;

  WGPUQuerySetDescriptor query_descriptor = WGPU_QUERY_SET_DESCRIPTOR_INIT;
  query_descriptor.label = (WGPUStringView){.data = "kiwi-render-timestamp-queries", .length = WGPU_STRLEN};
  query_descriptor.type = WGPUQueryType_Timestamp;
  query_descriptor.count = 2 * pass_count;
  tracker->queries = wgpuDeviceCreateQuerySet(device, &query_descriptor);
  tracker->writes = calloc(pass_count, sizeof(*tracker->writes));
  if (tracker->queries == NULL || tracker->writes == NULL) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp tracker query allocation failed");
    if (tracker->queries != NULL) wgpuQuerySetRelease(tracker->queries);
    free(tracker->writes);
    free(tracker);
    return NULL;
  }
  for (uint32_t index = 0; index < pass_count; ++index) {
    tracker->writes[index] = (WGPUPassTimestampWrites)WGPU_PASS_TIMESTAMP_WRITES_INIT;
    tracker->writes[index].querySet = tracker->queries;
    tracker->writes[index].beginningOfPassWriteIndex = 2 * index;
    tracker->writes[index].endOfPassWriteIndex = 2 * index + 1;
  }

  for (uint32_t index = 0; index < KIWI_TIMESTAMP_SLOT_COUNT; ++index) {
    tracker->slots[index].map = calloc(1, sizeof(*tracker->slots[index].map));
    if (tracker->slots[index].map == NULL) {
      snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp tracker map state allocation failed");
      kiwi_timestamp_tracker_destroy(tracker);
      return NULL;
    }
    WGPUBufferDescriptor resolve_descriptor = WGPU_BUFFER_DESCRIPTOR_INIT;
    resolve_descriptor.label = (WGPUStringView){.data = "kiwi-render-timestamp-resolve", .length = WGPU_STRLEN};
    resolve_descriptor.size = tracker->byte_size;
    resolve_descriptor.usage = WGPUBufferUsage_QueryResolve | WGPUBufferUsage_CopySrc;
    tracker->slots[index].resolve_buffer = wgpuDeviceCreateBuffer(device, &resolve_descriptor);
    WGPUBufferDescriptor read_descriptor = WGPU_BUFFER_DESCRIPTOR_INIT;
    read_descriptor.label = (WGPUStringView){.data = "kiwi-render-timestamp-read", .length = WGPU_STRLEN};
    read_descriptor.size = tracker->byte_size;
    read_descriptor.usage = WGPUBufferUsage_MapRead | WGPUBufferUsage_CopyDst;
    tracker->slots[index].read_buffer = wgpuDeviceCreateBuffer(device, &read_descriptor);
    if (tracker->slots[index].resolve_buffer == NULL || tracker->slots[index].read_buffer == NULL) {
      snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp tracker readback buffer allocation failed");
      kiwi_timestamp_tracker_destroy(tracker);
      return NULL;
    }
  }
  return tracker;
}

void kiwi_timestamp_tracker_destroy(KiwiTimestampTracker *tracker) {
  if (tracker == NULL) return;
  for (uint32_t index = 0; index < KIWI_TIMESTAMP_SLOT_COUNT; ++index) {
    KiwiTimestampSlot *slot = &tracker->slots[index];
    if (slot->map != NULL && slot->map_requested && slot->map->status == 0 && slot->read_buffer != NULL) {
      wgpuBufferUnmap(slot->read_buffer);
    }
  }
  for (int attempt = 0; attempt < 100 && tracker->instance != NULL; ++attempt) {
    int pending = 0;
    for (uint32_t index = 0; index < KIWI_TIMESTAMP_SLOT_COUNT; ++index) {
      KiwiTimestampSlot *slot = &tracker->slots[index];
      if (slot->map != NULL && slot->map_requested && slot->map->status == 0) pending = 1;
    }
    if (!pending) break;
    wgpuInstanceProcessEvents(tracker->instance);
    const struct timespec delay = {.tv_sec = 0, .tv_nsec = 1000000};
    nanosleep(&delay, NULL);
  }
  for (uint32_t index = 0; index < KIWI_TIMESTAMP_SLOT_COUNT; ++index) {
    KiwiTimestampSlot *slot = &tracker->slots[index];
    if (slot->map != NULL && slot->map_requested && slot->map->status == WGPUMapAsyncStatus_Success && slot->read_buffer != NULL) {
      wgpuBufferUnmap(slot->read_buffer);
    }
    if (slot->map != NULL) {
      if (slot->map_requested && slot->map->status == 0) {
        slot->map->detached = 1;
      } else {
        free(slot->map);
      }
    }
    if (slot->read_buffer != NULL) wgpuBufferRelease(slot->read_buffer);
    if (slot->resolve_buffer != NULL) wgpuBufferRelease(slot->resolve_buffer);
  }
  if (tracker->queries != NULL) wgpuQuerySetRelease(tracker->queries);
  free(tracker->writes);
  free(tracker);
}

int kiwi_timestamp_tracker_begin(KiwiTimestampTracker *tracker, uint64_t frame) {
  if (tracker == NULL || tracker->active_slot >= 0) return 0;
  for (uint32_t index = 0; index < KIWI_TIMESTAMP_SLOT_COUNT; ++index) {
    KiwiTimestampSlot *slot = &tracker->slots[index];
    if (!slot->occupied) {
      slot->occupied = 1;
      slot->map->status = 0;
      slot->frame = frame;
      slot->map_requested = 0;
      tracker->active_slot = (int)index;
      return 1;
    }
  }
  tracker->dropped_frames += 1;
  return 0;
}

const WGPUPassTimestampWrites *kiwi_timestamp_tracker_writes(KiwiTimestampTracker *tracker, uint32_t pass_index) {
  if (tracker == NULL || tracker->active_slot < 0 || pass_index >= tracker->pass_count) return NULL;
  return &tracker->writes[pass_index];
}

void kiwi_timestamp_tracker_resolve(KiwiTimestampTracker *tracker, WGPUCommandEncoder encoder) {
  if (tracker == NULL || tracker->active_slot < 0) return;
  KiwiTimestampSlot *slot = &tracker->slots[tracker->active_slot];
  wgpuCommandEncoderResolveQuerySet(encoder, tracker->queries, 0, 2 * tracker->pass_count, slot->resolve_buffer, 0);
  wgpuCommandEncoderCopyBufferToBuffer(encoder, slot->resolve_buffer, 0, slot->read_buffer, 0, tracker->byte_size);
}

void kiwi_timestamp_tracker_submit(KiwiTimestampTracker *tracker) {
  if (tracker == NULL || tracker->active_slot < 0) return;
  KiwiTimestampSlot *slot = &tracker->slots[tracker->active_slot];
  clock_gettime(CLOCK_MONOTONIC, &slot->submitted_at);
  WGPUBufferMapCallbackInfo callback = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
  callback.mode = WGPUCallbackMode_AllowProcessEvents;
  callback.callback = kiwi_timestamp_map_callback;
  callback.userdata1 = slot->map;
  (void)wgpuBufferMapAsync(slot->read_buffer, WGPUMapMode_Read, 0, tracker->byte_size, callback);
  slot->map_requested = 1;
  tracker->active_slot = -1;
}

int kiwi_timestamp_tracker_poll(KiwiTimestampTracker *tracker, KiwiTimestampSample *samples, uint32_t capacity) {
  if (tracker == NULL || samples == NULL || capacity < tracker->pass_count) return -1;
  for (uint32_t slot_index = 0; slot_index < KIWI_TIMESTAMP_SLOT_COUNT; ++slot_index) {
    KiwiTimestampSlot *slot = &tracker->slots[slot_index];
    if (!slot->occupied || !slot->map_requested || slot->map->status == 0) continue;
    if (slot->map->status != WGPUMapAsyncStatus_Success) {
      slot->occupied = 0;
      slot->map_requested = 0;
      slot->map->status = 0;
      return -1;
    }
    const uint64_t *timestamps = wgpuBufferGetConstMappedRange(slot->read_buffer, 0, tracker->byte_size);
    if (timestamps == NULL) {
      snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "timestamp tracker mapped range was null");
      wgpuBufferUnmap(slot->read_buffer);
      slot->occupied = 0;
      slot->map_requested = 0;
      slot->map->status = 0;
      return -1;
    }
    struct timespec completed_at;
    clock_gettime(CLOCK_MONOTONIC, &completed_at);
    const uint64_t latency_ns = (completed_at.tv_sec - slot->submitted_at.tv_sec) * 1000000000ULL + (completed_at.tv_nsec - slot->submitted_at.tv_nsec);
    for (uint32_t pass_index = 0; pass_index < tracker->pass_count; ++pass_index) {
      samples[pass_index] = (KiwiTimestampSample){
        .frame = slot->frame,
        .pass_index = pass_index,
        .begin_ticks = timestamps[2 * pass_index],
        .end_ticks = timestamps[2 * pass_index + 1],
        .map_latency_ns = latency_ns,
      };
    }
    wgpuBufferUnmap(slot->read_buffer);
    slot->occupied = 0;
    slot->map_requested = 0;
    slot->map->status = 0;
    return (int)tracker->pass_count;
  }
  return 0;
}

uint32_t kiwi_timestamp_tracker_pending(const KiwiTimestampTracker *tracker) {
  if (tracker == NULL) return 0;
  uint32_t pending = 0;
  for (uint32_t index = 0; index < KIWI_TIMESTAMP_SLOT_COUNT; ++index) {
    if (tracker->slots[index].occupied) pending += 1;
  }
  return pending;
}

uint32_t kiwi_timestamp_tracker_dropped(const KiwiTimestampTracker *tracker) {
  return tracker == NULL ? 0 : tracker->dropped_frames;
}

KiwiFramebufferCapture *kiwi_framebuffer_capture_new(WGPUInstance instance, WGPUDevice device,
                                                      uint32_t width, uint32_t height, uint32_t format) {
  if (instance == NULL || device == NULL || width == 0 || height == 0) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "framebuffer capture requires a live device and nonzero dimensions");
    return NULL;
  }
  if (format != WGPUTextureFormat_RGBA8Unorm && format != WGPUTextureFormat_RGBA8UnormSrgb
      && format != WGPUTextureFormat_BGRA8Unorm && format != WGPUTextureFormat_BGRA8UnormSrgb) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "framebuffer capture supports only RGBA8/BGRA8 surfaces (format=%u)", format);
    return NULL;
  }
  const uint64_t source_bytes_per_row = (uint64_t)width * 4;
  const uint64_t bytes_per_row = (source_bytes_per_row + 255) & ~UINT64_C(255);
  const uint64_t byte_size = bytes_per_row * height;
  if (byte_size == 0 || byte_size > KIWI_FRAMEBUFFER_MAX_BYTES || bytes_per_row > UINT32_MAX) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "framebuffer capture size %llux%llu exceeds the %u-byte diagnostic bound",
             (unsigned long long)bytes_per_row, (unsigned long long)height, KIWI_FRAMEBUFFER_MAX_BYTES);
    return NULL;
  }
  KiwiFramebufferCapture *capture = calloc(1, sizeof(*capture));
  if (capture == NULL) {
    snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "framebuffer capture allocation failed");
    return NULL;
  }
  capture->instance = instance;
  capture->width = width;
  capture->height = height;
  capture->format = format;
  capture->bytes_per_row = (uint32_t)bytes_per_row;
  capture->byte_size = byte_size;
  capture->active_slot = -1;
  for (uint32_t index = 0; index < KIWI_FRAMEBUFFER_SLOT_COUNT; ++index) {
    KiwiFramebufferSlot *slot = &capture->slots[index];
    slot->map = calloc(1, sizeof(*slot->map));
    if (slot->map == NULL) {
      snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "framebuffer capture map-state allocation failed");
      kiwi_framebuffer_capture_destroy(capture);
      return NULL;
    }
    WGPUBufferDescriptor descriptor = WGPU_BUFFER_DESCRIPTOR_INIT;
    descriptor.label = (WGPUStringView){.data = "kiwi-framebuffer-capture", .length = WGPU_STRLEN};
    descriptor.size = byte_size;
    descriptor.usage = WGPUBufferUsage_MapRead | WGPUBufferUsage_CopyDst;
    slot->read_buffer = wgpuDeviceCreateBuffer(device, &descriptor);
    if (slot->read_buffer == NULL) {
      snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "framebuffer capture readback buffer allocation failed");
      kiwi_framebuffer_capture_destroy(capture);
      return NULL;
    }
  }
  return capture;
}

int kiwi_framebuffer_capture_set_expected_rgb(KiwiFramebufferCapture *capture, uint8_t red,
                                              uint8_t green, uint8_t blue, uint8_t tolerance) {
  if (capture == NULL) return 0;
  capture->expected_red = red;
  capture->expected_green = green;
  capture->expected_blue = blue;
  capture->expected_tolerance = tolerance;
  capture->expected_rgb_enabled = 1;
  return 1;
}

void kiwi_framebuffer_capture_destroy(KiwiFramebufferCapture *capture) {
  if (capture == NULL) return;
  for (uint32_t index = 0; index < KIWI_FRAMEBUFFER_SLOT_COUNT; ++index) {
    KiwiFramebufferSlot *slot = &capture->slots[index];
    if (slot->map != NULL && slot->map_requested && slot->map->status == 0 && slot->read_buffer != NULL) {
      wgpuBufferUnmap(slot->read_buffer);
    }
  }
  for (int attempt = 0; attempt < 100 && capture->instance != NULL; ++attempt) {
    int pending = 0;
    for (uint32_t index = 0; index < KIWI_FRAMEBUFFER_SLOT_COUNT; ++index) {
      KiwiFramebufferSlot *slot = &capture->slots[index];
      if (slot->map != NULL && slot->map_requested && slot->map->status == 0) pending = 1;
    }
    if (!pending) break;
    wgpuInstanceProcessEvents(capture->instance);
    const struct timespec delay = {.tv_sec = 0, .tv_nsec = 1000000};
    nanosleep(&delay, NULL);
  }
  for (uint32_t index = 0; index < KIWI_FRAMEBUFFER_SLOT_COUNT; ++index) {
    KiwiFramebufferSlot *slot = &capture->slots[index];
    if (slot->map != NULL && slot->map_requested && slot->map->status == WGPUMapAsyncStatus_Success && slot->read_buffer != NULL) {
      wgpuBufferUnmap(slot->read_buffer);
    }
    if (slot->map != NULL) {
      if (slot->map_requested && slot->map->status == 0) slot->map->detached = 1;
      else free(slot->map);
    }
    if (slot->read_buffer != NULL) wgpuBufferRelease(slot->read_buffer);
  }
  free(capture);
}

int kiwi_framebuffer_capture_begin(KiwiFramebufferCapture *capture, uint64_t frame) {
  if (capture == NULL || capture->active_slot >= 0) return 0;
  for (uint32_t index = 0; index < KIWI_FRAMEBUFFER_SLOT_COUNT; ++index) {
    KiwiFramebufferSlot *slot = &capture->slots[index];
    if (!slot->occupied) {
      slot->occupied = 1;
      slot->map->status = 0;
      slot->frame = frame;
      slot->map_requested = 0;
      capture->active_slot = (int)index;
      return 1;
    }
  }
  capture->dropped_frames += 1;
  return 0;
}

void kiwi_framebuffer_capture_abort(KiwiFramebufferCapture *capture) {
  if (capture == NULL || capture->active_slot < 0) return;
  KiwiFramebufferSlot *slot = &capture->slots[capture->active_slot];
  slot->occupied = 0;
  slot->map_requested = 0;
  slot->map->status = 0;
  capture->active_slot = -1;
}

void kiwi_framebuffer_capture_encode(KiwiFramebufferCapture *capture, WGPUCommandEncoder encoder, WGPUTexture texture) {
  if (capture == NULL || capture->active_slot < 0 || encoder == NULL || texture == NULL) return;
  KiwiFramebufferSlot *slot = &capture->slots[capture->active_slot];
  WGPUTexelCopyTextureInfo source = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
  source.texture = texture;
  source.aspect = WGPUTextureAspect_All;
  WGPUTexelCopyBufferInfo destination = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
  destination.buffer = slot->read_buffer;
  destination.layout.bytesPerRow = capture->bytes_per_row;
  destination.layout.rowsPerImage = capture->height;
  WGPUExtent3D extent = {.width = capture->width, .height = capture->height, .depthOrArrayLayers = 1};
  wgpuCommandEncoderCopyTextureToBuffer(encoder, &source, &destination, &extent);
}

void kiwi_framebuffer_capture_submit(KiwiFramebufferCapture *capture) {
  if (capture == NULL || capture->active_slot < 0) return;
  KiwiFramebufferSlot *slot = &capture->slots[capture->active_slot];
  WGPUBufferMapCallbackInfo callback = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
  callback.mode = WGPUCallbackMode_AllowProcessEvents;
  callback.callback = kiwi_framebuffer_map_callback;
  callback.userdata1 = slot->map;
  (void)wgpuBufferMapAsync(slot->read_buffer, WGPUMapMode_Read, 0, capture->byte_size, callback);
  slot->map_requested = 1;
  capture->active_slot = -1;
}

static void kiwi_framebuffer_pixel(const KiwiFramebufferCapture *capture, const uint8_t *pixel,
                                   uint8_t *red, uint8_t *green, uint8_t *blue, uint8_t *alpha) {
  if (capture->format == WGPUTextureFormat_BGRA8Unorm || capture->format == WGPUTextureFormat_BGRA8UnormSrgb) {
    *blue = pixel[0];
    *green = pixel[1];
    *red = pixel[2];
  } else {
    *red = pixel[0];
    *green = pixel[1];
    *blue = pixel[2];
  }
  *alpha = pixel[3];
}

int kiwi_framebuffer_capture_poll(KiwiFramebufferCapture *capture, KiwiFramebufferSample *sample) {
  if (capture == NULL || sample == NULL) return -1;
  for (uint32_t slot_index = 0; slot_index < KIWI_FRAMEBUFFER_SLOT_COUNT; ++slot_index) {
    KiwiFramebufferSlot *slot = &capture->slots[slot_index];
    if (!slot->occupied || !slot->map_requested || slot->map->status == 0) continue;
    if (slot->map->status != WGPUMapAsyncStatus_Success) {
      slot->occupied = 0;
      slot->map_requested = 0;
      slot->map->status = 0;
      return -1;
    }
    const uint8_t *pixels = wgpuBufferGetConstMappedRange(slot->read_buffer, 0, capture->byte_size);
    if (pixels == NULL) {
      snprintf(kiwi_surface_error, sizeof(kiwi_surface_error), "framebuffer capture mapped range was null");
      wgpuBufferUnmap(slot->read_buffer);
      slot->occupied = 0;
      slot->map_requested = 0;
      slot->map->status = 0;
      return -1;
    }
    KiwiFramebufferSample result = {.frame = slot->frame, .checksum = UINT64_C(1469598103934665603)};
    uint32_t modal_candidate = 0;
    uint64_t modal_candidate_weight = 0;
    for (uint32_t row = 0; row < capture->height; ++row) {
      const uint8_t *line = pixels + (uint64_t)row * capture->bytes_per_row;
      for (uint32_t column = 0; column < capture->width; ++column) {
        const uint8_t *pixel = line + (uint64_t)column * 4;
        uint8_t red, green, blue, alpha;
        kiwi_framebuffer_pixel(capture, pixel, &red, &green, &blue, &alpha);
        uint32_t rgb = ((uint32_t)red << 16) | ((uint32_t)green << 8) | (uint32_t)blue;
        if (modal_candidate_weight == 0) {
          modal_candidate = rgb;
          modal_candidate_weight = 1;
        } else if (modal_candidate == rgb) {
          modal_candidate_weight += 1;
        } else {
          modal_candidate_weight -= 1;
        }
        result.checksum ^= red;
        result.checksum *= UINT64_C(1099511628211);
        result.checksum ^= green;
        result.checksum *= UINT64_C(1099511628211);
        result.checksum ^= blue;
        result.checksum *= UINT64_C(1099511628211);
        result.checksum ^= alpha;
        result.checksum *= UINT64_C(1099511628211);
        if (alpha > 0) result.opaque_pixels += 1;
        if (alpha == 255) result.fully_opaque_pixels += 1;
        if (alpha == 0) result.transparent_pixels += 1;
        if (red >= 160 && (int)red >= (int)green + 48 && (int)red >= (int)blue + 48) result.red_dominant_pixels += 1;
        if (blue >= 160 && (int)blue >= (int)red + 48 && (int)blue >= (int)green + 48) result.blue_dominant_pixels += 1;
        if (capture->expected_rgb_enabled
            && abs((int)red - (int)capture->expected_red) <= (int)capture->expected_tolerance
            && abs((int)green - (int)capture->expected_green) <= (int)capture->expected_tolerance
            && abs((int)blue - (int)capture->expected_blue) <= (int)capture->expected_tolerance) {
          result.expected_rgb_pixels += 1;
        }
      }
    }
    result.modal_rgb = modal_candidate;
    for (uint32_t row = 0; row < capture->height; ++row) {
      const uint8_t *line = pixels + (uint64_t)row * capture->bytes_per_row;
      for (uint32_t column = 0; column < capture->width; ++column) {
        uint8_t red, green, blue, alpha;
        kiwi_framebuffer_pixel(capture, line + (uint64_t)column * 4, &red, &green, &blue, &alpha);
        (void)alpha;
        if ((((uint32_t)red << 16) | ((uint32_t)green << 8) | (uint32_t)blue) == modal_candidate) {
          result.modal_rgb_pixels += 1;
        }
      }
    }
    *sample = result;
    wgpuBufferUnmap(slot->read_buffer);
    slot->occupied = 0;
    slot->map_requested = 0;
    slot->map->status = 0;
    return 1;
  }
  return 0;
}

uint32_t kiwi_framebuffer_capture_pending(const KiwiFramebufferCapture *capture) {
  if (capture == NULL) return 0;
  uint32_t pending = 0;
  for (uint32_t index = 0; index < KIWI_FRAMEBUFFER_SLOT_COUNT; ++index) {
    if (capture->slots[index].occupied) pending += 1;
  }
  return pending;
}

uint32_t kiwi_framebuffer_capture_dropped(const KiwiFramebufferCapture *capture) {
  return capture == NULL ? 0 : capture->dropped_frames;
}

WGPUShaderModule kiwi_shader_from_wgsl(WGPUDevice device, const char *source_code) {
  WGPUShaderSourceWGSL source = WGPU_SHADER_SOURCE_WGSL_INIT;
  WGPUShaderModuleDescriptor descriptor = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
  kiwi_surface_error[0] = '\0';
  source.code = (WGPUStringView){.data = source_code, .length = WGPU_STRLEN};
  descriptor.nextInChain = (WGPUChainedStruct *)&source;
  return wgpuDeviceCreateShaderModule(device, &descriptor);
}

/* A fragment shader: wgpu reads GLSL itself. Index checks stay on, but the counter wgpu adds to every loop is left out:
   with it, Metal compiles some nested loops wrongly (docs/adr/0053-glsl-shaders.md). */
WGPUShaderModule kiwi_shader_from_glsl(WGPUDevice device, const char *source_code) {
  WGPUShaderSourceGLSL source = {.chain = {.sType = (WGPUSType)WGPUSType_ShaderSourceGLSL}, .stage = WGPUShaderStage_Fragment};
  WGPUShaderModuleDescriptor descriptor = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
  kiwi_surface_error[0] = '\0';
  source.code = (WGPUStringView){.data = source_code, .length = WGPU_STRLEN};
  descriptor.nextInChain = (WGPUChainedStruct *)&source;
  return wgpuDeviceCreateShaderModuleTrusted(device, &descriptor, WGPUShaderRuntimeChecks_BoundsChecks);
}

/* Waits for the GPU and copies a whole 8-bit texture out, for offscreen checks. Returns 0 on success. */
int kiwi_texture_read(WGPUInstance instance, WGPUDevice device, WGPUQueue queue, WGPUTexture texture,
                      uint32_t width, uint32_t height, uint8_t *pixels, double timeout) {
  const uint32_t bytes_per_row = (width * 4 + 255) & ~255u;
  WGPUBufferDescriptor descriptor = WGPU_BUFFER_DESCRIPTOR_INIT;
  descriptor.size = (uint64_t)bytes_per_row * height;
  descriptor.usage = WGPUBufferUsage_MapRead | WGPUBufferUsage_CopyDst;
  WGPUBuffer buffer = wgpuDeviceCreateBuffer(device, &descriptor);
  if (buffer == NULL) return -1;
  WGPUCommandEncoder encoder = wgpuDeviceCreateCommandEncoder(device, NULL);
  const WGPUTexelCopyTextureInfo source = {.texture = texture, .aspect = WGPUTextureAspect_All};
  const WGPUTexelCopyBufferInfo destination = {.layout = {.bytesPerRow = bytes_per_row, .rowsPerImage = height}, .buffer = buffer};
  const WGPUExtent3D extent = {.width = width, .height = height, .depthOrArrayLayers = 1};
  wgpuCommandEncoderCopyTextureToBuffer(encoder, &source, &destination, &extent);
  WGPUCommandBuffer commands = wgpuCommandEncoderFinish(encoder, NULL);
  wgpuQueueSubmit(queue, 1, &commands);
  wgpuCommandBufferRelease(commands);
  wgpuCommandEncoderRelease(encoder);
  KiwiFramebufferMapState *map = calloc(1, sizeof(*map)); /* freed by the callback if this gives up first */
  WGPUBufferMapCallbackInfo callback = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
  callback.mode = WGPUCallbackMode_AllowProcessEvents;
  callback.callback = kiwi_framebuffer_map_callback;
  callback.userdata1 = map;
  (void)wgpuBufferMapAsync(buffer, WGPUMapMode_Read, 0, descriptor.size, callback);
  const struct timespec delay = {.tv_sec = 0, .tv_nsec = 200000};
  struct timespec start, now;
  clock_gettime(CLOCK_MONOTONIC, &start);
  do {
    wgpuInstanceProcessEvents(instance);
    if (map->status != 0) break;
    nanosleep(&delay, NULL);
    clock_gettime(CLOCK_MONOTONIC, &now);
  } while ((double)(now.tv_sec - start.tv_sec) + (double)(now.tv_nsec - start.tv_nsec) / 1e9 < timeout);
  int result = -1;
  if (map->status == WGPUMapAsyncStatus_Success) {
    const uint8_t *mapped = wgpuBufferGetConstMappedRange(buffer, 0, descriptor.size);
    if (mapped != NULL) {
      for (uint32_t row = 0; row < height; ++row) memcpy(pixels + (size_t)row * width * 4, mapped + (size_t)row * bytes_per_row, (size_t)width * 4);
      result = 0;
    }
    wgpuBufferUnmap(buffer);
  }
  if (map->status == 0) map->detached = 1;
  else free(map);
  wgpuBufferRelease(buffer);
  return result;
}

/* Runs a program with `input` as its standard input and keeps the start of what it prints. Returns its exit
   status, 256 plus the signal that ended it, -1 if it could not start, or -2 if it was stopped at the timeout. */
int kiwi_run_bounded(const char *const *arguments, const char *input, size_t input_size,
                     char *output, size_t output_size, double timeout) {
  int in[2], out[2];
  size_t sent = 0, received = 0;
  if (output_size == 0 || pipe(in) != 0) return -1;
  if (pipe(out) != 0) { close(in[0]); close(in[1]); return -1; }
  const int ends[] = {in[0], in[1], out[0], out[1]};
  for (size_t index = 0; index < 4; ++index) (void)fcntl(ends[index], F_SETFD, FD_CLOEXEC);
  (void)fcntl(in[1], F_SETFL, O_NONBLOCK);
  (void)fcntl(in[1], F_SETNOSIGPIPE, 1);
  (void)fcntl(out[0], F_SETFL, O_NONBLOCK);
  posix_spawn_file_actions_t actions;
  posix_spawnattr_t attributes;
  posix_spawn_file_actions_init(&actions);
  posix_spawnattr_init(&attributes);
  posix_spawn_file_actions_adddup2(&actions, in[0], STDIN_FILENO);
  posix_spawn_file_actions_adddup2(&actions, out[1], STDOUT_FILENO);
  posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
  posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT);
  pid_t child = 0;
  const int failed = posix_spawnp(&child, arguments[0], &actions, &attributes, (char *const *)arguments, environ);
  posix_spawn_file_actions_destroy(&actions);
  posix_spawnattr_destroy(&attributes);
  close(in[0]);
  close(out[1]);
  if (failed != 0) { close(in[1]); close(out[0]); return -1; }
  struct timespec start, now;
  clock_gettime(CLOCK_MONOTONIC, &start);
  int status = 0, ended = 0, input_open = 1;
  while (!ended) {
    if (input_open) {
      const ssize_t count = sent < input_size ? write(in[1], input + sent, input_size - sent) : 0;
      if (count > 0) sent += (size_t)count;
      if (sent == input_size || (count < 0 && errno != EAGAIN && errno != EINTR)) { close(in[1]); input_open = 0; }
    }
    ended = waitpid(child, &status, WNOHANG) == child;
    char piece[1024];
    ssize_t count;
    while ((count = read(out[0], piece, sizeof(piece))) > 0) {
      const size_t room = output_size - 1 - received, kept = (size_t)count < room ? (size_t)count : room;
      memcpy(output + received, piece, kept);
      received += kept;
    }
    clock_gettime(CLOCK_MONOTONIC, &now);
    if (!ended && (double)(now.tv_sec - start.tv_sec) + (double)(now.tv_nsec - start.tv_nsec) / 1e9 >= timeout) {
      kill(child, SIGKILL);
      while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
      ended = 2;
    }
    if (!ended) { struct pollfd wait = {.fd = out[0], .events = POLLIN}; (void)poll(&wait, 1, 2); }
  }
  output[received] = '\0';
  if (input_open) close(in[1]);
  close(out[0]);
  if (ended == 2) return -2;
  return WIFEXITED(status) ? WEXITSTATUS(status) : 256 + WTERMSIG(status);
}

int kiwi_pty_resize(int fd, unsigned short columns, unsigned short rows,
                    unsigned short pixel_width, unsigned short pixel_height) {
  const struct winsize size = {
      .ws_row = rows,
      .ws_col = columns,
      .ws_xpixel = pixel_width,
      .ws_ypixel = pixel_height,
  };
  return ioctl(fd, TIOCSWINSZ, &size);
}

int kiwi_pty_set_nonblocking(int fd) {
  const int flags = fcntl(fd, F_GETFL);
  if (flags < 0) {
    return -1;
  }
  return fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

/* A line read with echo off: how sudo, ssh and `read -s` ask for a password. Editors and shell
   prompts turn line input off as well. On macOS the master side reports the terminal's modes. */
int kiwi_pty_reading_secret(int fd) {
  struct termios modes;
  return tcgetattr(fd, &modes) == 0 && (modes.c_lflag & ICANON) && !(modes.c_lflag & ECHO);
}

/* Line input is off, so a program takes what it is sent at once. */
int kiwi_pty_reading_keys(int fd) {
  struct termios modes;
  return tcgetattr(fd, &modes) == 0 && !(modes.c_lflag & ICANON);
}

typedef struct KiwiPtyReadResult {
  unsigned int calls;
  int eof;
  int error_number;
} KiwiPtyReadResult;

size_t kiwi_pty_read_available(int fd, unsigned char *buffer, size_t capacity, KiwiPtyReadResult *result) {
  size_t used = 0;
  *result = (KiwiPtyReadResult){0};
  while (used < capacity) {
    const ssize_t amount = read(fd, buffer + used, capacity - used);
    if (amount > 0) {
      used += (size_t)amount;
      result->calls++;
    } else if (amount == 0 || errno == EIO) {
      result->eof = 1;
      break;
    } else if (errno != EINTR) {
      if (errno != EAGAIN && errno != EWOULDBLOCK) result->error_number = errno;
      break;
    }
  }
  return used;
}

/* Capacity: what a fast program prints while a frame is processed and drawn.
   Retries: macOS passes 1 KiB at a time, and sleeping in poll between pieces
   halves the speed, so look again this often first, only after a full piece: a short one is typing. */
enum { KIWI_PTY_READER_CAPACITY = 2 * 1024 * 1024, KIWI_PTY_READER_CHUNK = 16 * 1024, KIWI_PTY_READER_RETRIES = 200, KIWI_PTY_PIECE = 1024 };

typedef struct KiwiPtyReader {
  pthread_t thread;
  pthread_mutex_t mutex;
  pthread_cond_t room;
  pthread_cond_t gathered;
  size_t wanted;
  size_t limit; /* read no further ahead: a reply to typing waits behind all of it */
  uint64_t since; /* when the oldest unread byte came, or the last take left some */
  int master;
  int ready[2];
  int stop[2];
  int stopping;
  int eof;
  int error_number;
  size_t head;
  size_t length;
  unsigned char bytes[KIWI_PTY_READER_CAPACITY];
} KiwiPtyReader;

static int kiwi_pty_reader_pipe(int fds[2]) {
  if (pipe(fds) != 0) return 0;
  for (int i = 0; i < 2; ++i) {
    if (fcntl(fds[i], F_SETFD, FD_CLOEXEC) < 0 || kiwi_pty_set_nonblocking(fds[i]) < 0) {
      const int error = errno;
      close(fds[0]);
      close(fds[1]);
      errno = error;
      return 0;
    }
  }
  return 1;
}

static void kiwi_pty_reader_notify(int fd) {
  const unsigned char byte = 1;
  while (write(fd, &byte, 1) < 0 && errno == EINTR) {}
}

static size_t kiwi_pty_read_burst(int fd, unsigned char *buffer, size_t capacity, KiwiPtyReadResult *result) {
  size_t used = 0;
  for (int retries = 0; used < capacity && retries < KIWI_PTY_READER_RETRIES; ++retries) {
    const size_t amount = kiwi_pty_read_available(fd, buffer + used, capacity - used, result);
    if (amount) retries = 0;
    used += amount;
    if (result->eof || result->error_number || used < KIWI_PTY_PIECE) break;
  }
  return used;
}

static void *kiwi_pty_reader_worker(void *argument) {
  KiwiPtyReader *reader = argument;
  struct pollfd fds[] = { { .fd = reader->stop[0], .events = POLLIN },
                         { .fd = reader->master, .events = POLLIN } };
  for (;;) {
    int ready;
    do { ready = poll(fds, 2, -1); } while (ready < 0 && errno == EINTR);
    const int poll_error = ready < 0 ? errno : 0;
    pthread_mutex_lock(&reader->mutex);
    while (!reader->stopping && reader->length >= reader->limit)
      pthread_cond_wait(&reader->room, &reader->mutex);
    if (reader->stopping || (ready > 0 && fds[0].revents)) {
      pthread_mutex_unlock(&reader->mutex);
      return NULL;
    }
    if (reader->length == 0) reader->head = 0; /* touch no more memory than needed */
    const size_t tail = (reader->head + reader->length) % KIWI_PTY_READER_CAPACITY;
    size_t span = KIWI_PTY_READER_CAPACITY - tail;
    const size_t free_bytes = reader->limit - reader->length;
    if (span > free_bytes) span = free_bytes;
    if (span > KIWI_PTY_READER_CHUNK) span = KIWI_PTY_READER_CHUNK;
    KiwiPtyReadResult result = { .error_number = poll_error };
    size_t received = 0;
    if (!poll_error) {
      /* Only this thread fills the free part, so take can go on meanwhile. */
      pthread_mutex_unlock(&reader->mutex);
      received = kiwi_pty_read_burst(reader->master, reader->bytes + tail, span, &result);
      pthread_mutex_lock(&reader->mutex);
    }
    const int was_empty = reader->length == 0;
    reader->length += received;
    if (was_empty && received) reader->since = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    reader->eof = result.eof;
    reader->error_number = result.error_number;
    const int finished = reader->eof || reader->error_number;
    if (was_empty && (reader->length || finished)) kiwi_pty_reader_notify(reader->ready[1]);
    if (reader->wanted && (reader->length >= reader->wanted || finished)) pthread_cond_signal(&reader->gathered);
    pthread_mutex_unlock(&reader->mutex);
    if (finished) return NULL;
  }
}

KiwiPtyReader *kiwi_pty_reader_new(int master, int *ready_fd) {
  KiwiPtyReader *reader = calloc(1, sizeof(*reader));
  if (reader == NULL) return NULL;
  reader->master = master;
  reader->limit = KIWI_PTY_READER_CHUNK;
  int error = pthread_mutex_init(&reader->mutex, NULL);
  if (error) goto free_reader;
  error = pthread_cond_init(&reader->room, NULL);
  if (error) goto destroy_mutex;
  error = pthread_cond_init(&reader->gathered, NULL);
  if (error) goto destroy_room_only;
  if (!kiwi_pty_reader_pipe(reader->ready)) { error = errno; goto destroy_room; }
  if (!kiwi_pty_reader_pipe(reader->stop)) { error = errno; goto close_ready; }
  error = pthread_create(&reader->thread, NULL, kiwi_pty_reader_worker, reader);
  if (!error) {
    *ready_fd = reader->ready[0];
    return reader;
  }
  close(reader->stop[0]);
  close(reader->stop[1]);
close_ready:
  close(reader->ready[0]);
  close(reader->ready[1]);
destroy_room:
  pthread_cond_destroy(&reader->gathered);
destroy_room_only:
  pthread_cond_destroy(&reader->room);
destroy_mutex:
  pthread_mutex_destroy(&reader->mutex);
free_reader:
  free(reader);
  errno = error;
  return NULL;
}

void kiwi_pty_reader_limit(KiwiPtyReader *reader, size_t limit) {
  if (limit < KIWI_PTY_READER_CHUNK) limit = KIWI_PTY_READER_CHUNK;
  if (limit > KIWI_PTY_READER_CAPACITY) limit = KIWI_PTY_READER_CAPACITY;
  pthread_mutex_lock(&reader->mutex);
  reader->limit = limit;
  pthread_cond_signal(&reader->room);
  pthread_mutex_unlock(&reader->mutex);
}

/* Bytes not taken yet, and for how long they have been waiting. For traces. */
size_t kiwi_pty_reader_backlog(KiwiPtyReader *reader, double *waited_ms) {
  pthread_mutex_lock(&reader->mutex);
  const size_t length = reader->length;
  *waited_ms = length ? (double)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - reader->since) / 1e6 : 0;
  pthread_mutex_unlock(&reader->mutex);
  return length;
}

/* Wait until `target` bytes are there, but not past `timeout_us`, nor once a
   program has printed nothing for `quiet_us`. */
void kiwi_pty_reader_gather(KiwiPtyReader *reader, size_t target, unsigned int timeout_us, unsigned int quiet_us) {
  const uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)timeout_us * 1000;
  pthread_mutex_lock(&reader->mutex);
  if (target > reader->limit) target = reader->limit;
  reader->wanted = target;
  while (reader->length < target && !reader->eof && !reader->error_number) {
    const uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (now >= end) break;
    const uint64_t left = end - now, quiet = (uint64_t)quiet_us * 1000;
    const struct timespec slice = { .tv_nsec = (long)(left < quiet ? left : quiet) };
    const size_t before = reader->length;
    if (pthread_cond_timedwait_relative_np(&reader->gathered, &reader->mutex, &slice) == ETIMEDOUT && reader->length == before) break;
  }
  reader->wanted = 0;
  pthread_mutex_unlock(&reader->mutex);
}

size_t kiwi_pty_reader_take(KiwiPtyReader *reader, unsigned char *buffer, size_t capacity, KiwiPtyReadResult *result) {
  pthread_mutex_lock(&reader->mutex);
  const size_t count = reader->length < capacity ? reader->length : capacity;
  const size_t span = KIWI_PTY_READER_CAPACITY - reader->head;
  const size_t first = count < span ? count : span;
  memcpy(buffer, reader->bytes + reader->head, first);
  memcpy(buffer + first, reader->bytes, count - first);
  reader->head = (reader->head + count) % KIWI_PTY_READER_CAPACITY;
  reader->length -= count;
  if (count) reader->since = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  *result = (KiwiPtyReadResult){ .calls = count > 0 };
  if (reader->length == 0) {
    unsigned char byte;
    while (read(reader->ready[0], &byte, 1) < 0 && errno == EINTR) {}
    result->eof = reader->eof;
    // Deliver queued bytes first. Surface a hard error on the next read.
    if (count == 0) result->error_number = reader->error_number;
    else if (reader->error_number) kiwi_pty_reader_notify(reader->ready[1]);
  }
  if (count) pthread_cond_signal(&reader->room);
  pthread_mutex_unlock(&reader->mutex);
  return count;
}

void kiwi_pty_reader_destroy(KiwiPtyReader *reader) {
  pthread_mutex_lock(&reader->mutex);
  reader->stopping = 1;
  pthread_cond_signal(&reader->room);
  pthread_mutex_unlock(&reader->mutex);
  kiwi_pty_reader_notify(reader->stop[1]);
  pthread_join(reader->thread, NULL);
  close(reader->stop[0]);
  close(reader->stop[1]);
  close(reader->ready[0]);
  close(reader->ready[1]);
  pthread_cond_destroy(&reader->gathered);
  pthread_cond_destroy(&reader->room);
  pthread_mutex_destroy(&reader->mutex);
  free(reader);
}

static const char *kiwi_environment_value(char *const envp[], const char *name) {
  const size_t name_length = strlen(name);
  for (size_t index = 0; envp != NULL && envp[index] != NULL; ++index) {
    if (strncmp(envp[index], name, name_length) == 0 && envp[index][name_length] == '=') {
      return envp[index] + name_length + 1;
    }
  }
  return NULL;
}

int kiwi_execvpe(const char *file, char *const argv[], char *const envp[]) {
  if (file == NULL || file[0] == '\0') {
    errno = ENOENT;
    return -1;
  }
  if (strchr(file, '/') != NULL) return execve(file, argv, envp);

  const char *path = kiwi_environment_value(envp, "PATH");
  if (path == NULL || path[0] == '\0') path = "/usr/bin:/bin";
  int saved_error = ENOENT;
  const char *segment = path;
  while (true) {
    const char *separator = strchr(segment, ':');
    const size_t directory_length = separator == NULL ? strlen(segment) : (size_t)(separator - segment);
    const size_t file_length = strlen(file);
    if (directory_length <= SIZE_MAX - file_length - 2) {
      char *candidate = malloc(directory_length + file_length + 2);
      if (candidate == NULL) {
        errno = ENOMEM;
        return -1;
      }
      if (directory_length == 0) {
        memcpy(candidate, file, file_length + 1);
      } else {
        memcpy(candidate, segment, directory_length);
        candidate[directory_length] = '/';
        memcpy(candidate + directory_length + 1, file, file_length + 1);
      }
      (void)execve(candidate, argv, envp);
      if (errno != ENOENT && errno != ENOTDIR) saved_error = errno;
      free(candidate);
    }
    if (separator == NULL) break;
    segment = separator + 1;
  }
  errno = saved_error;
  return -1;
}

static int kiwi_open_detached(const char *application, const char *option, const char *argument) {
  if (application == NULL || application[0] == '\0' || argument == NULL || argument[0] == '\0') {
    errno = EINVAL;
    return -1;
  }
  pid_t child = fork();
  if (child < 0) return -1;
  if (child == 0) {
    pid_t detached = fork();
    if (detached < 0) _exit(127);
    if (detached > 0) _exit(0);
    int null_fd = open("/dev/null", O_RDWR);
    if (null_fd >= 0) {
      (void)dup2(null_fd, STDIN_FILENO);
      (void)dup2(null_fd, STDOUT_FILENO);
      (void)dup2(null_fd, STDERR_FILENO);
      if (null_fd > STDERR_FILENO) (void)close(null_fd);
    }
    if (option == NULL) execlp(application, application, argument, (char *)NULL);
    else execlp(application, application, option, argument, (char *)NULL);
    _exit(127);
  }
  int status;
  do {
    if (waitpid(child, &status, 0) == child) {
      if (WIFEXITED(status) && WEXITSTATUS(status) == 0) return 0;
      errno = EIO;
      return -1;
    }
  } while (errno == EINTR);
  return -1;
}

int kiwi_open_uri(const char *uri) {
  if (uri == NULL || uri[0] == '\0') {
    errno = EINVAL;
    return -1;
  }
  return kiwi_open_detached("open", NULL, uri);
}

int kiwi_open_text_file(const char *path) {
  if (path == NULL || path[0] == '\0') {
    errno = EINVAL;
    return -1;
  }
  return kiwi_open_detached("open", "-t", path);
}
