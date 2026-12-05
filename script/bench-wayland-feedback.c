/* Benchmark-only Wayland feedback on GLFW's surface, independent of Vulkan swapchains. */
#define GLFW_INCLUDE_NONE
#define GLFW_EXPOSE_NATIVE_WAYLAND
#include <GLFW/glfw3.h>
#include <GLFW/glfw3native.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "presentation-client.h"

enum { max_outputs = 16, max_frames = 1024 };

struct frame {
    uint64_t nanoseconds, sequence;
    uint32_t refresh_ns, flags;
};

struct output {
    struct wl_output *handle;
    const char *wanted;
    bool matches;
};

struct trace;
struct pending {
    struct wp_presentation_feedback *handle;
    struct trace *owner;
    bool matches;
};

struct trace {
    struct wl_display *display;
    struct wl_surface *surface;
    struct wl_event_queue *queue;
    struct wl_registry *registry;
    struct wp_presentation *presentation;
    struct output outputs[max_outputs];
    struct pending pending[max_frames];
    struct frame frames[max_frames];
    const char *wanted;
    int clock_id;
    size_t output_count, count;
};

static void output_name(void *data, struct wl_output *output, const char *name) {
    (void)output;
    struct output *entry = data;
    entry->matches = strcmp(entry->wanted, name) == 0;
}

static void output_geometry(void *data, struct wl_output *output, int32_t x, int32_t y,
                            int32_t width, int32_t height, int32_t subpixel, const char *make,
                            const char *model, int32_t transform) {
    (void)data; (void)output; (void)x; (void)y; (void)width; (void)height;
    (void)subpixel; (void)make; (void)model; (void)transform;
}

static void output_mode(void *data, struct wl_output *output, uint32_t flags,
                        int32_t width, int32_t height, int32_t refresh) {
    (void)data; (void)output; (void)flags; (void)width; (void)height; (void)refresh;
}

static void output_done(void *data, struct wl_output *output) { (void)data; (void)output; }
static void output_scale(void *data, struct wl_output *output, int32_t scale) {
    (void)data; (void)output; (void)scale;
}

static void output_description(void *data, struct wl_output *output, const char *description) {
    (void)data; (void)output; (void)description;
}

static const struct wl_output_listener output_listener = {
    .geometry = output_geometry, .mode = output_mode, .done = output_done,
    .scale = output_scale, .name = output_name, .description = output_description,
};

static void presentation_clock(void *data, struct wp_presentation *presentation, uint32_t clock_id) {
    (void)presentation;
    struct trace *trace = data;
    trace->clock_id = (int)clock_id;
}

static const struct wp_presentation_listener presentation_listener = { .clock_id = presentation_clock };

static void registry_global(void *data, struct wl_registry *registry, uint32_t name,
                            const char *interface, uint32_t version) {
    struct trace *trace = data;
    if (!trace->presentation && strcmp(interface, wp_presentation_interface.name) == 0) {
        trace->presentation = wl_registry_bind(registry, name, &wp_presentation_interface, version < 2 ? version : 2);
        if (trace->presentation)
            wp_presentation_add_listener(trace->presentation, &presentation_listener, trace);
    } else if (version >= 4 && trace->output_count < max_outputs && strcmp(interface, wl_output_interface.name) == 0) {
        struct wl_output *handle = wl_registry_bind(registry, name, &wl_output_interface, 4);
        if (!handle) return;
        struct output *output = &trace->outputs[trace->output_count++];
        output->wanted = trace->wanted;
        output->handle = handle;
        wl_output_add_listener(handle, &output_listener, output);
    }
}

static void registry_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data; (void)registry; (void)name;
}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global, .global_remove = registry_remove,
};

static void sync_output(void *data, struct wp_presentation_feedback *feedback, struct wl_output *output) {
    (void)feedback;
    struct pending *sample = data;
    for (size_t i = 0; i < sample->owner->output_count; i++) {
        const struct output *entry = &sample->owner->outputs[i];
        if (entry->handle == output && entry->matches)
            sample->matches = true;
    }
}

static void discarded(void *data, struct wp_presentation_feedback *feedback) {
    struct pending *sample = data;
    wp_presentation_feedback_destroy(feedback);
    sample->handle = NULL;
}

static void presented(void *data, struct wp_presentation_feedback *feedback, uint32_t sec_hi,
                      uint32_t sec_lo, uint32_t nsec, uint32_t refresh,
                      uint32_t seq_hi, uint32_t seq_lo, uint32_t flags) {
    struct pending *sample = data;
    struct trace *trace = sample->owner;
    if (sample->matches && trace->count < max_frames) {
        struct frame *frame = &trace->frames[trace->count++];
        frame->nanoseconds = (((uint64_t)sec_hi << 32) | sec_lo) * 1000000000 + nsec;
        frame->sequence = ((uint64_t)seq_hi << 32) | seq_lo;
        frame->refresh_ns = refresh;
        frame->flags = flags;
    }
    discarded(data, feedback);
}

static const struct wp_presentation_feedback_listener feedback_listener = {
    .sync_output = sync_output, .presented = presented, .discarded = discarded,
};

void kiwi_trace_destroy(struct trace *trace) {
    for (size_t i = 0; i < max_frames; i++) {
        if (trace->pending[i].handle) wp_presentation_feedback_destroy(trace->pending[i].handle);
    }
    for (size_t i = 0; i < trace->output_count; i++) wl_output_release(trace->outputs[i].handle);
    if (trace->presentation) wp_presentation_destroy(trace->presentation);
    if (trace->registry) wl_registry_destroy(trace->registry);
    if (trace->queue) wl_event_queue_destroy(trace->queue);
    free(trace);
}

struct trace *kiwi_trace_create(GLFWwindow *window, const char *output_name) {
    if (glfwGetPlatform() != GLFW_PLATFORM_WAYLAND) return NULL;
    struct wl_display *display = glfwGetWaylandDisplay();
    struct wl_surface *surface = glfwGetWaylandWindow(window);
    if (!display || !surface) return NULL;
    struct trace *trace = calloc(1, sizeof(*trace));
    if (!trace) return NULL;
    trace->display = display;
    trace->surface = surface;
    trace->wanted = output_name;
    trace->clock_id = -1;
    trace->queue = wl_display_create_queue(trace->display);
    trace->registry = wl_display_get_registry(trace->display);
    if (trace->queue && trace->registry) {
        wl_proxy_set_queue((struct wl_proxy *)trace->registry, trace->queue);
        wl_registry_add_listener(trace->registry, &registry_listener, trace);
        if (wl_display_roundtrip_queue(trace->display, trace->queue) >= 0 &&
            wl_display_roundtrip_queue(trace->display, trace->queue) >= 0 &&
            trace->clock_id == CLOCK_MONOTONIC) {
            for (size_t i = 0; i < trace->output_count; i++) {
                if (trace->outputs[i].matches) return trace;
            }
        }
    }
    kiwi_trace_destroy(trace);
    return NULL;
}

int kiwi_trace_request(struct trace *trace) {
    if (wl_display_dispatch_queue_pending(trace->display, trace->queue) < 0) return 0;
    for (size_t i = 0; i < max_frames; i++) {
        struct pending *sample = &trace->pending[i];
        if (!sample->handle) {
            sample->owner = trace;
            sample->matches = false;
            sample->handle = wp_presentation_feedback(trace->presentation, trace->surface);
            if (!sample->handle) return 0;
            wp_presentation_feedback_add_listener(sample->handle, &feedback_listener, sample);
            return 1;
        }
    }
    return 0;
}

size_t kiwi_trace_frames(struct trace *trace, const struct frame **frames) {
    wl_display_dispatch_queue_pending(trace->display, trace->queue);
    *frames = trace->frames;
    return trace->count;
}
