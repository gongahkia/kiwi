#include <gtk/gtk.h>
#include <adwaita.h>
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/wayland/gdkwayland.h>
#include <viewporter-client-protocol.h>
#include <fractional-scale-v1-client-protocol.h>
#endif
#ifdef GDK_WINDOWING_X11
#include <gdk/x11/gdkx.h>
#endif
#include <webgpu/webgpu.h>
#include "gtk_gl_renderer.h"
#include "gtk_command_tools.h"
#include "gtk_workspace_tabs.h"
#include "kiwi_render_model.h"
#include "pty_watch.h"
#include "gtk_primary.h"

static gboolean kiwi_gtk_pty_ready_source(gpointer userdata) {
  (void)userdata;
  return G_SOURCE_REMOVE;
}

static void kiwi_gtk_pty_ready(void *userdata) {
  (void)userdata;
  /* A queued source survives readiness arriving just before the host waits. */
  g_idle_add_full(G_PRIORITY_DEFAULT, kiwi_gtk_pty_ready_source, NULL, NULL);
}

KiwiPtyWatch *kiwi_gtk_host_create_pty_watch(void) {
  return kiwi_pty_watch_create(kiwi_gtk_pty_ready, NULL);
}

#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef struct KiwiGtkHost KiwiGtkHost;
typedef struct KiwiGtkTerminalPresentation KiwiGtkTerminalPresentation;
typedef int (*KiwiGtkNativeTabCloseCallback)(void *userdata,
                                              KiwiGtkTerminalPresentation *presentation);

/* A GtkGLArea is a terminal presentation, not a property of the toplevel
 * window. Keeping this state independent is the ownership boundary needed for
 * a future native tab page to carry its own terminal, input, and renderer. */
typedef struct KiwiGtkGlPresentation {
  GtkGLArea *area;
  KiwiGtkGlRenderer *renderer;
  uint64_t context_generation;
  uint64_t rendered_frames;
  int realized;
} KiwiGtkGlPresentation;

enum {
  KIWI_GTK_HOST_ABI_VERSION = 16,
};

typedef struct KiwiGtkKeyEvent {
  uint32_t struct_size;
  uint32_t keyval;
  uint32_t unicode_key;
  uint32_t keycode;
  uint32_t modifiers;
  uint32_t layout_key;
  uint32_t shifted_key;
  uint32_t base_key;
  int action;
} KiwiGtkKeyEvent;

typedef uint32_t (*KiwiGtkKeyCallback)(void *userdata, const KiwiGtkKeyEvent *event);
typedef void (*KiwiGtkTextCallback)(void *userdata, const char *text, size_t text_bytes);
typedef void (*KiwiGtkPreeditCallback)(void *userdata, const char *text, size_t text_bytes,
                                       uint32_t cursor_begin, uint32_t cursor_end);
typedef void (*KiwiGtkPointerCallback)(void *userdata, int kind, double x, double y, double dx, double dy, uint32_t button, int action, uint32_t modifiers);
typedef void (*KiwiGtkFocusCallback)(void *userdata, int focused);
typedef void (*KiwiGtkResizeCallback)(void *userdata, int width, int height, double scale);
typedef void (*KiwiGtkProductActionCallback)(void *userdata, uint32_t action);
typedef void (*KiwiGtkOutputActionCallback)(uint32_t action, const char *query);
typedef uint32_t (*KiwiGtkPaneDragCallback)(int phase, uint32_t source, uint32_t pane, double x, double y);
enum KiwiGtkPaneDragPhase {
  KIWI_GTK_PANE_PREPARE, KIWI_GTK_PANE_MOTION, KIWI_GTK_PANE_LEAVE, KIWI_GTK_PANE_DROP
};

typedef struct KiwiGtkCommandPaletteEntry {
  uint32_t action;
  const char *title;
  const char *description;
  const char *shortcut;
} KiwiGtkCommandPaletteEntry;

typedef struct KiwiGtkCommandPalette KiwiGtkCommandPalette;

typedef struct {
  GtkPopover *popover;
  GtkWidget *header;
  GtkWidget *close_find;
  GtkLabel *command;
  GtkLabel *status;
  GtkEntry *entry;
  GtkToggleButton *filter;
  KiwiGtkOutputActionCallback action;
  int anchor_y;
  int height;
  gboolean scrollback;
  gboolean updating;
  gboolean preedit;
} KiwiGtkOutputBar;

typedef struct KiwiGtkChromeItem {
  int kind, id, x, y, width, height;
  double value, upper, page;
  const char *label;
} KiwiGtkChromeItem;

typedef int (*KiwiGtkChromeAction)(int kind, int id, int action, double x, double y);

typedef struct KiwiGtkChromeControl {
  GtkPopover *popover;
  GtkWidget *widget;
  GtkAdjustment *adjustment;
  KiwiGtkChromeAction callback;
  GdkRectangle position;
  int kind, id;
  gboolean updating, seen;
  double drag_x, drag_y;
} KiwiGtkChromeControl;

typedef struct KiwiGtkCallbacks {
  KiwiGtkFocusCallback focus;
  KiwiGtkKeyCallback key;
  KiwiGtkPointerCallback pointer;
  KiwiGtkResizeCallback resize;
  KiwiGtkTextCallback text;
  KiwiGtkPreeditCallback preedit;
  void *userdata;
} KiwiGtkCallbacks;

typedef struct _KiwiGtkTerminal {
  GtkWidget parent_instance;
  char *text;
  guint character_count;
  guint caret_offset;
  guint selection_start;
  guint selection_end;
} KiwiGtkTerminal;

typedef struct _KiwiGtkTerminalClass {
  GtkWidgetClass parent_class;
} KiwiGtkTerminalClass;

#define KIWI_TYPE_GTK_TERMINAL (kiwi_gtk_terminal_get_type())
#define KIWI_GTK_TERMINAL(value) ((KiwiGtkTerminal *)(value))

static GType kiwi_gtk_terminal_get_type(void);

struct KiwiGtkHost {
  GtkApplication *application;
  GtkWidget *window;
  GdkSurface *surface;
  char notification_id[64];
  KiwiGtkTerminalPresentation *primary_presentation;
  GtkWidget *tab_root;
  AdwTabView *tab_view;
  AdwTabBar *tab_bar;
  GPtrArray *presentations;
  GPtrArray *retired_presentations;
  KiwiGtkNativeTabCloseCallback native_tab_close;
  void *native_tab_close_userdata;
  KiwiGtkTerminalPresentation *native_tab_close_request;
  KiwiGtkTerminalPresentation *native_tab_programmatic_close;
  KiwiGtkProductActionCallback product_action;
  void *product_action_userdata;
  KiwiGtkCommandPalette *command_palette;
  KiwiGtkCommandTools *command_tools;
  KiwiGtkPaneDragCallback pane_drag;
  uint32_t drag_window;
  uint32_t drag_pane;
  GtkDragSource *pane_drag_source;
#ifdef GDK_WINDOWING_WAYLAND
  struct wl_surface *presentation_surface;
  struct wl_subsurface *presentation_subsurface;
  struct wp_viewport *presentation_viewport;
  struct wp_fractional_scale_v1 *presentation_fractional_scale;
  double presentation_scale;
#endif
  int should_close;
};

/* A presentation owns exactly one accessible terminal node, IM context, input
 * controller set, and GtkGL renderer. The toplevel host owns only shared
 * window policy and will later compose one or more presentations as tab pages. */
struct KiwiGtkTerminalPresentation {
  KiwiGtkHost *host;
  GtkWidget *content;
  GtkProgressBar *progress;
  KiwiGtkOutputBar output_bar;
  KiwiGtkWorkspaceTabs *workspace_tabs;
  GtkPositionType workspace_tab_edge;
  int workspace_tab_extent;
  GtkPopover *clipboard_toast;
  GtkRevealer *clipboard_revealer;
  GtkLabel *clipboard_label;
  guint clipboard_timeout;
  GHashTable *chrome;
  guint progress_pulse_source;
  KiwiGtkTerminal *terminal;
  KiwiGtkCallbacks callbacks;
  GtkIMContext *im_context;
  GdkRectangle im_caret;
  gboolean filtering_key;
  gboolean preedit_active;
  GString *filtered_commit;
  GHashTable *reported_keys;
  GQueue key_events;
  gboolean processing_keys;
  gboolean focus_when_mapped;
  double pointer_x, pointer_y;
  gboolean pointer_located;
  KiwiGtkGlPresentation *gl_presentation;
  AdwTabPage *tab_page;
};

static double kiwi_gtk_host_render_scale(const KiwiGtkHost *host) {
  if (host == NULL) return 1.0;
#ifdef GDK_WINDOWING_WAYLAND
  /* the WGPU child can change scale while GTK's parent stays unchanged. */
  if (host->presentation_scale > 0.0) return host->presentation_scale;
#endif
  return host->surface == NULL ? 1.0 : gdk_surface_get_scale(host->surface);
}

typedef struct KiwiGtkClipboardRead {
  GCancellable *cancellable;
  GError *error;
  GMainLoop *loop;
  char *text;
  guint timeout_id;
} KiwiGtkClipboardRead;

static char kiwi_gtk_error[1024];
static GtkApplication *kiwi_gtk_application;
static guint64 kiwi_gtk_next_notification_id;

enum {
  KIWI_GTK_PRODUCT_ACTION_NEW_TAB = 1,
  KIWI_GTK_PRODUCT_ACTION_NEW_WINDOW = 2,
  KIWI_GTK_PRODUCT_ACTION_NEXT_TAB = 3,
  KIWI_GTK_PRODUCT_ACTION_CLOSE_PANE = 4,
  KIWI_GTK_PRODUCT_ACTION_SPLIT_RIGHT = 5,
  KIWI_GTK_PRODUCT_ACTION_SPLIT_DOWN = 6,
  KIWI_GTK_PRODUCT_ACTION_RELOAD_CONFIGURATION = 7,
  KIWI_GTK_PRODUCT_ACTION_MOVE_SESSION_NEW_WINDOW = 8,
  KIWI_GTK_PRODUCT_ACTION_MOVE_SESSION_SELECT_WINDOW = 9,
  KIWI_GTK_PRODUCT_ACTION_DUPLICATE_SESSION_NEW_WINDOW = 10,
  KIWI_GTK_PRODUCT_ACTION_DUPLICATE_SESSION_SELECT_WINDOW = 11,
  KIWI_GTK_PRODUCT_ACTION_COMMAND_PALETTE = 12,
  KIWI_GTK_PRODUCT_ACTION_OPEN_CONFIGURATION = 13,
  KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 = 14,
  KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_15 = 28,
};

enum {
  KIWI_GTK_ACCESSIBILITY_MAXIMUM_BYTES = 64 * 1024,
  KIWI_GTK_NOTIFICATION_BODY_MAXIMUM_BYTES = 1024,
  KIWI_GTK_NOTIFICATION_TITLE_MAXIMUM_BYTES = 128,
  KIWI_GTK_TEXT_INPUT_MAXIMUM_BYTES = 1024,
};

static int kiwi_gtk_pointer_shape_supported(const char *shape) {
  static const char *const shapes[] = {
      "auto", "cell", "col-resize", "crosshair", "default", "e-resize",
      "ew-resize", "move", "n-resize", "ne-resize", "nesw-resize", "no-drop",
      "not-allowed", "ns-resize", "nw-resize", "nwse-resize", "pointer",
      "row-resize", "s-resize", "se-resize", "sw-resize", "text", "vertical-text",
      "w-resize",
  };
  if (shape == NULL || !g_utf8_validate(shape, -1, NULL) || strlen(shape) > 32) return 0;
  for (size_t index = 0; index < G_N_ELEMENTS(shapes); index += 1) {
    if (g_str_equal(shape, shapes[index])) return 1;
  }
  return 0;
}

static void kiwi_gtk_set_error(const char *message);
static void kiwi_gtk_terminal_accessible_text_init(GtkAccessibleTextInterface *interface);

typedef struct KiwiGtkProductAction {
  uint32_t identifier;
  const char *name;
} KiwiGtkProductAction;

static const KiwiGtkProductAction kiwi_gtk_product_actions[] = {
  { KIWI_GTK_PRODUCT_ACTION_NEW_TAB, "new-tab" },
  { KIWI_GTK_PRODUCT_ACTION_NEW_WINDOW, "new-window" },
  { KIWI_GTK_PRODUCT_ACTION_NEXT_TAB, "next-tab" },
  { KIWI_GTK_PRODUCT_ACTION_CLOSE_PANE, "close-pane" },
  { KIWI_GTK_PRODUCT_ACTION_SPLIT_RIGHT, "split-right" },
  { KIWI_GTK_PRODUCT_ACTION_SPLIT_DOWN, "split-down" },
  { KIWI_GTK_PRODUCT_ACTION_RELOAD_CONFIGURATION, "reload-config" },
  { KIWI_GTK_PRODUCT_ACTION_MOVE_SESSION_NEW_WINDOW, "move-session-new-window" },
  { KIWI_GTK_PRODUCT_ACTION_MOVE_SESSION_SELECT_WINDOW, "move-session-select-window" },
  { KIWI_GTK_PRODUCT_ACTION_DUPLICATE_SESSION_NEW_WINDOW, "duplicate-session-new-window" },
  { KIWI_GTK_PRODUCT_ACTION_DUPLICATE_SESSION_SELECT_WINDOW, "duplicate-session-select-window" },
  { KIWI_GTK_PRODUCT_ACTION_COMMAND_PALETTE, "command-palette" },
  { KIWI_GTK_PRODUCT_ACTION_OPEN_CONFIGURATION, "open-configuration" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 0, "session-target-1" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 1, "session-target-2" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 2, "session-target-3" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 3, "session-target-4" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 4, "session-target-5" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 5, "session-target-6" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 6, "session-target-7" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 7, "session-target-8" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 8, "session-target-9" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 9, "session-target-10" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 10, "session-target-11" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 11, "session-target-12" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 12, "session-target-13" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 + 13, "session-target-14" },
  { KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_15, "session-target-15" },
#define KIWI_INTERACTION_ACTION(id, name, slug) { id, slug },
#include "interaction_actions.def"
#undef KIWI_INTERACTION_ACTION
};

static const KiwiGtkProductAction *kiwi_gtk_product_action(uint32_t identifier) {
  for (size_t index = 0; index < G_N_ELEMENTS(kiwi_gtk_product_actions); index += 1) {
    if (kiwi_gtk_product_actions[index].identifier == identifier) return &kiwi_gtk_product_actions[index];
  }
  return NULL;
}

static const KiwiGtkProductAction *kiwi_gtk_product_action_named(const char *name) {
  if (name == NULL) return NULL;
  for (size_t index = 0; index < G_N_ELEMENTS(kiwi_gtk_product_actions); index += 1) {
    if (g_strcmp0(kiwi_gtk_product_actions[index].name, name) == 0) return &kiwi_gtk_product_actions[index];
  }
  return NULL;
}

G_DEFINE_TYPE_WITH_CODE(KiwiGtkTerminal, kiwi_gtk_terminal, GTK_TYPE_WIDGET,
                        G_IMPLEMENT_INTERFACE(GTK_TYPE_ACCESSIBLE_TEXT,
                                              kiwi_gtk_terminal_accessible_text_init))

static const char *kiwi_gtk_terminal_offset_pointer(const KiwiGtkTerminal *terminal,
                                                     guint offset) {
  return g_utf8_offset_to_pointer(terminal->text,
                                  MIN(offset, terminal->character_count));
}

static guint kiwi_gtk_terminal_pointer_offset(const KiwiGtkTerminal *terminal,
                                              const char *pointer) {
  return (guint)g_utf8_pointer_to_offset(terminal->text, pointer);
}

static GBytes *kiwi_gtk_terminal_contents(GtkAccessibleText *accessible,
                                          unsigned int start, unsigned int end) {
  KiwiGtkTerminal *terminal = KIWI_GTK_TERMINAL(accessible);
  guint first = MIN(start, terminal->character_count);
  guint last = end == G_MAXUINT ? terminal->character_count
                                : MIN(end, terminal->character_count);
  if (last < first) last = first;
  const char *first_pointer = kiwi_gtk_terminal_offset_pointer(terminal, first);
  const char *last_pointer = kiwi_gtk_terminal_offset_pointer(terminal, last);
  return g_bytes_new(first_pointer, (gsize)(last_pointer - first_pointer));
}

static gboolean kiwi_gtk_terminal_word_character(gunichar character) {
  return g_unichar_isalnum(character) || g_unichar_ismark(character) || character == '_';
}

static GBytes *kiwi_gtk_terminal_contents_at(GtkAccessibleText *accessible,
                                             unsigned int offset,
                                             GtkAccessibleTextGranularity granularity,
                                             unsigned int *start, unsigned int *end) {
  KiwiGtkTerminal *terminal = KIWI_GTK_TERMINAL(accessible);
  guint clamped_offset = MIN(offset, terminal->character_count);
  const char *first = kiwi_gtk_terminal_offset_pointer(terminal, clamped_offset);
  const char *last = first;
  const char *text_end = kiwi_gtk_terminal_offset_pointer(terminal,
                                                           terminal->character_count);

  if (first < text_end) last = g_utf8_next_char(first);
  if (granularity == GTK_ACCESSIBLE_TEXT_GRANULARITY_LINE ||
      granularity == GTK_ACCESSIBLE_TEXT_GRANULARITY_PARAGRAPH) {
    while (first > terminal->text) {
      const char *previous = g_utf8_find_prev_char(terminal->text, first);
      if (previous == NULL || *previous == '\n') break;
      first = previous;
    }
    last = first;
    while (last < text_end && *last != '\n') last = g_utf8_next_char(last);
    if (last < text_end) last = g_utf8_next_char(last);
  } else if (granularity == GTK_ACCESSIBLE_TEXT_GRANULARITY_WORD && first < text_end) {
    if (kiwi_gtk_terminal_word_character(g_utf8_get_char(first))) {
      while (first > terminal->text) {
        const char *previous = g_utf8_find_prev_char(terminal->text, first);
        if (previous == NULL || !kiwi_gtk_terminal_word_character(g_utf8_get_char(previous))) break;
        first = previous;
      }
      last = first;
      while (last < text_end && kiwi_gtk_terminal_word_character(g_utf8_get_char(last))) {
        last = g_utf8_next_char(last);
      }
    }
  } else if (granularity == GTK_ACCESSIBLE_TEXT_GRANULARITY_SENTENCE && first < text_end) {
    while (first > terminal->text) {
      const char *previous = g_utf8_find_prev_char(terminal->text, first);
      if (previous == NULL || *previous == '\n' || *previous == '.' ||
          *previous == '!' || *previous == '?') {
        break;
      }
      first = previous;
    }
    last = first;
    while (last < text_end) {
      gunichar character = g_utf8_get_char(last);
      last = g_utf8_next_char(last);
      if (character == '\n' || character == '.' || character == '!' || character == '?') {
        break;
      }
    }
  }

  if (start != NULL) *start = kiwi_gtk_terminal_pointer_offset(terminal, first);
  if (end != NULL) *end = kiwi_gtk_terminal_pointer_offset(terminal, last);
  return g_bytes_new(first, (gsize)(last - first));
}

static unsigned int kiwi_gtk_terminal_caret_position(GtkAccessibleText *accessible) {
  return KIWI_GTK_TERMINAL(accessible)->caret_offset;
}

static gboolean kiwi_gtk_terminal_selection(GtkAccessibleText *accessible,
                                            gsize *n_ranges,
                                            GtkAccessibleTextRange **ranges) {
  KiwiGtkTerminal *terminal = KIWI_GTK_TERMINAL(accessible);
  guint start = MIN(terminal->selection_start, terminal->selection_end);
  guint end = MAX(terminal->selection_start, terminal->selection_end);
  if (start == end) {
    if (n_ranges != NULL) *n_ranges = 0;
    if (ranges != NULL) *ranges = NULL;
    return FALSE;
  }
  if (n_ranges != NULL) *n_ranges = 1;
  if (ranges != NULL) {
    *ranges = g_new(GtkAccessibleTextRange, 1);
    (*ranges)[0].start = start;
    (*ranges)[0].length = end - start;
  }
  return TRUE;
}

static gboolean kiwi_gtk_terminal_attributes(GtkAccessibleText *accessible,
                                             unsigned int offset, gsize *n_ranges,
                                             GtkAccessibleTextRange **ranges,
                                             char ***attribute_names,
                                             char ***attribute_values) {
  (void)accessible;
  (void)offset;
  if (n_ranges != NULL) *n_ranges = 0;
  if (ranges != NULL) *ranges = NULL;
  if (attribute_names != NULL) *attribute_names = g_new0(char *, 1);
  if (attribute_values != NULL) *attribute_values = g_new0(char *, 1);
  return FALSE;
}

static void kiwi_gtk_terminal_default_attributes(GtkAccessibleText *accessible,
                                                 char ***attribute_names,
                                                 char ***attribute_values) {
  (void)accessible;
  if (attribute_names != NULL) *attribute_names = g_new0(char *, 1);
  if (attribute_values != NULL) *attribute_values = g_new0(char *, 1);
}

#if GTK_CHECK_VERSION(4, 16, 0)
static gboolean kiwi_gtk_terminal_extents(GtkAccessibleText *accessible,
                                          unsigned int start, unsigned int end,
                                          graphene_rect_t *extents) {
  (void)accessible;
  (void)start;
  (void)end;
  (void)extents;
  return FALSE;
}

static gboolean kiwi_gtk_terminal_offset(GtkAccessibleText *accessible,
                                         const graphene_point_t *point,
                                         unsigned int *offset) {
  (void)accessible;
  (void)point;
  (void)offset;
  return FALSE;
}
#endif

static void kiwi_gtk_terminal_accessible_text_init(GtkAccessibleTextInterface *interface) {
  interface->get_contents = kiwi_gtk_terminal_contents;
  interface->get_contents_at = kiwi_gtk_terminal_contents_at;
  interface->get_caret_position = kiwi_gtk_terminal_caret_position;
  interface->get_selection = kiwi_gtk_terminal_selection;
  interface->get_attributes = kiwi_gtk_terminal_attributes;
  interface->get_default_attributes = kiwi_gtk_terminal_default_attributes;
#if GTK_CHECK_VERSION(4, 16, 0)
  interface->get_extents = kiwi_gtk_terminal_extents;
  interface->get_offset = kiwi_gtk_terminal_offset;
#endif
}

static void kiwi_gtk_terminal_finalize(GObject *object) {
  KiwiGtkTerminal *terminal = KIWI_GTK_TERMINAL(object);
  g_free(terminal->text);
  G_OBJECT_CLASS(kiwi_gtk_terminal_parent_class)->finalize(object);
}

static guint kiwi_gtk_terminal_resize_signal;

static void kiwi_gtk_terminal_size_allocate(GtkWidget *widget, int width,
                                            int height, int baseline) {
  GtkWidgetClass *parent = GTK_WIDGET_CLASS(kiwi_gtk_terminal_parent_class);
  if (parent->size_allocate != NULL)
    parent->size_allocate(widget, width, height, baseline);
  g_signal_emit(widget, kiwi_gtk_terminal_resize_signal, 0, width, height);
}

static void kiwi_gtk_terminal_class_init(KiwiGtkTerminalClass *klass) {
  GObjectClass *object_class = G_OBJECT_CLASS(klass);
  GtkWidgetClass *widget_class = GTK_WIDGET_CLASS(klass);
  object_class->finalize = kiwi_gtk_terminal_finalize;
  widget_class->size_allocate = kiwi_gtk_terminal_size_allocate;
  kiwi_gtk_terminal_resize_signal = g_signal_new("terminal-resized",
      G_TYPE_FROM_CLASS(klass), G_SIGNAL_RUN_LAST, 0, NULL, NULL, NULL,
      G_TYPE_NONE, 2, G_TYPE_INT, G_TYPE_INT);
  gtk_widget_class_set_accessible_role(widget_class, GTK_ACCESSIBLE_ROLE_TEXT_BOX);
}

static void kiwi_gtk_terminal_init(KiwiGtkTerminal *terminal) {
  terminal->text = g_strdup("");
  gtk_widget_set_focusable(GTK_WIDGET(terminal), TRUE);
  /* The projected terminal grid is multiline output. Keyboard input goes to
   * the PTY; clients cannot edit this projection as an ordinary text entry. */
  gtk_accessible_update_property(GTK_ACCESSIBLE(terminal),
                                GTK_ACCESSIBLE_PROPERTY_READ_ONLY, TRUE,
                                GTK_ACCESSIBLE_PROPERTY_MULTI_LINE, TRUE, -1);
}

static int kiwi_gtk_terminal_update(KiwiGtkTerminal *terminal, const char *text,
                                    size_t text_bytes, uint32_t character_count,
                                    int32_t caret_offset, int32_t selection_start,
                                    int32_t selection_end, const char *title) {
  if (text == NULL || text_bytes > KIWI_GTK_ACCESSIBILITY_MAXIMUM_BYTES ||
      !g_utf8_validate(text, (gssize)text_bytes, NULL) ||
      g_utf8_strlen(text, (gssize)text_bytes) != character_count) {
    kiwi_gtk_set_error("GTK accessibility update is not bounded valid UTF-8");
    return 0;
  }
  if (caret_offset < -1 || caret_offset > (int32_t)character_count ||
      selection_start < -1 || selection_start > (int32_t)character_count ||
      selection_end < -1 || selection_end > (int32_t)character_count) {
    kiwi_gtk_set_error("GTK accessibility update contains invalid text offsets");
    return 0;
  }

  guint old_count = terminal->character_count;
  guint previous_caret = terminal->caret_offset;
  guint previous_selection_start = terminal->selection_start;
  guint previous_selection_end = terminal->selection_end;
  gboolean text_changed = strlen(terminal->text) != text_bytes ||
                          memcmp(terminal->text, text, text_bytes) != 0;
  if (text_changed && old_count > 0) {
    gtk_accessible_text_update_contents(GTK_ACCESSIBLE_TEXT(terminal),
                                        GTK_ACCESSIBLE_TEXT_CONTENT_CHANGE_REMOVE,
                                        0, old_count);
  }
  if (text_changed) {
    g_free(terminal->text);
    terminal->text = g_strndup(text, text_bytes);
  }
  terminal->character_count = character_count;
  terminal->caret_offset = caret_offset < 0 ? character_count : (guint)caret_offset;
  terminal->selection_start = selection_start < 0 ? terminal->caret_offset
                                                   : (guint)selection_start;
  terminal->selection_end = selection_end < 0 ? terminal->caret_offset
                                               : (guint)selection_end;
  gtk_accessible_update_property(GTK_ACCESSIBLE(terminal), GTK_ACCESSIBLE_PROPERTY_LABEL,
                                 title == NULL ? "Kiwi terminal" : title, -1);
  if (text_changed && character_count > 0) {
    gtk_accessible_text_update_contents(GTK_ACCESSIBLE_TEXT(terminal),
                                        GTK_ACCESSIBLE_TEXT_CONTENT_CHANGE_INSERT,
                                        0, character_count);
  }
  if (previous_caret != terminal->caret_offset) {
    gtk_accessible_text_update_caret_position(GTK_ACCESSIBLE_TEXT(terminal));
  }
  if ((previous_selection_start != previous_selection_end ||
       terminal->selection_start != terminal->selection_end) &&
      (previous_selection_start != terminal->selection_start ||
       previous_selection_end != terminal->selection_end)) {
    gtk_accessible_text_update_selection_bound(GTK_ACCESSIBLE_TEXT(terminal));
  }
  return 1;
}

#ifdef GDK_WINDOWING_WAYLAND
typedef struct KiwiGtkWaylandRegistry {
  struct wl_subcompositor *subcompositor;
  struct wp_viewporter *viewporter;
  struct wp_fractional_scale_manager_v1 *fractional_scale_manager;
} KiwiGtkWaylandRegistry;
#endif

enum {
  KIWI_GTK_ACTION_PRESS = 1,
  KIWI_GTK_ACTION_BEFORE_IM = 2,
  KIWI_GTK_ACTION_RELEASE = 0,
  KIWI_GTK_INPUT_HANDLED = 1,
  KIWI_GTK_INPUT_SUPPRESS_TEXT = 2,
  KIWI_GTK_INPUT_DEFER_TEXT = 4,
  KIWI_GTK_POINTER_MOTION = 1,
  KIWI_GTK_POINTER_BUTTON = 2,
  KIWI_GTK_POINTER_SCROLL = 3,
  KIWI_GTK_POINTER_PRECISE_SCROLL = 4,
};

static void kiwi_gtk_set_error(const char *message) {
  snprintf(kiwi_gtk_error, sizeof(kiwi_gtk_error), "%s", message == NULL ? "unknown GTK host error" : message);
}

struct KiwiGtkCommandPalette {
  KiwiGtkHost *host;
  GtkWidget *dialog;
  GtkSearchEntry *search;
  GtkListBox *list;
  gboolean received_focus;
  guint deactivation_source;
  KiwiGtkProductActionCallback callback;
  void *userdata;
};

static GtkListBoxRow *kiwi_gtk_command_palette_first_visible(KiwiGtkCommandPalette *palette) {
  for (GtkWidget *child = gtk_widget_get_first_child(GTK_WIDGET(palette->list)); child != NULL;
       child = gtk_widget_get_next_sibling(child)) {
    if (gtk_widget_get_visible(child)) return GTK_LIST_BOX_ROW(child);
  }
  return NULL;
}

static void kiwi_gtk_command_palette_refresh(KiwiGtkCommandPalette *palette) {
  const char *query = gtk_editable_get_text(GTK_EDITABLE(palette->search));
  char *needle = g_utf8_strdown(query == NULL ? "" : query, -1);
  for (GtkWidget *child = gtk_widget_get_first_child(GTK_WIDGET(palette->list)); child != NULL;
       child = gtk_widget_get_next_sibling(child)) {
    const char *title = g_object_get_data(G_OBJECT(child), "kiwi-command-palette-title");
    const char *description = g_object_get_data(G_OBJECT(child), "kiwi-command-palette-description");
    char *combined = g_strconcat(title == NULL ? "" : title, "\n",
                                 description == NULL ? "" : description, NULL);
    char *haystack = g_utf8_strdown(combined, -1);
    gboolean visible = needle == NULL || needle[0] == '\0' || g_strstr_len(haystack, -1, needle) != NULL;
    gtk_widget_set_visible(child, visible);
    g_free(combined);
    g_free(haystack);
  }
  g_free(needle);
  GtkListBoxRow *first = kiwi_gtk_command_palette_first_visible(palette);
  gtk_list_box_select_row(palette->list, first);
  /* An empty search or result set can yield focus to a click outside. */
  gtk_window_set_modal(GTK_WINDOW(palette->dialog), first != NULL && query != NULL && query[0] != '\0');
}

static void kiwi_gtk_command_palette_destroyed(GtkWidget *widget, gpointer userdata) {
  (void)widget;
  KiwiGtkCommandPalette *palette = userdata;
  if (palette->deactivation_source != 0) g_source_remove(palette->deactivation_source);
  if (palette->host != NULL && palette->host->command_palette == palette) {
    palette->host->command_palette = NULL;
  }
  palette->dialog = NULL;
  g_free(palette);
}

void kiwi_gtk_host_command_palette_remove(KiwiGtkHost *host) {
  if (host == NULL || host->command_palette == NULL) return;
  KiwiGtkCommandPalette *palette = host->command_palette;
  host->command_palette = NULL;
  if (palette->dialog != NULL) {
    gtk_window_destroy(GTK_WINDOW(palette->dialog));
  } else {
    g_free(palette);
  }
}

static void kiwi_gtk_command_palette_invoke(KiwiGtkCommandPalette *palette, GtkListBoxRow *row) {
  if (palette == NULL || row == NULL) return;
  uint32_t action = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(row), "kiwi-command-palette-action"));
  KiwiGtkProductActionCallback callback = palette->callback;
  void *userdata = palette->userdata;
  KiwiGtkHost *host = palette->host;
  kiwi_gtk_host_command_palette_remove(host);
  if (callback != NULL) callback(userdata, action);
}

static void kiwi_gtk_command_palette_query_changed(GtkEditable *editable, gpointer userdata) {
  (void)editable;
  kiwi_gtk_command_palette_refresh(userdata);
}

static void kiwi_gtk_command_palette_activate(GtkSearchEntry *search, gpointer userdata) {
  (void)search;
  KiwiGtkCommandPalette *palette = userdata;
  GtkListBoxRow *row = gtk_list_box_get_selected_row(palette->list);
  if (row == NULL) row = kiwi_gtk_command_palette_first_visible(palette);
  kiwi_gtk_command_palette_invoke(palette, row);
}

static void kiwi_gtk_command_palette_row_activated(GtkListBox *list, GtkListBoxRow *row,
                                                    gpointer userdata) {
  (void)list;
  kiwi_gtk_command_palette_invoke(userdata, row);
}

static gboolean kiwi_gtk_command_palette_deactivated(gpointer userdata) {
  KiwiGtkCommandPalette *palette = userdata;
  palette->deactivation_source = 0;
  if (palette->dialog != NULL && !gtk_window_is_active(GTK_WINDOW(palette->dialog))) {
    kiwi_gtk_host_command_palette_remove(palette->host);
  }
  return G_SOURCE_REMOVE;
}

/* Dismiss the palette when focus moves elsewhere, but not for a momentary
 * deactivation: Wayland compositors briefly move keyboard focus when a new
 * keyboard or keymap appears (an input method switch or a virtual keyboard). */
static void kiwi_gtk_command_palette_focus_changed(GtkWindow *window, GParamSpec *property,
                                                    gpointer userdata) {
  (void)property;
  KiwiGtkCommandPalette *palette = userdata;
  if (gtk_window_is_active(window)) {
    palette->received_focus = TRUE;
    if (palette->deactivation_source != 0) {
      g_source_remove(palette->deactivation_source);
      palette->deactivation_source = 0;
    }
  } else if (palette->received_focus && !gtk_window_get_modal(window) && palette->deactivation_source == 0) {
    palette->deactivation_source = g_timeout_add(200, kiwi_gtk_command_palette_deactivated, palette);
  }
}

static gboolean kiwi_gtk_command_palette_close(GtkWindow *window, gpointer userdata) {
  (void)window;
  KiwiGtkCommandPalette *palette = userdata;
  kiwi_gtk_host_command_palette_remove(palette->host);
  return TRUE;
}

static gboolean kiwi_gtk_command_palette_key_pressed(GtkEventControllerKey *controller,
                                                      guint keyval, guint keycode,
                                                      GdkModifierType state,
                                                      gpointer userdata) {
  (void)controller;
  (void)keycode;
  (void)state;
  if (keyval != GDK_KEY_Escape) return FALSE;
  KiwiGtkCommandPalette *palette = userdata;
  kiwi_gtk_host_command_palette_remove(palette->host);
  return TRUE;
}

int kiwi_gtk_host_command_palette_show(KiwiGtkHost *host,
                                       const KiwiGtkCommandPaletteEntry *entries,
                                       size_t count, const char *heading, KiwiGtkProductActionCallback callback,
                                       void *userdata) {
  if (host == NULL || host->window == NULL || entries == NULL || callback == NULL ||
      count == 0 || count > 64 || (heading != NULL &&
        (strlen(heading) > 128 || !g_utf8_validate(heading, -1, NULL)))) {
    kiwi_gtk_set_error("GTK command palette needs a host, callback, and one through 64 entries");
    return 0;
  }
  for (size_t index = 0; index < count; index += 1) {
    if (entries[index].action != index + 1 ||
        entries[index].title == NULL || entries[index].description == NULL || entries[index].shortcut == NULL ||
        entries[index].title[0] == '\0' || strlen(entries[index].title) > 128 ||
        strlen(entries[index].description) > 256 || strlen(entries[index].shortcut) > 128 ||
        !g_utf8_validate(entries[index].title, -1, NULL) ||
        !g_utf8_validate(entries[index].description, -1, NULL) || !g_utf8_validate(entries[index].shortcut, -1, NULL)) {
      kiwi_gtk_set_error("GTK command palette received an invalid bounded UTF-8 entry");
      return 0;
    }
  }
  kiwi_gtk_host_command_palette_remove(host);
  KiwiGtkCommandPalette *palette = g_new0(KiwiGtkCommandPalette, 1);
  palette->host = host;
  palette->callback = callback;
  palette->userdata = userdata;
  palette->dialog = gtk_window_new();
  gtk_window_set_title(GTK_WINDOW(palette->dialog), heading == NULL ? "Command Palette" : heading);
  gtk_window_set_transient_for(GTK_WINDOW(palette->dialog), GTK_WINDOW(host->window));
  gtk_window_set_default_size(GTK_WINDOW(palette->dialog), 520, 340);
  GtkWidget *content = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  gtk_widget_set_margin_top(content, 12);
  gtk_widget_set_margin_bottom(content, 12);
  gtk_widget_set_margin_start(content, 12);
  gtk_widget_set_margin_end(content, 12);
  palette->search = GTK_SEARCH_ENTRY(gtk_search_entry_new());
  gtk_editable_set_text(GTK_EDITABLE(palette->search), "");
  gtk_search_entry_set_placeholder_text(palette->search, heading == NULL ? "Type to filter actions" : "Type to filter");
  gtk_box_append(GTK_BOX(content), GTK_WIDGET(palette->search));
  GtkWidget *scroll = gtk_scrolled_window_new();
  gtk_widget_set_vexpand(scroll, TRUE);
  gtk_widget_set_margin_top(scroll, 8);
  palette->list = GTK_LIST_BOX(gtk_list_box_new());
  gtk_list_box_set_selection_mode(palette->list, GTK_SELECTION_SINGLE);
  gtk_list_box_set_activate_on_single_click(palette->list, TRUE);
  gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(scroll), GTK_WIDGET(palette->list));
  gtk_box_append(GTK_BOX(content), scroll);
  for (size_t index = 0; index < count; index += 1) {
    GtkWidget *row = gtk_list_box_row_new();
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
    gtk_widget_set_margin_top(box, 6);
    gtk_widget_set_margin_bottom(box, 6);
    gtk_widget_set_margin_start(box, 8);
    gtk_widget_set_margin_end(box, 8);
    GtkWidget *title = gtk_label_new(entries[index].title);
    gtk_label_set_xalign(GTK_LABEL(title), 0.0f);
    gtk_label_set_ellipsize(GTK_LABEL(title), PANGO_ELLIPSIZE_END);
    gtk_widget_set_hexpand(title, TRUE);
    gtk_widget_add_css_class(title, "heading");
    GtkWidget *header = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_box_append(GTK_BOX(header), title);
    if (entries[index].shortcut[0] != '\0') {
      GtkWidget *shortcut = gtk_label_new(entries[index].shortcut);
      gtk_widget_add_css_class(shortcut, "dim-label");
      gtk_widget_add_css_class(shortcut, "monospace");
      gtk_box_append(GTK_BOX(header), shortcut);
    }
    GtkWidget *description = gtk_label_new(entries[index].description);
    gtk_label_set_xalign(GTK_LABEL(description), 0.0f);
    gtk_label_set_wrap(GTK_LABEL(description), TRUE);
    gtk_widget_add_css_class(description, "dim-label");
    gtk_box_append(GTK_BOX(box), header);
    gtk_box_append(GTK_BOX(box), description);
    gtk_list_box_row_set_child(GTK_LIST_BOX_ROW(row), box);
    g_object_set_data(G_OBJECT(row), "kiwi-command-palette-action",
                      GUINT_TO_POINTER(entries[index].action));
    g_object_set_data_full(G_OBJECT(row), "kiwi-command-palette-title",
                           g_strdup(entries[index].title), g_free);
    g_object_set_data_full(G_OBJECT(row), "kiwi-command-palette-description",
                           g_strdup(entries[index].description), g_free);
    gtk_list_box_append(palette->list, row);
  }
  gtk_window_set_child(GTK_WINDOW(palette->dialog), content);
  GtkEventController *key = gtk_event_controller_key_new();
  /* Escape dismisses the palette even when its search entry has a query. */
  gtk_event_controller_set_propagation_phase(key, GTK_PHASE_CAPTURE);
  g_signal_connect(key, "key-pressed", G_CALLBACK(kiwi_gtk_command_palette_key_pressed), palette);
  gtk_widget_add_controller(palette->dialog, key);
  g_signal_connect(palette->search, "changed", G_CALLBACK(kiwi_gtk_command_palette_query_changed), palette);
  g_signal_connect(palette->search, "activate", G_CALLBACK(kiwi_gtk_command_palette_activate), palette);
  g_signal_connect(palette->list, "row-activated", G_CALLBACK(kiwi_gtk_command_palette_row_activated), palette);
  g_signal_connect(palette->dialog, "notify::is-active", G_CALLBACK(kiwi_gtk_command_palette_focus_changed), palette);
  g_signal_connect(palette->dialog, "close-request", G_CALLBACK(kiwi_gtk_command_palette_close), palette);
  g_signal_connect(palette->dialog, "destroy", G_CALLBACK(kiwi_gtk_command_palette_destroyed), palette);
  host->command_palette = palette;
  kiwi_gtk_command_palette_refresh(palette);
  gtk_window_present(GTK_WINDOW(palette->dialog));
  gtk_widget_grab_focus(GTK_WIDGET(palette->search));
  return 1;
}

int kiwi_gtk_host_command_palette_invoke_smoke(KiwiGtkHost *host) {
  if (host == NULL || host->command_palette == NULL || host->command_palette->dialog == NULL) {
    kiwi_gtk_set_error("GTK command palette smoke needs an active palette");
    return 0;
  }
  GtkListBoxRow *row = gtk_list_box_get_selected_row(host->command_palette->list);
  if (row == NULL) row = kiwi_gtk_command_palette_first_visible(host->command_palette);
  if (row == NULL) {
    kiwi_gtk_set_error("GTK command palette smoke needs a visible palette entry");
    return 0;
  }
  kiwi_gtk_command_palette_invoke(host->command_palette, row);
  return 1;
}

void kiwi_gtk_host_tools_close(KiwiGtkHost *host) {
  if (host == NULL) return;
  KiwiGtkCommandTools *tools = host->command_tools;
  host->command_tools = NULL;
  kiwi_gtk_command_tools_close(tools);
}

int kiwi_gtk_host_tools_show(KiwiGtkHost *host, int kind, const char *const *columns,
                              uint32_t count, KiwiGtkToolsAction action) {
  if (host == NULL || host->window == NULL) return 0;
  kiwi_gtk_host_tools_close(host);
  host->command_tools = kiwi_gtk_command_tools_new(GTK_WINDOW(host->window), kind, columns, count, action);
  return host->command_tools != NULL;
}

void kiwi_gtk_host_tools_rows(KiwiGtkHost *host, const char *const *cells, uint32_t count,
                               int finished, int partial) {
  if (host != NULL) kiwi_gtk_command_tools_rows(host->command_tools, cells, count, finished, partial);
}

void kiwi_gtk_host_tools_status(KiwiGtkHost *host, const char *message) {
  if (host != NULL) kiwi_gtk_command_tools_status(host->command_tools, message);
}

static void kiwi_gtk_product_action_activate(GSimpleAction *action, GVariant *parameter,
                                             gpointer userdata) {
  (void)parameter;
  KiwiGtkHost *host = userdata;
  const KiwiGtkProductAction *product_action =
      kiwi_gtk_product_action_named(g_action_get_name(G_ACTION(action)));
  if (host != NULL && product_action != NULL && host->product_action != NULL) {
    host->product_action(host->product_action_userdata, product_action->identifier);
  }
}

static void kiwi_gtk_install_product_menu(GtkApplication *application) {
  if (gtk_application_get_menubar(application) != NULL) return;
  GMenu *menubar = g_menu_new();
  GMenu *file = g_menu_new();
  GMenu *window = g_menu_new();
  g_menu_append(file, "New Tab", "win.new-tab");
  g_menu_append(file, "New Window", "win.new-window");
  g_menu_append(file, "Command Palette", "win.command-palette");
  g_menu_append(file, "Settings", "win.open-configuration");
  g_menu_append(file, "Reload Configuration", "win.reload-config");
  g_menu_append_submenu(menubar, "File", G_MENU_MODEL(file));
  g_menu_append(window, "Next Tab", "win.next-tab");
  g_menu_append(window, "Previous Tab", "win.previous-tab");
  g_menu_append(window, "Next Pane", "win.next-pane");
  g_menu_append(window, "Previous Pane", "win.previous-pane");
  g_menu_append(window, "Close Pane", "win.close-pane");
  g_menu_append(window, "Split Right", "win.split-right");
  g_menu_append(window, "Split Down", "win.split-down");
  g_menu_append(window, "Move Session to New Window", "win.move-session-new-window");
  g_menu_append(window, "Move Session to Window…", "win.move-session-select-window");
  g_menu_append(window, "Duplicate Session to New Window", "win.duplicate-session-new-window");
  g_menu_append(window, "Duplicate Session to Window…", "win.duplicate-session-select-window");
  g_menu_append_submenu(menubar, "Window", G_MENU_MODEL(window));
  GMenu *edit = g_menu_new();
  g_menu_append(edit, "Copy", "win.copy");
  g_menu_append(edit, "Paste", "win.paste");
  g_menu_append(edit, "Select All", "win.select-all");
  g_menu_append(edit, "Find…", "win.search");
  g_menu_append_submenu(menubar, "Edit", G_MENU_MODEL(edit));
  g_object_unref(edit);
  GMenu *view = g_menu_new();
  g_menu_append(view, "Increase Font Size", "win.increase-font-size");
  g_menu_append(view, "Decrease Font Size", "win.decrease-font-size");
  g_menu_append(view, "Reset Font Size", "win.reset-font-size");
  g_menu_append(view, "Zoom Pane", "win.toggle-pane-zoom");
  g_menu_append(view, "Equalize Splits", "win.equalize-splits");
  g_menu_append(view, "Scroll to Top", "win.scroll-to-top");
  g_menu_append(view, "Scroll to Bottom", "win.scroll-to-bottom");
  g_menu_append(view, "Clear Scrollback", "win.clear-scrollback");
  g_menu_append_submenu(menubar, "View", G_MENU_MODEL(view));
  g_object_unref(view);
  gtk_application_set_menubar(application, G_MENU_MODEL(menubar));
  g_object_unref(window);
  g_object_unref(file);
  g_object_unref(menubar);
}

static int kiwi_gtk_install_product_actions(KiwiGtkHost *host) {
  if (host == NULL || host->application == NULL || host->window == NULL) {
    kiwi_gtk_set_error("GTK product actions need a realized application window");
    return 0;
  }
  GActionMap *actions = G_ACTION_MAP(host->window);
  for (size_t index = 0; index < G_N_ELEMENTS(kiwi_gtk_product_actions); index += 1) {
    if (kiwi_gtk_product_actions[index].identifier >= KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_1 &&
        kiwi_gtk_product_actions[index].identifier <= KIWI_GTK_PRODUCT_ACTION_SESSION_TARGET_15) continue;
    const char *name = kiwi_gtk_product_actions[index].name;
    if (g_action_map_lookup_action(actions, name) != NULL) continue;
    GSimpleAction *action = g_simple_action_new(name, NULL);
    g_signal_connect(action, "activate", G_CALLBACK(kiwi_gtk_product_action_activate), host);
    g_action_map_add_action(actions, G_ACTION(action));
    g_object_unref(action);
  }
  kiwi_gtk_install_product_menu(host->application);
  gtk_application_window_set_show_menubar(GTK_APPLICATION_WINDOW(host->window), TRUE);
  return 1;
}

#ifdef GDK_WINDOWING_WAYLAND
static void kiwi_gtk_wayland_registry_global(void *userdata, struct wl_registry *registry,
                                             uint32_t name, const char *interface,
                                             uint32_t version) {
  KiwiGtkWaylandRegistry *state = userdata;
  if (state->subcompositor == NULL && strcmp(interface, "wl_subcompositor") == 0) {
    uint32_t supported_version = version < 1 ? version : 1;
    state->subcompositor = wl_registry_bind(registry, name, &wl_subcompositor_interface,
                                            supported_version);
  } else if (state->viewporter == NULL && strcmp(interface, "wp_viewporter") == 0) {
    uint32_t supported_version = version < 1 ? version : 1;
    state->viewporter = wl_registry_bind(registry, name, &wp_viewporter_interface,
                                         supported_version);
  } else if (state->fractional_scale_manager == NULL && strcmp(interface, "wp_fractional_scale_manager_v1") == 0) {
    state->fractional_scale_manager = wl_registry_bind(registry, name,
        &wp_fractional_scale_manager_v1_interface, 1);
  }
}

static void kiwi_gtk_wayland_registry_global_remove(void *userdata, struct wl_registry *registry,
                                                    uint32_t name) {
  (void)userdata;
  (void)registry;
  (void)name;
}

static const struct wl_registry_listener kiwi_gtk_wayland_registry_listener = {
  .global = kiwi_gtk_wayland_registry_global,
  .global_remove = kiwi_gtk_wayland_registry_global_remove,
};

static void kiwi_gtk_wayland_preferred_scale(void *userdata,
                                             struct wp_fractional_scale_v1 *object,
                                             uint32_t scale) {
  (void)object;
  KiwiGtkHost *host = userdata;
  if (scale == 0) return;
  host->presentation_scale = (double)scale / 120.0;
  KiwiGtkTerminalPresentation *terminal = host->primary_presentation;
  if (terminal != NULL && terminal->callbacks.resize != NULL) {
    terminal->callbacks.resize(terminal->callbacks.userdata,
        gtk_widget_get_width(terminal->content), gtk_widget_get_height(terminal->content),
        host->presentation_scale);
  }
}

static const struct wp_fractional_scale_v1_listener kiwi_gtk_fractional_scale_listener = {
  .preferred_scale = kiwi_gtk_wayland_preferred_scale,
};

static int kiwi_gtk_wayland_create_presentation_surface(KiwiGtkHost *host,
                                                         GdkDisplay *display) {
  if (host->presentation_surface != NULL) return 1;

  struct wl_display *wayland_display = gdk_wayland_display_get_wl_display(display);
  struct wl_compositor *compositor = gdk_wayland_display_get_wl_compositor(display);
  struct wl_surface *parent = gdk_wayland_surface_get_wl_surface(host->surface);
  if (wayland_display == NULL || compositor == NULL || parent == NULL) {
    kiwi_gtk_set_error("GTK Wayland host has no realized parent surface");
    return 0;
  }

  KiwiGtkWaylandRegistry state = {0};
  struct wl_registry *registry = wl_display_get_registry(wayland_display);
  if (registry == NULL || wl_registry_add_listener(registry, &kiwi_gtk_wayland_registry_listener,
                                                   &state) != 0 ||
      wl_display_roundtrip(wayland_display) < 0 || state.subcompositor == NULL ||
      state.viewporter == NULL) {
    if (registry != NULL) wl_registry_destroy(registry);
    if (state.subcompositor != NULL) wl_subcompositor_destroy(state.subcompositor);
    if (state.viewporter != NULL) wp_viewporter_destroy(state.viewporter);
    if (state.fractional_scale_manager != NULL) wp_fractional_scale_manager_v1_destroy(state.fractional_scale_manager);
    kiwi_gtk_set_error("Wayland compositor does not expose wl_subcompositor and wp_viewporter");
    return 0;
  }

  struct wl_region *empty_input = wl_compositor_create_region(compositor);
  if (empty_input != NULL) host->presentation_surface = wl_compositor_create_surface(compositor);
  if (host->presentation_surface == NULL) {
    if (empty_input != NULL) wl_region_destroy(empty_input);
    wl_subcompositor_destroy(state.subcompositor);
    wp_viewporter_destroy(state.viewporter);
    if (state.fractional_scale_manager != NULL) wp_fractional_scale_manager_v1_destroy(state.fractional_scale_manager);
    wl_registry_destroy(registry);
    kiwi_gtk_set_error("could not create Wayland presentation surface");
    return 0;
  }
  /* GTK owns input on the parent; the Vulkan subsurface only supplies pixels. */
  wl_surface_set_input_region(host->presentation_surface, empty_input);
  wl_region_destroy(empty_input);
  host->presentation_subsurface = wl_subcompositor_get_subsurface(
      state.subcompositor, host->presentation_surface, parent);
  host->presentation_viewport = wp_viewporter_get_viewport(state.viewporter,
                                                            host->presentation_surface);
  if (state.fractional_scale_manager != NULL) {
    host->presentation_fractional_scale = wp_fractional_scale_manager_v1_get_fractional_scale(
        state.fractional_scale_manager, host->presentation_surface);
    if (host->presentation_fractional_scale != NULL &&
        wp_fractional_scale_v1_add_listener(host->presentation_fractional_scale,
            &kiwi_gtk_fractional_scale_listener, host) != 0) {
      wp_fractional_scale_v1_destroy(host->presentation_fractional_scale);
      host->presentation_fractional_scale = NULL;
    }
    wp_fractional_scale_manager_v1_destroy(state.fractional_scale_manager);
  }
  wl_subcompositor_destroy(state.subcompositor);
  wp_viewporter_destroy(state.viewporter);
  wl_registry_destroy(registry);
  if (host->presentation_subsurface == NULL || host->presentation_viewport == NULL ||
      (state.fractional_scale_manager != NULL && host->presentation_fractional_scale == NULL)) {
    if (host->presentation_fractional_scale != NULL) {
      wp_fractional_scale_v1_destroy(host->presentation_fractional_scale);
      host->presentation_fractional_scale = NULL;
    }
    if (host->presentation_viewport != NULL) {
      wp_viewport_destroy(host->presentation_viewport);
      host->presentation_viewport = NULL;
    }
    if (host->presentation_subsurface != NULL) {
      wl_subsurface_destroy(host->presentation_subsurface);
      host->presentation_subsurface = NULL;
    }
    wl_surface_destroy(host->presentation_surface);
    host->presentation_surface = NULL;
    kiwi_gtk_set_error("could not create Wayland presentation subsurface, viewport or scale listener");
    return 0;
  }
  wl_subsurface_set_desync(host->presentation_subsurface);
  wl_subsurface_set_position(host->presentation_subsurface, 0, 0);
  wl_subsurface_place_above(host->presentation_subsurface, parent);
  wl_surface_set_buffer_scale(host->presentation_surface, 1);
  /* The child relationship/stacking is parent-commit state, even for a
   * desynchronized child. GTK may have finished painting its unchanged parent
   * already. Apply the new relationship before Vulkan waits for a child frame
   * callback, otherwise the first FIFO presentation can wait on an unmapped
   * subsurface forever. This runs between GTK dispatches on the owning thread. */
  wl_surface_commit(parent);
  return 1;
}

static int kiwi_gtk_wayland_update_viewport(KiwiGtkHost *host) {
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  int width = terminal == NULL ? 0 : gtk_widget_get_width(terminal->content);
  int height = terminal == NULL ? 0 : gtk_widget_get_height(terminal->content);
  if (host->presentation_surface == NULL || host->presentation_viewport == NULL ||
      width < 1 || height < 1) {
    kiwi_gtk_set_error("GTK Wayland host has no nonzero presentation viewport");
    return 0;
  }
  wl_surface_set_buffer_scale(host->presentation_surface, 1);
  wp_viewport_set_destination(host->presentation_viewport, width, height);
  return 1;
}
#endif

static uint32_t kiwi_gtk_modifiers(GdkModifierType state) {
  uint32_t result = 0;
  if ((state & GDK_SHIFT_MASK) != 0) result |= 1;
  if ((state & GDK_CONTROL_MASK) != 0) result |= 2;
  if ((state & GDK_ALT_MASK) != 0) result |= 4;
  if ((state & GDK_SUPER_MASK) != 0) result |= 8;
  return result;
}

static uint32_t kiwi_gtk_unicode_scalar(guint keyval) {
  uint32_t value = gdk_keyval_to_unicode(keyval);
  if (value < 0x20 || value > 0x10ffff || (value >= 0x7f && value <= 0x9f) ||
      (value >= 0xd800 && value <= 0xdfff)) {
    return 0;
  }
  return value;
}

uint32_t kiwi_gtk_host_pc101_base_key(uint32_t keycode) {
  /* GTK normalizes Wayland evdev input to the standard XKB keycode space. */
  switch (keycode) {
    case 10: return '1'; case 11: return '2'; case 12: return '3';
    case 13: return '4'; case 14: return '5'; case 15: return '6';
    case 16: return '7'; case 17: return '8'; case 18: return '9';
    case 19: return '0'; case 20: return '-'; case 21: return '=';
    case 24: return 'q'; case 25: return 'w'; case 26: return 'e';
    case 27: return 'r'; case 28: return 't'; case 29: return 'y';
    case 30: return 'u'; case 31: return 'i'; case 32: return 'o';
    case 33: return 'p'; case 34: return '['; case 35: return ']';
    case 38: return 'a'; case 39: return 's'; case 40: return 'd';
    case 41: return 'f'; case 42: return 'g'; case 43: return 'h';
    case 44: return 'j'; case 45: return 'k'; case 46: return 'l';
    case 47: return ';'; case 48: return '\''; case 49: return '`';
    case 51: return '\\';
    case 52: return 'z'; case 53: return 'x'; case 54: return 'c';
    case 55: return 'v'; case 56: return 'b'; case 57: return 'n';
    case 58: return 'm'; case 59: return ','; case 60: return '.';
    case 61: return '/'; case 65: return ' ';
    default: return 0;
  }
}

static void kiwi_gtk_key_variants(KiwiGtkTerminalPresentation *presentation,
                                  int group, uint32_t keycode,
                                  KiwiGtkKeyEvent *event) {
  event->base_key = kiwi_gtk_host_pc101_base_key(keycode);
  if (presentation == NULL || presentation->content == NULL || keycode == 0) return;

  GdkDisplay *display = gtk_widget_get_display(presentation->content);
  GdkKeymapKey *keys = NULL;
  guint *keyvals = NULL;
  int entries = 0;
  if (display == NULL || group < 0) return;
  if (!gdk_display_map_keycode(display, keycode, &keys, &keyvals, &entries)) {
    g_free(keys);
    g_free(keyvals);
    return;
  }

  for (int index = 0; index < entries; index += 1) {
    if (keys[index].group != group) continue;
    uint32_t scalar = kiwi_gtk_unicode_scalar(keyvals[index]);
    if (scalar == 0) continue;
    if (keys[index].level == 0 && event->layout_key == 0) {
      event->layout_key = scalar;
    } else if (keys[index].level == 1 && event->shifted_key == 0) {
      event->shifted_key = scalar;
    }
  }
  g_free(keys);
  g_free(keyvals);
}

static uint32_t kiwi_gtk_dispatch_key(KiwiGtkTerminalPresentation *presentation,
                                      int group,
                                      guint keyval, guint keycode,
                                      GdkModifierType state, int action) {
  if (presentation == NULL || presentation->callbacks.key == NULL) return 0;
  KiwiGtkKeyEvent event = {
    .struct_size = sizeof(event),
    .keyval = keyval,
    .unicode_key = kiwi_gtk_unicode_scalar(keyval),
    .keycode = keycode,
    .modifiers = kiwi_gtk_modifiers(state),
    .action = action,
  };
  kiwi_gtk_key_variants(presentation, group, keycode, &event);
  return presentation->callbacks.key(presentation->callbacks.userdata, &event);
}

static gboolean kiwi_gtk_close(GtkWindow *window, gpointer userdata) {
  (void)window;
  KiwiGtkHost *host = userdata;
  host->should_close = 1;
  return TRUE;
}

static void kiwi_gtk_resize(GtkWidget *widget, int width, int height, gpointer userdata) {
  KiwiGtkTerminalPresentation *presentation = userdata;
  KiwiGtkHost *host = presentation->host;
  presentation->im_caret.width = 0;
  host->surface = gtk_native_get_surface(GTK_NATIVE(host->window));
  if (presentation->callbacks.resize != NULL) {
    double scale = kiwi_gtk_host_render_scale(host);
    presentation->callbacks.resize(presentation->callbacks.userdata, width, height,
                                   scale > 0.0 ? scale : 1.0);
  }
  (void)widget;
}

static void kiwi_gtk_key_pressed(KiwiGtkTerminalPresentation *presentation, GdkEvent *event) {
  guint keyval = gdk_key_event_get_keyval(event);
  guint keycode = gdk_key_event_get_keycode(event);
  if (keyval == GDK_KEY_Escape && kiwi_gtk_workspace_tabs_cancel(presentation->workspace_tabs)) return;
  GtkDragSource *source = presentation->host->pane_drag_source;
  if (keyval == GDK_KEY_Escape && source) {
    GdkDrag *drag = gtk_drag_source_get_drag(source);
    if (drag) {
      /* Cancel at the GDK level so X11 also clears the drop and pointer grab. */
      g_signal_emit_by_name(drag, "cancel", GDK_DRAG_CANCEL_USER_CANCELLED);
      g_hash_table_remove(presentation->reported_keys, GUINT_TO_POINTER(keycode));
      return;
    }
  }
  GdkModifierType state = gdk_event_get_modifier_state(event);
  int group = (int)gdk_key_event_get_layout(event);
  gboolean composing = presentation->preedit_active;
  GdkModifierType shortcut_modifiers = GDK_CONTROL_MASK | GDK_SHIFT_MASK | GDK_ALT_MASK |
      GDK_SUPER_MASK | GDK_META_MASK | GDK_HYPER_MASK;
  if (!composing && (keyval == GDK_KEY_U || keyval == GDK_KEY_u) &&
      (state & shortcut_modifiers) == (GDK_CONTROL_MASK | GDK_SHIFT_MASK) &&
      (kiwi_gtk_dispatch_key(presentation, group, keyval, keycode, state,
                             KIWI_GTK_ACTION_BEFORE_IM) & KIWI_GTK_INPUT_HANDLED)) {
    if (g_hash_table_size(presentation->reported_keys) < 256)
      g_hash_table_add(presentation->reported_keys, GUINT_TO_POINTER(keycode));
    return;
  }
  g_string_truncate(presentation->filtered_commit, 0);
  presentation->filtering_key = TRUE;
  gboolean filtered = gtk_im_context_filter_keypress(presentation->im_context, event);
  presentation->filtering_key = FALSE;
  /* Simple text commits synchronously and can retain the physical key for
   * Kitty associated text. An engine that consumes a key without committing
   * owns it: neither its press nor its eventual release belongs to the PTY.
   * Asynchronous/composed commits remain independent Unicode text. */
  gboolean report_key = !filtered || (!composing && presentation->filtered_commit->len != 0);
  uint32_t result = 0;
  if (report_key) {
    if (g_hash_table_size(presentation->reported_keys) < 256)
      g_hash_table_add(presentation->reported_keys, GUINT_TO_POINTER(keycode));
    result = kiwi_gtk_dispatch_key(presentation, group, keyval, keycode, state,
                                   KIWI_GTK_ACTION_PRESS);
  } else {
    g_hash_table_remove(presentation->reported_keys, GUINT_TO_POINTER(keycode));
  }
  if (presentation->filtered_commit->len != 0 && presentation->callbacks.text != NULL &&
      (!report_key || (result & KIWI_GTK_INPUT_SUPPRESS_TEXT) == 0)) {
    /* A modal handler can own the physical key while still accepting its
     * text (vi commands and Find queries). Only explicit suppression drops it. */
    presentation->callbacks.text(presentation->callbacks.userdata,
        presentation->filtered_commit->str, presentation->filtered_commit->len);
  }
  g_string_truncate(presentation->filtered_commit, 0);
}

static void kiwi_gtk_key_released(KiwiGtkTerminalPresentation *presentation, GdkEvent *event) {
  guint keyval = gdk_key_event_get_keyval(event);
  guint keycode = gdk_key_event_get_keycode(event);
  GdkModifierType state = gdk_event_get_modifier_state(event);
  int group = (int)gdk_key_event_get_layout(event);
  gboolean filtered = gtk_im_context_filter_keypress(presentation->im_context, event);
  gboolean reported = g_hash_table_remove(presentation->reported_keys, GUINT_TO_POINTER(keycode));
  if (!filtered && reported)
    kiwi_gtk_dispatch_key(presentation, group, keyval, keycode, state,
                          KIWI_GTK_ACTION_RELEASE);
}

static gboolean kiwi_gtk_key_event(GtkEventControllerLegacy *controller,
                                  GdkEvent *event, gpointer userdata) {
  (void)controller;
  GdkEventType type = gdk_event_get_event_type(event);
  if (type != GDK_KEY_PRESS && type != GDK_KEY_RELEASE) return FALSE;
  KiwiGtkTerminalPresentation *presentation = userdata;
  /* Some IM modules run a nested main loop while filtering. Retain subsequent
   * events in order so a release cannot overtake its still-filtering press. */
  if (g_queue_get_length(&presentation->key_events) >= 256) {
    kiwi_gtk_set_error("GTK input method exceeded the pending key limit");
    return TRUE;
  }
  g_queue_push_tail(&presentation->key_events, gdk_event_ref(event));
  if (presentation->processing_keys) return TRUE;
  presentation->processing_keys = TRUE;
  while ((event = g_queue_pop_head(&presentation->key_events)) != NULL) {
    if (gdk_event_get_event_type(event) == GDK_KEY_PRESS)
      kiwi_gtk_key_pressed(presentation, event);
    else
      kiwi_gtk_key_released(presentation, event);
    gdk_event_unref(event);
  }
  presentation->processing_keys = FALSE;
  /* The event has already been filtered. Do not filter it again in bubbling. */
  return TRUE;
}

static void kiwi_gtk_im_commit(GtkIMContext *context, const char *text, gpointer userdata) {
  (void)context;
  KiwiGtkTerminalPresentation *presentation = userdata;
  if (text == NULL || presentation->callbacks.text == NULL) return;
  size_t text_bytes = strlen(text);
  if (text_bytes == 0) return;
  if (text_bytes > KIWI_GTK_TEXT_INPUT_MAXIMUM_BYTES ||
      !g_utf8_validate(text, (gssize)text_bytes, NULL)) {
    kiwi_gtk_set_error("GTK input method committed invalid or oversized UTF-8");
    return;
  }
  if (presentation->filtering_key) {
    if (text_bytes <= KIWI_GTK_TEXT_INPUT_MAXIMUM_BYTES - presentation->filtered_commit->len)
      g_string_append_len(presentation->filtered_commit, text, (gssize)text_bytes);
    else
      kiwi_gtk_set_error("GTK input method committed too much text for one key");
    return;
  }
  presentation->callbacks.text(presentation->callbacks.userdata, text, text_bytes);
}

static void kiwi_gtk_im_preedit_changed(GtkIMContext *context, gpointer userdata) {
  KiwiGtkTerminalPresentation *presentation = userdata;
  char *text = NULL;
  PangoAttrList *attributes = NULL;
  int cursor = 0;
  gtk_im_context_get_preedit_string(context, &text, &attributes, &cursor);
  size_t text_bytes = text == NULL ? 0 : strlen(text);
  presentation->preedit_active = text_bytes != 0;
  if (text == NULL || text_bytes > KIWI_GTK_TEXT_INPUT_MAXIMUM_BYTES ||
      !g_utf8_validate(text, (gssize)text_bytes, NULL)) {
    kiwi_gtk_set_error("GTK input method preedit is invalid or oversized UTF-8");
  } else {
    glong characters = g_utf8_strlen(text, (gssize)text_bytes);
    glong clamped_cursor = CLAMP((glong)cursor, 0, characters);
    uint32_t cursor_offset = (uint32_t)(g_utf8_offset_to_pointer(text, clamped_cursor) - text);
    if (presentation->callbacks.preedit != NULL)
      presentation->callbacks.preedit(presentation->callbacks.userdata, text, text_bytes,
                                      cursor_offset, cursor_offset);
  }
  if (attributes != NULL) pango_attr_list_unref(attributes);
  g_free(text);
}

static void kiwi_gtk_focus_enter(GtkEventControllerFocus *controller, gpointer userdata) {
  (void)controller;
  KiwiGtkTerminalPresentation *presentation = userdata;
  presentation->im_caret.width = 0;
  if (presentation->callbacks.focus != NULL) {
    presentation->callbacks.focus(presentation->callbacks.userdata, 1);
  }
}

static void kiwi_gtk_focus_leave(GtkEventControllerFocus *controller, gpointer userdata) {
  (void)controller;
  KiwiGtkTerminalPresentation *presentation = userdata;
  if (presentation->im_context != NULL) gtk_im_context_reset(presentation->im_context);
  g_hash_table_remove_all(presentation->reported_keys);
  if (presentation->callbacks.focus != NULL) {
    presentation->callbacks.focus(presentation->callbacks.userdata, 0);
  }
}

static void kiwi_gtk_pointer_enter(GtkEventControllerMotion *controller, double x, double y, gpointer userdata) {
  (void)controller;
  KiwiGtkTerminalPresentation *presentation = userdata;
  presentation->pointer_located = isfinite(x) && isfinite(y);
  presentation->pointer_x = x;
  presentation->pointer_y = y;
}

static void kiwi_gtk_pointer_leave(GtkEventControllerMotion *controller, gpointer userdata) {
  (void)controller;
  KiwiGtkTerminalPresentation *presentation = userdata;
  presentation->pointer_located = FALSE;
}

static void kiwi_gtk_motion(GtkEventControllerMotion *controller, double x, double y, gpointer userdata) {
  KiwiGtkTerminalPresentation *presentation = userdata;
  kiwi_gtk_pointer_enter(controller, x, y, userdata);
  if (presentation->callbacks.pointer != NULL) {
    presentation->callbacks.pointer(presentation->callbacks.userdata,
                                    KIWI_GTK_POINTER_MOTION, x, y, 0.0, 0.0, 0, 0,
                                    kiwi_gtk_modifiers(gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(controller))));
  }
}

static void kiwi_gtk_click_pressed(GtkGestureClick *gesture, int presses, double x, double y, gpointer userdata) {
  (void)presses;
  KiwiGtkTerminalPresentation *presentation = userdata;
  if (presentation->callbacks.pointer != NULL) {
    presentation->callbacks.pointer(presentation->callbacks.userdata,
                                    KIWI_GTK_POINTER_BUTTON, x, y, 0.0, 0.0,
                                    gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture)),
                                    KIWI_GTK_ACTION_PRESS,
                                    kiwi_gtk_modifiers(gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(gesture))));
  }
}

static void kiwi_gtk_click_released(GtkGestureClick *gesture, int presses, double x, double y, gpointer userdata) {
  (void)presses;
  KiwiGtkTerminalPresentation *presentation = userdata;
  if (presentation->callbacks.pointer != NULL) {
    presentation->callbacks.pointer(presentation->callbacks.userdata,
                                    KIWI_GTK_POINTER_BUTTON, x, y, 0.0, 0.0,
                                    gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture)),
                                    KIWI_GTK_ACTION_RELEASE,
                                    kiwi_gtk_modifiers(gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(gesture))));
  }
}

static gboolean kiwi_gtk_scroll(GtkEventControllerScroll *controller, double dx, double dy, gpointer userdata) {
  KiwiGtkTerminalPresentation *presentation = userdata;
  if (presentation->callbacks.pointer != NULL) {
    GdkEvent *event = gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(controller));
    double x, y;
    /* Wayland axis events can lack coordinates even while the pointer is
     * over this widget. Route those events using its last local position. */
    if (!event || !gdk_event_get_position(event, &x, &y) || !isfinite(x) || !isfinite(y)) {
      GtkWidget *terminal = GTK_WIDGET(presentation->terminal);
      x = presentation->pointer_located ? presentation->pointer_x : gtk_widget_get_width(terminal) / 2.0;
      y = presentation->pointer_located ? presentation->pointer_y : gtk_widget_get_height(terminal) / 2.0;
    }
    int kind = gtk_event_controller_scroll_get_unit(controller) == GDK_SCROLL_UNIT_SURFACE
        ? KIWI_GTK_POINTER_PRECISE_SCROLL : KIWI_GTK_POINTER_SCROLL;
    presentation->callbacks.pointer(presentation->callbacks.userdata,
                                    kind, x, y, -dx, -dy, 0, 0,
                                    kiwi_gtk_modifiers(gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(controller))));
  }
  return TRUE;
}

static void kiwi_gtk_gl_area_realize(GtkGLArea *area, gpointer userdata) {
  KiwiGtkGlPresentation *presentation = userdata;
  gtk_gl_area_make_current(area);
  if (gtk_gl_area_get_error(area) != NULL) {
    presentation->realized = 0;
    kiwi_gtk_set_error(gtk_gl_area_get_error(area)->message);
    return;
  }
  presentation->context_generation += 1;
  presentation->realized = 1;
}

static void kiwi_gtk_gl_area_unrealize(GtkGLArea *area, gpointer userdata) {
  (void)area;
  KiwiGtkGlPresentation *presentation = userdata;
  presentation->realized = 0;
}

static gboolean kiwi_gtk_gl_area_render(GtkGLArea *area, GdkGLContext *context,
                                        gpointer userdata) {
  (void)context;
  KiwiGtkGlPresentation *presentation = userdata;
  gtk_gl_area_make_current(area);
  if (gtk_gl_area_get_error(area) != NULL) {
    presentation->realized = 0;
    kiwi_gtk_set_error(gtk_gl_area_get_error(area)->message);
    return FALSE;
  }
  presentation->rendered_frames += 1;
  /* The renderer owns the GtkGLArea render result. This lifecycle observer
   * must not stop signal emission before it has uploaded and drawn a frame. */
  return FALSE;
}

static void kiwi_gtk_gl_presentation_prepare_destroy(
    KiwiGtkGlPresentation *presentation) {
  if (presentation == NULL) return;
  /* Disconnect the renderer while GtkGLArea is still a live GObject. GTK may
   * emit unmap/unrealize while removing the widget, but the presentation
   * observer remains valid until the owning widget tree is gone. */
  if (presentation->renderer != NULL) {
    kiwi_gtk_gl_renderer_destroy(presentation->renderer);
    presentation->renderer = NULL;
  }
}

static void kiwi_gtk_gl_presentation_destroy(KiwiGtkGlPresentation *presentation) {
  if (presentation == NULL) return;
  kiwi_gtk_gl_presentation_prepare_destroy(presentation);
  /* GtkOverlay/AdwTabView owns the widget tree. Do not unparent a live area
   * during terminal or host teardown: GTK may defer property/focus emission
   * until after removal. The disconnected area is instead released with its
   * owning page/window, while this small presentation record remains valid. */
  presentation->area = NULL;
  g_free(presentation);
}

static int kiwi_gtk_terminal_presentation_enable_gl_renderer(
    KiwiGtkTerminalPresentation *terminal) {
  if (terminal == NULL || terminal->content == NULL) {
    kiwi_gtk_set_error("GTK GL area probe needs a live terminal root");
    return 0;
  }
  if (terminal->gl_presentation != NULL) return 1;
  KiwiGtkGlPresentation *gl_presentation = g_new0(KiwiGtkGlPresentation, 1);
  GtkWidget *area = gtk_gl_area_new();
  gtk_widget_set_hexpand(area, TRUE);
  gtk_widget_set_vexpand(area, TRUE);
  /* Terminal input and accessibility stay on the semantic widget below this
   * visual layer; GtkGLArea is not a competing focus or pointer target. */
  gtk_widget_set_can_target(area, FALSE);
  gl_presentation->area = GTK_GL_AREA(area);
  if (!kiwi_gtk_gl_renderer_configure_area(gl_presentation->area)) {
    kiwi_gtk_set_error("GTK GL area must be configured before realization");
    kiwi_gtk_gl_presentation_destroy(gl_presentation);
    return 0;
  }
  g_signal_connect(area, "realize", G_CALLBACK(kiwi_gtk_gl_area_realize), gl_presentation);
  g_signal_connect(area, "unrealize", G_CALLBACK(kiwi_gtk_gl_area_unrealize), gl_presentation);
  g_signal_connect(area, "render", G_CALLBACK(kiwi_gtk_gl_area_render), gl_presentation);
  gl_presentation->renderer = kiwi_gtk_gl_renderer_new(gl_presentation->area);
  if (gl_presentation->renderer == NULL) {
    kiwi_gtk_set_error("GTK GL renderer could not be constructed");
    kiwi_gtk_gl_presentation_destroy(gl_presentation);
    return 0;
  }
  gtk_overlay_add_overlay(GTK_OVERLAY(terminal->content), area);
  /* GTK4 overlays paint in insertion order. Keep host-owned progress above
   * the optional GL terminal surface without allowing it to take input. */
  if (terminal->progress != NULL) {
    g_object_ref(terminal->progress);
    gtk_overlay_remove_overlay(GTK_OVERLAY(terminal->content),
                               GTK_WIDGET(terminal->progress));
    gtk_overlay_add_overlay(GTK_OVERLAY(terminal->content),
                            GTK_WIDGET(terminal->progress));
    g_object_unref(terminal->progress);
  }
  KiwiGlyphInstance cell = {0};
  cell.bg = UINT32_C(0xff12ab34);
  KiwiGtkGlCellUpdate cell_update = {
      .cells = &cell,
      .first_cell = 0,
      .cell_count = 1,
  };
  KiwiFrameUniform frame = {0};
  frame.columns = 1;
  frame.rows = 1;
  KiwiGtkGlFrame snapshot = {
      .render_model_version = KIWI_RENDER_MODEL_VERSION,
      .revision = 1,
      .cell_updates = &cell_update,
      .cell_update_count = 1,
      .cell_count = 1,
      .frame = &frame,
      .resource_flags = KIWI_GTK_GL_FRAME_CELLS_FULL,
  };
  if (!kiwi_gtk_gl_renderer_submit(gl_presentation->renderer, &snapshot)) {
    kiwi_gtk_set_error(kiwi_gtk_gl_renderer_last_error(gl_presentation->renderer));
    kiwi_gtk_gl_presentation_destroy(gl_presentation);
    return 0;
  }
  terminal->gl_presentation = gl_presentation;
  return 1;
}

int kiwi_gtk_host_enable_gl_area_probe(KiwiGtkHost *host) {
  return kiwi_gtk_terminal_presentation_enable_gl_renderer(
      host == NULL ? NULL : host->primary_presentation);
}

int kiwi_gtk_host_request_gl_area_render(KiwiGtkHost *host) {
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  if (terminal == NULL || terminal->gl_presentation == NULL) {
    kiwi_gtk_set_error("GTK GL area render needs an enabled probe");
    return 0;
  }
  gtk_gl_area_queue_render(terminal->gl_presentation->area);
  return 1;
}

int kiwi_gtk_host_gl_area_state(const KiwiGtkHost *host,
                                uint64_t *context_generation,
                                uint64_t *rendered_frames,
                                int *realized) {
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  if (terminal == NULL || terminal->gl_presentation == NULL || context_generation == NULL ||
      rendered_frames == NULL || realized == NULL) {
    kiwi_gtk_set_error("GTK GL area state needs an enabled probe and destinations");
    return 0;
  }
  *context_generation = terminal->gl_presentation->context_generation;
  *rendered_frames = terminal->gl_presentation->rendered_frames;
  *realized = terminal->gl_presentation->realized;
  return 1;
}

uint64_t kiwi_gtk_host_gl_area_rendered_revision(const KiwiGtkHost *host) {
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  return terminal == NULL || terminal->gl_presentation == NULL ? 0 :
      kiwi_gtk_gl_renderer_rendered_revision(terminal->gl_presentation->renderer);
}

int kiwi_gtk_host_gl_area_upload_metrics(const KiwiGtkHost *host,
                                         uint64_t *cell_full_uploads,
                                         uint64_t *cell_subrange_uploads,
                                         uint64_t *cell_subrange_bytes,
                                         uint64_t *glyph_uploads,
                                         uint64_t *glyph_upload_bytes) {
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  if (terminal == NULL || terminal->gl_presentation == NULL || cell_full_uploads == NULL ||
      cell_subrange_uploads == NULL || cell_subrange_bytes == NULL ||
      glyph_uploads == NULL || glyph_upload_bytes == NULL) {
    kiwi_gtk_set_error("GTK GL upload metrics need an enabled renderer and destinations");
    return 0;
  }
  kiwi_gtk_gl_renderer_upload_metrics(terminal->gl_presentation->renderer, cell_full_uploads,
                                      cell_subrange_uploads, cell_subrange_bytes,
                                      glyph_uploads, glyph_upload_bytes);
  return 1;
}

int kiwi_gtk_host_gl_area_submit_snapshot(KiwiGtkHost *host,
                                           const KiwiGtkGlFrame *snapshot) {
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  if (terminal == NULL || terminal->gl_presentation == NULL) {
    kiwi_gtk_set_error("GTK GL snapshot needs an enabled renderer");
    return 0;
  }
  if (kiwi_gtk_gl_renderer_submit(terminal->gl_presentation->renderer, snapshot)) return 1;
  kiwi_gtk_set_error(kiwi_gtk_gl_renderer_last_error(terminal->gl_presentation->renderer));
  return 0;
}

static void kiwi_gtk_terminal_progress_stop(
    KiwiGtkTerminalPresentation *presentation) {
  if (presentation != NULL && presentation->progress_pulse_source != 0) {
    g_source_remove(presentation->progress_pulse_source);
    presentation->progress_pulse_source = 0;
  }
}

static gboolean kiwi_gtk_terminal_progress_pulse(gpointer userdata) {
  KiwiGtkTerminalPresentation *presentation = userdata;
  if (presentation == NULL || presentation->progress == NULL ||
      !gtk_widget_get_visible(GTK_WIDGET(presentation->progress))) {
    if (presentation != NULL) presentation->progress_pulse_source = 0;
    return G_SOURCE_REMOVE;
  }
  gtk_progress_bar_pulse(presentation->progress);
  return G_SOURCE_CONTINUE;
}

int kiwi_gtk_terminal_presentation_set_progress(
    KiwiGtkTerminalPresentation *presentation, uint32_t progress, uint32_t state) {
  if (presentation == NULL || presentation->progress == NULL || progress > 100 || state > 4) {
    kiwi_gtk_set_error("GTK terminal progress needs a live presentation, state 0 through 4, and progress 0 through 100");
    return 0;
  }
  GtkWidget *widget = GTK_WIDGET(presentation->progress);
  kiwi_gtk_terminal_progress_stop(presentation);
  gtk_widget_remove_css_class(widget, "error");
  gtk_widget_remove_css_class(widget, "warning");
  if (state == 0) {
    gtk_widget_set_visible(widget, FALSE);
    gtk_progress_bar_set_fraction(presentation->progress, 0.0);
    gtk_progress_bar_set_text(presentation->progress, NULL);
    gtk_widget_set_tooltip_text(widget, NULL);
    return 1;
  }

  gtk_widget_set_visible(widget, TRUE);
  gtk_progress_bar_set_show_text(presentation->progress, TRUE);
  if (state == 3) {
    gtk_progress_bar_set_text(presentation->progress, "Terminal task is running");
    gtk_widget_set_tooltip_text(widget, "Terminal task is running");
    gtk_progress_bar_pulse(presentation->progress);
    presentation->progress_pulse_source = g_timeout_add(100,
        kiwi_gtk_terminal_progress_pulse, presentation);
    return 1;
  }

  gtk_progress_bar_set_fraction(presentation->progress, (double)progress / 100.0);
  if (state == 1) {
    char text[32];
    g_snprintf(text, sizeof(text), "%u%%", progress);
    gtk_progress_bar_set_text(presentation->progress, text);
    gtk_widget_set_tooltip_text(widget, "Terminal task progress");
  } else if (state == 2) {
    char text[64];
    g_snprintf(text, sizeof(text), "Terminal task failed (%u%%)", progress);
    gtk_widget_add_css_class(widget, "error");
    gtk_progress_bar_set_text(presentation->progress, text);
    gtk_widget_set_tooltip_text(widget, "Terminal task failed");
  } else {
    char text[64];
    g_snprintf(text, sizeof(text), "Terminal task paused (%u%%)", progress);
    gtk_widget_add_css_class(widget, "warning");
    gtk_progress_bar_set_text(presentation->progress, text);
    gtk_widget_set_tooltip_text(widget, "Terminal task paused");
  }
  return 1;
}

int kiwi_gtk_terminal_presentation_progress_round_trip(
    KiwiGtkTerminalPresentation *presentation) {
  if (!kiwi_gtk_terminal_presentation_set_progress(presentation, 73, 1) ||
      !gtk_widget_get_visible(GTK_WIDGET(presentation->progress)) ||
      gtk_progress_bar_get_fraction(presentation->progress) != 0.73 ||
      g_strcmp0(gtk_progress_bar_get_text(presentation->progress), "73%") != 0) {
    kiwi_gtk_set_error("GTK terminal progress did not retain a determinate value");
    return 0;
  }
  if (!kiwi_gtk_terminal_presentation_set_progress(presentation, 73, 2) ||
      !gtk_widget_has_css_class(GTK_WIDGET(presentation->progress), "error") ||
      g_strcmp0(gtk_progress_bar_get_text(presentation->progress),
                 "Terminal task failed (73%)") != 0) {
    kiwi_gtk_set_error("GTK terminal progress did not retain an error state");
    return 0;
  }
  if (!kiwi_gtk_terminal_presentation_set_progress(presentation, 0, 3) ||
      presentation->progress_pulse_source == 0) {
    kiwi_gtk_set_error("GTK terminal progress did not retain an indeterminate state");
    return 0;
  }
  if (!kiwi_gtk_terminal_presentation_set_progress(presentation, 73, 4) ||
      presentation->progress_pulse_source != 0 ||
      !gtk_widget_has_css_class(GTK_WIDGET(presentation->progress), "warning") ||
      g_strcmp0(gtk_progress_bar_get_text(presentation->progress),
                 "Terminal task paused (73%)") != 0) {
    kiwi_gtk_set_error("GTK terminal progress did not retain a paused state");
    return 0;
  }
  if (!kiwi_gtk_terminal_presentation_set_progress(presentation, 0, 0) ||
      gtk_widget_get_visible(GTK_WIDGET(presentation->progress)) ||
      presentation->progress_pulse_source != 0) {
    kiwi_gtk_set_error("GTK terminal progress did not clear");
    return 0;
  }
  return 1;
}

enum {
  KIWI_OUTPUT_QUERY = 1, KIWI_OUTPUT_PREVIOUS, KIWI_OUTPUT_NEXT, KIWI_OUTPUT_FILTER,
  KIWI_OUTPUT_COPY, KIWI_OUTPUT_ESCAPE, KIWI_OUTPUT_CLOSE,
  KIWI_OUTPUT_PAGE_UP, KIWI_OUTPUT_PAGE_DOWN,
  KIWI_OUTPUT_EDIT,
};

static void kiwi_gtk_output_query(GtkEditable *entry, gpointer data) {
  KiwiGtkOutputBar *bar = data;
  if (!bar->updating && bar->action != NULL)
    bar->action(KIWI_OUTPUT_QUERY, gtk_editable_get_text(entry));
}

static void kiwi_gtk_output_clicked(GtkButton *button, gpointer data) {
  KiwiGtkOutputBar *bar = data;
  uint32_t action = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(button), "kiwi-output-action"));
  if (!bar->updating && bar->action != NULL) bar->action(action, NULL);
}

static void kiwi_gtk_output_focus_enter(GtkEventControllerFocus *controller, gpointer data) {
  (void)controller;
  KiwiGtkOutputBar *bar = data;
  if (bar->scrollback && bar->action != NULL) bar->action(KIWI_OUTPUT_EDIT, NULL);
}

static void kiwi_gtk_output_preedit(GtkWidget *widget, const char *text, gpointer data) {
  (void)widget;
  KiwiGtkOutputBar *bar = data;
  bar->preedit = text != NULL && text[0] != '\0';
}

static gboolean kiwi_gtk_output_key(GtkEventControllerKey *controller, guint key,
                                    guint keycode, GdkModifierType modifiers, gpointer data) {
  (void)controller;
  (void)keycode;
  KiwiGtkOutputBar *bar = data;
  if (bar->action == NULL) return FALSE;
  if (bar->preedit && (key == GDK_KEY_Return || key == GDK_KEY_KP_Enter || key == GDK_KEY_Escape))
    return FALSE;
  uint32_t action = 0;
  switch (key) {
    case GDK_KEY_Escape: action = KIWI_OUTPUT_ESCAPE; break;
    case GDK_KEY_Page_Up: if (!bar->scrollback) action = KIWI_OUTPUT_PAGE_UP; break;
    case GDK_KEY_Page_Down: if (!bar->scrollback) action = KIWI_OUTPUT_PAGE_DOWN; break;
    case GDK_KEY_F3:
      if (bar->scrollback)
        action = (modifiers & GDK_SHIFT_MASK) ? KIWI_OUTPUT_PREVIOUS : KIWI_OUTPUT_NEXT;
      break;
    case GDK_KEY_Return:
    case GDK_KEY_KP_Enter: {
      GtkRoot *root = gtk_widget_get_root(GTK_WIDGET(bar->entry));
      GtkWidget *focus = root == NULL ? NULL : gtk_root_get_focus(root);
      if (focus != NULL && (focus == GTK_WIDGET(bar->entry) ||
                            gtk_widget_is_ancestor(focus, GTK_WIDGET(bar->entry))))
        action = (modifiers & GDK_SHIFT_MASK) ? KIWI_OUTPUT_PREVIOUS : KIWI_OUTPUT_NEXT;
      break;
    }
    case GDK_KEY_f: case GDK_KEY_F:
      if ((modifiers & GDK_CONTROL_MASK) != 0)
        return gtk_widget_grab_focus(GTK_WIDGET(bar->entry));
      break;
    case GDK_KEY_r: case GDK_KEY_R:
      if (bar->scrollback && (modifiers & (GDK_ALT_MASK | GDK_CONTROL_MASK)) == GDK_ALT_MASK)
        action = KIWI_OUTPUT_FILTER;
      else if (bar->scrollback && (modifiers & (GDK_CONTROL_MASK | GDK_SHIFT_MASK)) == (GDK_CONTROL_MASK | GDK_SHIFT_MASK))
        action = KIWI_OUTPUT_PREVIOUS;
      break;
    case GDK_KEY_g: case GDK_KEY_G:
      if (bar->scrollback && (modifiers & (GDK_CONTROL_MASK | GDK_SHIFT_MASK)) == (GDK_CONTROL_MASK | GDK_SHIFT_MASK))
        action = KIWI_OUTPUT_NEXT;
      break;
    case GDK_KEY_l: case GDK_KEY_L:
      if (!bar->scrollback && (modifiers & GDK_CONTROL_MASK) != 0) action = KIWI_OUTPUT_FILTER;
      break;
    case GDK_KEY_v: case GDK_KEY_V:
      if (bar->scrollback && (modifiers & (GDK_CONTROL_MASK | GDK_SHIFT_MASK)) == (GDK_CONTROL_MASK | GDK_SHIFT_MASK)) {
        GtkEditable *text = gtk_editable_get_delegate(GTK_EDITABLE(bar->entry));
        if (text != NULL) return gtk_widget_activate_action(GTK_WIDGET(text), "clipboard.paste", NULL);
      }
      break;
    case GDK_KEY_c: case GDK_KEY_C:
      if (!bar->scrollback && (modifiers & GDK_CONTROL_MASK) != 0 &&
          !gtk_editable_get_selection_bounds(GTK_EDITABLE(bar->entry), NULL, NULL))
        action = KIWI_OUTPUT_COPY;
      break;
  }
  if (action == 0) return FALSE;
  bar->action(action, NULL);
  return TRUE;
}

static GtkWidget *kiwi_gtk_output_button(GtkBox *row, const char *icon, const char *name,
                                         KiwiGtkOutputBar *bar, uint32_t action) {
  GtkWidget *button = gtk_button_new_from_icon_name(icon);
  gtk_widget_set_tooltip_text(button, name);
  gtk_accessible_update_property(GTK_ACCESSIBLE(button), GTK_ACCESSIBLE_PROPERTY_LABEL, name, -1);
  g_object_set_data(G_OBJECT(button), "kiwi-output-action", GUINT_TO_POINTER(action));
  g_signal_connect(button, "clicked", G_CALLBACK(kiwi_gtk_output_clicked), bar);
  gtk_box_append(row, button);
  return button;
}

static void kiwi_gtk_output_bar_create(KiwiGtkTerminalPresentation *presentation) {
  KiwiGtkOutputBar *bar = &presentation->output_bar;
  bar->popover = GTK_POPOVER(gtk_popover_new());
  /* GTK popups have their own surface above the Vulkan presentation. */
  gtk_widget_set_parent(GTK_WIDGET(bar->popover), presentation->content);
  gtk_popover_set_autohide(bar->popover, FALSE);
  gtk_popover_set_has_arrow(bar->popover, FALSE);
  gtk_popover_set_position(bar->popover, GTK_POS_BOTTOM);
  GtkWidget *content = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
  bar->header = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
  GtkBox *header = GTK_BOX(bar->header);
  GtkWidget *title = gtk_label_new("Command Output");
  gtk_widget_add_css_class(title, "heading");
  gtk_box_append(header, title);
  bar->command = GTK_LABEL(gtk_label_new(NULL));
  gtk_label_set_ellipsize(bar->command, PANGO_ELLIPSIZE_END);
  gtk_label_set_xalign(bar->command, 0.0f);
  gtk_widget_set_hexpand(GTK_WIDGET(bar->command), TRUE);
  gtk_box_append(header, GTK_WIDGET(bar->command));
  kiwi_gtk_output_button(header, "edit-copy-symbolic", "Copy full output", bar, KIWI_OUTPUT_COPY);
  kiwi_gtk_output_button(header, "window-close-symbolic", "Close command output", bar, KIWI_OUTPUT_CLOSE);
  gtk_box_append(GTK_BOX(content), GTK_WIDGET(header));

  GtkBox *find = GTK_BOX(gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4));
  bar->entry = GTK_ENTRY(gtk_entry_new());
  gtk_entry_set_placeholder_text(bar->entry, "Find in output");
  gtk_entry_set_max_length(bar->entry, 256);
  gtk_entry_set_icon_from_icon_name(bar->entry, GTK_ENTRY_ICON_PRIMARY, "system-search-symbolic");
  gtk_accessible_update_property(GTK_ACCESSIBLE(bar->entry), GTK_ACCESSIBLE_PROPERTY_LABEL, "Find in output", -1);
  gtk_widget_set_hexpand(GTK_WIDGET(bar->entry), TRUE);
  gtk_editable_set_width_chars(GTK_EDITABLE(bar->entry), 10);
  g_signal_connect(bar->entry, "changed", G_CALLBACK(kiwi_gtk_output_query), bar);
  GtkEditable *text = gtk_editable_get_delegate(GTK_EDITABLE(bar->entry));
  if (text != NULL)
    g_signal_connect(text, "preedit-changed", G_CALLBACK(kiwi_gtk_output_preedit), bar);
  GtkEventController *focus = gtk_event_controller_focus_new();
  g_signal_connect(focus, "enter", G_CALLBACK(kiwi_gtk_output_focus_enter), bar);
  gtk_widget_add_controller(GTK_WIDGET(bar->entry), focus);
  gtk_box_append(find, GTK_WIDGET(bar->entry));
  kiwi_gtk_output_button(find, "go-up-symbolic", "Previous match", bar, KIWI_OUTPUT_PREVIOUS);
  kiwi_gtk_output_button(find, "go-down-symbolic", "Next match", bar, KIWI_OUTPUT_NEXT);
  bar->filter = GTK_TOGGLE_BUTTON(gtk_toggle_button_new_with_label("Matching lines"));
  g_object_set_data(G_OBJECT(bar->filter), "kiwi-output-action", GUINT_TO_POINTER(KIWI_OUTPUT_FILTER));
  g_signal_connect(bar->filter, "clicked", G_CALLBACK(kiwi_gtk_output_clicked), bar);
  gtk_box_append(find, GTK_WIDGET(bar->filter));
  bar->status = GTK_LABEL(gtk_label_new(NULL));
  gtk_label_set_ellipsize(bar->status, PANGO_ELLIPSIZE_END);
  gtk_label_set_max_width_chars(bar->status, 38);
  gtk_widget_set_margin_start(GTK_WIDGET(bar->status), 6);
  gtk_widget_add_css_class(GTK_WIDGET(bar->status), "heading");
  gtk_box_append(find, GTK_WIDGET(bar->status));
  bar->close_find = kiwi_gtk_output_button(find, "window-close-symbolic", "Close Find", bar, KIWI_OUTPUT_CLOSE);
  gtk_widget_set_visible(bar->close_find, FALSE);
  gtk_box_append(GTK_BOX(content), GTK_WIDGET(find));
  gtk_popover_set_child(bar->popover, content);
  GtkEventController *keys = gtk_event_controller_key_new();
  gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
  g_signal_connect(keys, "key-pressed", G_CALLBACK(kiwi_gtk_output_key), bar);
  gtk_widget_add_controller(GTK_WIDGET(bar->popover), keys);
}

int kiwi_gtk_terminal_output_bar_place(KiwiGtkTerminalPresentation *presentation,
                                      int x, int y, int width, int height,
                                      int scrollback, KiwiGtkOutputActionCallback callback) {
  if (presentation == NULL || width < 300 || height < (scrollback ? 80 : 140)) return 0;
  if (!gtk_widget_get_mapped(presentation->content)) return -1;
  KiwiGtkOutputBar *bar = &presentation->output_bar;
  if (bar->popover == NULL) kiwi_gtk_output_bar_create(presentation);
  if (bar->scrollback != (scrollback != 0)) {
    bar->scrollback = scrollback != 0;
    gtk_widget_set_visible(bar->header, !bar->scrollback);
    gtk_widget_set_visible(bar->close_find, bar->scrollback);
    const char *label = bar->scrollback ? "Find in scrollback" : "Find in output";
    gtk_entry_set_placeholder_text(bar->entry, label);
    gtk_accessible_update_property(GTK_ACCESSIBLE(bar->entry), GTK_ACCESSIBLE_PROPERTY_LABEL, label, -1);
    gtk_entry_set_max_length(bar->entry, bar->scrollback ? 1024 : 256);
    gtk_button_set_label(GTK_BUTTON(bar->filter), bar->scrollback ? "Regex" : "Matching lines");
  }
  GtkWidget *widget = GTK_WIDGET(bar->popover);
  GtkWidget *content = gtk_popover_get_child(bar->popover);
  gtk_widget_set_size_request(content, -1, -1);
  int minimum_width = 0;
  gtk_widget_measure(content, GTK_ORIENTATION_HORIZONTAL, -1, &minimum_width, NULL, NULL, NULL);
  if (width < minimum_width + 32) return 0;
  gtk_widget_set_size_request(content, width - 32, -1);
  int natural = 0;
  gtk_widget_measure(content, GTK_ORIENTATION_VERTICAL, width - 32, NULL, &natural, NULL, NULL);
  GdkRectangle anchor = { x, y, width, 1 };
  gtk_popover_set_pointing_to(bar->popover, &anchor);
  bar->anchor_y = y;
  bar->height = MAX(natural + 12, bar->scrollback ? 50 : 90);
  gboolean already_visible = gtk_widget_get_visible(widget);
  bar->action = callback;
  if (!already_visible) {
    gtk_popover_popup(bar->popover);
    gtk_widget_grab_focus(GTK_WIDGET(presentation->terminal));
  } else {
    gtk_popover_present(bar->popover);
  }
  return bar->height;
}

int kiwi_gtk_terminal_output_bar_height(KiwiGtkTerminalPresentation *presentation) {
  if (presentation == NULL || presentation->output_bar.action == NULL) return 0;
  KiwiGtkOutputBar *bar = &presentation->output_bar;
  GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(bar->popover));
  if (surface == NULL || !gdk_surface_get_mapped(surface) || !GDK_IS_POPUP(surface)) return bar->height;
  int bottom = gdk_popup_get_position_y(GDK_POPUP(surface)) + gdk_surface_get_height(surface);
  return MAX(bar->height, bottom - bar->anchor_y);
}

void kiwi_gtk_terminal_output_bar_update(KiwiGtkTerminalPresentation *presentation,
                                        const char *command, const char *query,
                                        const char *status, int filter) {
  if (presentation == NULL) return;
  KiwiGtkOutputBar *bar = &presentation->output_bar;
  if (bar->popover == NULL) return;
  bar->updating = TRUE;
  gtk_label_set_text(bar->command, command);
  gtk_label_set_text(bar->status, status);
  if (g_strcmp0(query, gtk_editable_get_text(GTK_EDITABLE(bar->entry))) != 0)
    gtk_editable_set_text(GTK_EDITABLE(bar->entry), query);
  gtk_toggle_button_set_active(bar->filter, filter != 0);
  bar->updating = FALSE;
}

void kiwi_gtk_terminal_output_bar_focus(KiwiGtkTerminalPresentation *presentation, int entry) {
  if (presentation == NULL || presentation->output_bar.popover == NULL) return;
  gtk_widget_grab_focus(entry ? GTK_WIDGET(presentation->output_bar.entry)
                             : GTK_WIDGET(presentation->terminal));
}

void kiwi_gtk_terminal_output_bar_hide(KiwiGtkTerminalPresentation *presentation) {
  if (presentation == NULL || presentation->output_bar.popover == NULL) return;
  KiwiGtkOutputBar *bar = &presentation->output_bar;
  if (bar->action == NULL) return;
  bar->action = NULL;
  bar->preedit = FALSE;
  gtk_popover_popdown(bar->popover);
  gtk_widget_grab_focus(GTK_WIDGET(presentation->terminal));
}

enum { KIWI_CHROME_SCROLLBAR = 1, KIWI_CHROME_VERTICAL, KIWI_CHROME_HORIZONTAL, KIWI_CHROME_HINT };

static void kiwi_gtk_chrome_destroy(gpointer userdata) {
  KiwiGtkChromeControl *control = userdata;
  control->callback = NULL;
  gtk_widget_unparent(GTK_WIDGET(control->popover));
  g_free(control);
}

static void kiwi_gtk_chrome_value(GtkAdjustment *adjustment, gpointer userdata) {
  KiwiGtkChromeControl *control = userdata;
  if (!control->updating && control->callback)
    control->callback(control->kind, control->id, 0, gtk_adjustment_get_value(adjustment), 0);
}

static void kiwi_gtk_chrome_click(GtkButton *button, gpointer userdata) {
  (void)button;
  KiwiGtkChromeControl *control = userdata;
  if (control->callback) control->callback(control->kind, control->id, 0, 0, 0);
}

static gboolean kiwi_gtk_chrome_wheel(GtkEventControllerScroll *scroll, double dx, double dy, gpointer userdata) {
  KiwiGtkChromeControl *control = userdata;
  if (dy == 0 || fabs(dx) > fabs(dy) || !control->callback) return FALSE;
  GdkModifierType state = gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(scroll));
  GdkModifierType mask = GDK_CONTROL_MASK | GDK_SHIFT_MASK | GDK_ALT_MASK |
      GDK_SUPER_MASK | GDK_META_MASK | GDK_HYPER_MASK;
  return (state & mask) == GDK_CONTROL_MASK &&
      control->callback(control->kind, control->id, 5, -dy,
                        gtk_event_controller_scroll_get_unit(scroll) == GDK_SCROLL_UNIT_SURFACE);
}

static void kiwi_gtk_chrome_drag_begin(GtkGestureDrag *gesture, double x, double y, gpointer userdata) {
  (void)x;
  (void)y;
  KiwiGtkChromeControl *control = userdata;
  control->drag_x = control->position.x + control->position.width / 2.0;
  control->drag_y = control->position.y + control->position.height / 2.0;
  if (control->callback)
    control->callback(control->kind, control->id, 1, control->drag_x, control->drag_y);
  gtk_gesture_set_state(GTK_GESTURE(gesture), GTK_EVENT_SEQUENCE_CLAIMED);
}

static void kiwi_gtk_chrome_drag_update(GtkGestureDrag *gesture, double x, double y, gpointer userdata) {
  (void)gesture;
  KiwiGtkChromeControl *control = userdata;
  if (control->callback)
    control->callback(control->kind, control->id, 2, control->drag_x + x, control->drag_y + y);
}

static void kiwi_gtk_chrome_drag_end(GtkGestureDrag *gesture, double x, double y, gpointer userdata) {
  (void)gesture;
  KiwiGtkChromeControl *control = userdata;
  if (control->callback)
    control->callback(control->kind, control->id, 3, control->drag_x + x, control->drag_y + y);
}

static void kiwi_gtk_chrome_drag_cancel(GtkGesture *gesture, GdkEventSequence *sequence, gpointer userdata) {
  (void)gesture;
  (void)sequence;
  KiwiGtkChromeControl *control = userdata;
  if (control->callback) control->callback(control->kind, control->id, 4, 0, 0);
}

static KiwiGtkChromeControl *kiwi_gtk_chrome_create(KiwiGtkTerminalPresentation *presentation,
                                                  int kind, int id) {
  KiwiGtkChromeControl *control = g_new0(KiwiGtkChromeControl, 1);
  control->kind = kind;
  control->id = id;
  control->popover = GTK_POPOVER(gtk_popover_new());
  gtk_widget_add_css_class(GTK_WIDGET(control->popover), "kiwi-workspace-chrome");
  gtk_popover_set_has_arrow(control->popover, FALSE);
  gtk_popover_set_autohide(control->popover, FALSE);
  gtk_popover_set_position(control->popover, GTK_POS_BOTTOM);
  /* The terminal retains keyboard navigation while these controls handle pointer input. */
  gtk_widget_set_can_focus(GTK_WIDGET(control->popover), FALSE);
  gtk_widget_set_parent(GTK_WIDGET(control->popover), presentation->content);

  if (kind == KIWI_CHROME_SCROLLBAR) {
    control->adjustment = gtk_adjustment_new(0, 0, 1, 1, 1, 1);
    control->widget = gtk_scrollbar_new(GTK_ORIENTATION_VERTICAL, control->adjustment);
    gtk_accessible_update_property(GTK_ACCESSIBLE(control->widget),
                                   GTK_ACCESSIBLE_PROPERTY_LABEL, "Terminal scrollback", -1);
    g_signal_connect(control->adjustment, "value-changed", G_CALLBACK(kiwi_gtk_chrome_value), control);
  } else if (kind == KIWI_CHROME_HINT) {
    control->widget = gtk_button_new();
    gtk_widget_add_css_class(control->widget, "kiwi-link-hint");
    g_signal_connect(control->widget, "clicked", G_CALLBACK(kiwi_gtk_chrome_click), control);
  } else {
    gboolean vertical = kind == KIWI_CHROME_VERTICAL;
    GtkWidget *box = gtk_box_new(vertical ? GTK_ORIENTATION_HORIZONTAL : GTK_ORIENTATION_VERTICAL, 0);
    GtkWidget *line = gtk_separator_new(vertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL);
    if (vertical) gtk_widget_set_halign(line, GTK_ALIGN_CENTER);
    else gtk_widget_set_valign(line, GTK_ALIGN_CENTER);
    gtk_widget_set_hexpand(line, TRUE);
    gtk_widget_set_vexpand(line, TRUE);
    gtk_box_append(GTK_BOX(box), line);
    gtk_widget_add_css_class(box, "kiwi-split-divider");
    control->widget = box;
    gtk_widget_set_cursor_from_name(box, vertical ? "col-resize" : "row-resize");
    GtkGesture *drag = gtk_gesture_drag_new();
    g_signal_connect(drag, "drag-begin", G_CALLBACK(kiwi_gtk_chrome_drag_begin), control);
    g_signal_connect(drag, "drag-update", G_CALLBACK(kiwi_gtk_chrome_drag_update), control);
    g_signal_connect(drag, "drag-end", G_CALLBACK(kiwi_gtk_chrome_drag_end), control);
    g_signal_connect(drag, "cancel", G_CALLBACK(kiwi_gtk_chrome_drag_cancel), control);
    gtk_widget_add_controller(box, GTK_EVENT_CONTROLLER(drag));
  }
  gtk_widget_set_focus_on_click(control->widget, FALSE);
  gtk_popover_set_child(control->popover, control->widget);
  GtkEventController *scroll = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
  gtk_event_controller_set_propagation_phase(scroll, GTK_PHASE_CAPTURE);
  g_signal_connect(scroll, "scroll", G_CALLBACK(kiwi_gtk_chrome_wheel), control);
  gtk_widget_add_controller(control->widget, scroll);
  return control;
}

void kiwi_gtk_terminal_workspace_chrome(KiwiGtkTerminalPresentation *presentation,
                                      const KiwiGtkChromeItem *items, int count, KiwiGtkChromeAction callback) {
  if (!presentation) return;
  if (count == 0 || !gtk_widget_get_mapped(presentation->content)) {
    if (presentation->chrome) g_hash_table_remove_all(presentation->chrome);
    return;
  }
  GdkDisplay *display = gtk_widget_get_display(presentation->content);
  if (!g_object_get_data(G_OBJECT(display), "kiwi-workspace-chrome-css")) {
    GtkCssProvider *provider = gtk_css_provider_new();
    gtk_css_provider_load_from_string(provider,
        "popover.kiwi-workspace-chrome > contents { padding: 0; margin: 0; border: 0;"
        " border-radius: 0; box-shadow: none; background: transparent; }"
        "popover.kiwi-workspace-chrome scrollbar { background: transparent; padding: 0; margin: 0; }"
        "popover.kiwi-workspace-chrome scrollbar trough { background: alpha(#8a94a6, 0.16); }"
        "popover.kiwi-workspace-chrome scrollbar slider { background: alpha(#d8dee9, 0.64);"
        " min-width: 6px; min-height: 24px; }"
        "popover.kiwi-workspace-chrome scrollbar slider:hover { background: #d8dee9; }"
        ".kiwi-split-divider separator { background: alpha(#d8dee9, 0.30); }"
        ".kiwi-split-divider:hover separator { background: alpha(#d8dee9, 0.65); }"
        "button.kiwi-link-hint { min-width: 0; min-height: 0; padding: 0; border: 0;"
        " border-radius: 3px; font: bold 10px monospace;"
        " background: #eacc78; color: #22232a; }"
        "button.kiwi-link-hint:hover, button.kiwi-link-hint.suggested-action {"
        " background: #8edbe6; color: #22232a; }");
    gtk_style_context_add_provider_for_display(display, GTK_STYLE_PROVIDER(provider),
                                               GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_set_data(G_OBJECT(display), "kiwi-workspace-chrome-css", GINT_TO_POINTER(1));
    g_object_unref(provider);
  }
  if (!presentation->chrome) {
    presentation->chrome = g_hash_table_new_full(g_direct_hash, g_direct_equal, NULL, kiwi_gtk_chrome_destroy);
  }
  GHashTableIter iterator;
  gpointer value;
  g_hash_table_iter_init(&iterator, presentation->chrome);
  while (g_hash_table_iter_next(&iterator, NULL, &value)) ((KiwiGtkChromeControl *)value)->seen = FALSE;
  for (int i = 0; i < count; i++) {
    const KiwiGtkChromeItem *item = &items[i];
    gpointer key = GUINT_TO_POINTER(((guint)item->id << 3) | item->kind);
    KiwiGtkChromeControl *control = g_hash_table_lookup(presentation->chrome, key);
    if (!control) {
      control = kiwi_gtk_chrome_create(presentation, item->kind, item->id);
      g_hash_table_insert(presentation->chrome, key, control);
    }
    control->seen = TRUE;
    control->callback = callback;
    if (control->adjustment &&
        (gtk_adjustment_get_value(control->adjustment) != item->value ||
         gtk_adjustment_get_upper(control->adjustment) != item->upper ||
         gtk_adjustment_get_page_size(control->adjustment) != item->page)) {
      control->updating = TRUE;
      gtk_adjustment_configure(control->adjustment, item->value, 0, item->upper, 1,
                               MAX(1, item->page - 1), item->page);
      control->updating = FALSE;
    } else if (item->kind == KIWI_CHROME_HINT) {
      GtkButton *button = GTK_BUTTON(control->widget);
      if (g_strcmp0(gtk_button_get_label(button), item->label) != 0) gtk_button_set_label(button, item->label);
      if (item->value) gtk_widget_add_css_class(control->widget, "suggested-action");
      else gtk_widget_remove_css_class(control->widget, "suggested-action");
    }
    GdkRectangle position = { item->x, item->y, item->width, item->height };
    if (!gdk_rectangle_equal(&control->position, &position)) {
      control->position = position;
      GdkRectangle anchor = { item->x, item->y - 1, item->width, 1 };
      gtk_widget_set_size_request(control->widget, item->width, item->height);
      gtk_popover_set_pointing_to(control->popover, &anchor);
      if (!gtk_widget_get_visible(GTK_WIDGET(control->popover))) gtk_popover_popup(control->popover);
      gtk_popover_present(control->popover);
    }
  }
  g_hash_table_iter_init(&iterator, presentation->chrome);
  while (g_hash_table_iter_next(&iterator, NULL, &value)) {
    if (!((KiwiGtkChromeControl *)value)->seen) g_hash_table_iter_remove(&iterator);
  }
}

static void kiwi_gtk_clipboard_toast_input(GdkSurface *surface, int width, int height, gpointer data) {
  (void)width;
  (void)height;
  (void)data;
  cairo_region_t *empty = cairo_region_create();
  gdk_surface_set_input_region(surface, empty);
  cairo_region_destroy(empty);
}

static void kiwi_gtk_clipboard_toast_hidden(GObject *object, GParamSpec *spec, gpointer data) {
  (void)spec;
  GtkRevealer *revealer = GTK_REVEALER(object);
  if (!gtk_revealer_get_reveal_child(revealer) && !gtk_revealer_get_child_revealed(revealer))
    gtk_popover_popdown(GTK_POPOVER(data));
}

static gboolean kiwi_gtk_clipboard_toast_expire(gpointer userdata) {
  KiwiGtkTerminalPresentation *presentation = userdata;
  presentation->clipboard_timeout = 0;
  gtk_revealer_set_reveal_child(presentation->clipboard_revealer, FALSE);
  if (!gtk_revealer_get_child_revealed(presentation->clipboard_revealer))
    gtk_popover_popdown(presentation->clipboard_toast);
  return G_SOURCE_REMOVE;
}

void kiwi_gtk_terminal_clipboard_toast(KiwiGtkTerminalPresentation *presentation, int action) {
  if (!presentation) return;
  g_clear_handle_id(&presentation->clipboard_timeout, g_source_remove);
  if (action == 0) {
    if (presentation->clipboard_toast) {
      gtk_revealer_set_reveal_child(presentation->clipboard_revealer, FALSE);
      gtk_popover_popdown(presentation->clipboard_toast);
    }
    return;
  }
  GtkWidget *parent = presentation->content;
  if (!gtk_widget_get_mapped(parent)) return;
  if (!presentation->clipboard_toast) {
    GdkDisplay *display = gtk_widget_get_display(parent);
    if (!g_object_get_data(G_OBJECT(display), "kiwi-clipboard-toast-css")) {
      GtkCssProvider *style = gtk_css_provider_new();
      gtk_css_provider_load_from_string(style,
          "popover.kiwi-clipboard-toast > contents { background: transparent; box-shadow: none;"
          " border: 0; padding: 0; }"
          "label.kiwi-clipboard-feedback { background: #383c44; color: white; border-radius: 24px;"
          " padding: 10px 18px; font-weight: bold; }");
      gtk_style_context_add_provider_for_display(display, GTK_STYLE_PROVIDER(style), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
      g_object_unref(style);
      g_object_set_data(G_OBJECT(display), "kiwi-clipboard-toast-css", GINT_TO_POINTER(1));
    }
    GtkWidget *popup = gtk_popover_new();
    GtkWidget *revealer = gtk_revealer_new();
    GtkWidget *label = gtk_label_new(NULL);
    presentation->clipboard_toast = GTK_POPOVER(popup);
    presentation->clipboard_revealer = GTK_REVEALER(revealer);
    presentation->clipboard_label = GTK_LABEL(label);
    gtk_widget_add_css_class(popup, "kiwi-clipboard-toast");
    gtk_widget_add_css_class(label, "kiwi-clipboard-feedback");
    gtk_widget_set_can_focus(popup, FALSE);
    gtk_widget_set_can_target(popup, FALSE);
    gtk_popover_set_has_arrow(GTK_POPOVER(popup), FALSE);
    gtk_popover_set_autohide(GTK_POPOVER(popup), FALSE);
    gtk_popover_set_position(GTK_POPOVER(popup), GTK_POS_TOP);
    gtk_popover_set_child(GTK_POPOVER(popup), revealer);
    gtk_revealer_set_child(GTK_REVEALER(revealer), label);
    gtk_revealer_set_transition_type(GTK_REVEALER(revealer), GTK_REVEALER_TRANSITION_TYPE_CROSSFADE);
    gtk_revealer_set_transition_duration(GTK_REVEALER(revealer), 160);
    g_signal_connect(revealer, "notify::child-revealed", G_CALLBACK(kiwi_gtk_clipboard_toast_hidden), popup);
    gtk_widget_set_parent(popup, parent);
    gtk_widget_realize(popup);
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(popup));
    g_signal_connect_after(surface, "layout", G_CALLBACK(kiwi_gtk_clipboard_toast_input), NULL);
  }
  GtkPopover *popup = presentation->clipboard_toast;
  int width = gtk_widget_get_width(parent), height = gtk_widget_get_height(parent);
  int left = presentation->workspace_tab_edge == GTK_POS_LEFT ? presentation->workspace_tab_extent : 0;
  int right = presentation->workspace_tab_edge == GTK_POS_RIGHT ? presentation->workspace_tab_extent : 0;
  int bottom = presentation->workspace_tab_edge == GTK_POS_BOTTOM ? presentation->workspace_tab_extent : 0;
  GdkRectangle anchor = { (width + left - right) / 2, MAX(0, height - bottom - 16), 1, 1 };
  gtk_label_set_text(presentation->clipboard_label, action == 1 ? "Copied to clipboard" : "Pasted from clipboard");
  gtk_popover_set_pointing_to(popup, &anchor);
  gtk_popover_popup(popup);
  gtk_popover_present(popup);
  gtk_revealer_set_reveal_child(presentation->clipboard_revealer, TRUE);
  presentation->clipboard_timeout = g_timeout_add(1700, kiwi_gtk_clipboard_toast_expire, presentation);
}

void kiwi_gtk_terminal_workspace_tabs(KiwiGtkTerminalPresentation *presentation,
                                      const KiwiGtkWorkspaceTab *tabs, uint32_t count, uint32_t selected,
                                      int edge, int thickness, uint32_t window, KiwiGtkTabAction action) {
  if (!presentation || !action || !tabs || count == 0 || count > 32 || thickness <= 0 ||
      edge < GTK_POS_LEFT || edge > GTK_POS_BOTTOM || !gtk_widget_get_mapped(presentation->content)) return;
  if (!presentation->workspace_tabs)
    presentation->workspace_tabs = kiwi_gtk_workspace_tabs_new(presentation->content);
  presentation->workspace_tab_edge = edge;
  presentation->workspace_tab_extent = thickness;
  kiwi_gtk_workspace_tabs_sync(presentation->workspace_tabs, tabs, count, selected, edge, thickness, window, action);
}

static void kiwi_gtk_terminal_presentation_dispose(
    KiwiGtkTerminalPresentation *presentation) {
  if (presentation == NULL) return;
  g_clear_pointer(&presentation->workspace_tabs, kiwi_gtk_workspace_tabs_destroy);
  g_clear_handle_id(&presentation->clipboard_timeout, g_source_remove);
  if (presentation->clipboard_toast) {
    gtk_widget_unparent(GTK_WIDGET(presentation->clipboard_toast));
    presentation->clipboard_toast = NULL;
  }
  g_clear_pointer(&presentation->chrome, g_hash_table_unref);
  if (presentation->output_bar.popover != NULL) {
    presentation->output_bar.action = NULL;
    gtk_widget_unparent(GTK_WIDGET(presentation->output_bar.popover));
    presentation->output_bar.popover = NULL;
  }
  kiwi_gtk_terminal_progress_stop(presentation);
  kiwi_gtk_gl_presentation_prepare_destroy(presentation->gl_presentation);
}

static void kiwi_gtk_terminal_presentation_destroy(
    KiwiGtkTerminalPresentation *presentation) {
  if (presentation == NULL) return;
  kiwi_gtk_gl_presentation_destroy(presentation->gl_presentation);
  presentation->gl_presentation = NULL;
  g_string_free(presentation->filtered_commit, TRUE);
  g_hash_table_unref(presentation->reported_keys);
  g_queue_clear_full(&presentation->key_events, (GDestroyNotify)gdk_event_unref);
  g_free(presentation);
}

static void kiwi_gtk_terminal_mapped(GtkWidget *widget, gpointer userdata) {
  KiwiGtkTerminalPresentation *presentation = userdata;
  presentation->im_caret.width = 0;
  if (presentation->focus_when_mapped && presentation->tab_page != NULL &&
      adw_tab_page_get_selected(presentation->tab_page) && gtk_widget_get_mapped(widget)) {
    presentation->focus_when_mapped = !gtk_widget_grab_focus(widget);
  }
}

static GdkContentProvider *kiwi_gtk_pane_drag_prepare(GtkDragSource *source, double x, double y, gpointer data) {
  KiwiGtkHost *host = data;
  GdkModifierType state = gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(source));
  if (!host->pane_drag || (state & (GDK_ALT_MASK | GDK_CONTROL_MASK)) != (GDK_ALT_MASK | GDK_CONTROL_MASK))
    return NULL;
  host->drag_pane = host->pane_drag(KIWI_GTK_PANE_PREPARE, 0, 0, x, y);
  if (!host->drag_pane) return NULL;
  return gdk_content_provider_new_typed(G_TYPE_UINT, host->drag_pane);
}

static void kiwi_gtk_pane_drag_begin(GtkDragSource *source, GdkDrag *drag, gpointer data) {
  (void)source;
  KiwiGtkHost *host = data;
  g_object_set_data(G_OBJECT(drag), "kiwi-window", GUINT_TO_POINTER(host->drag_window));
  g_object_set_data(G_OBJECT(drag), "kiwi-pane", GUINT_TO_POINTER(host->drag_pane));
}

static GdkDragAction kiwi_gtk_pane_drag_action(GtkWidget *terminal) {
#ifdef GDK_WINDOWING_X11
  /* GDK maps Ctrl to XdndActionCopy. Kiwi moves the pane itself after a
   * local drop, so XDND only transports the drop and never deletes data. */
  if (GDK_IS_X11_DISPLAY(gtk_widget_get_display(terminal))) return GDK_ACTION_COPY;
#else
  (void)terminal;
#endif
  return GDK_ACTION_MOVE;
}

static uint32_t kiwi_gtk_pane_drop(GtkDropTarget *target, KiwiGtkHost *host, int phase, double x, double y) {
  GdkDrop *drop = gtk_drop_target_get_current_drop(target);
  GdkDrag *drag = drop ? gdk_drop_get_drag(drop) : NULL;
  /* Only a local Kiwi drag has both in-process identifiers. */
  if (!drag || !host->pane_drag) return 0;
  uint32_t source = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(drag), "kiwi-window"));
  uint32_t pane = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(drag), "kiwi-pane"));
  if (!source || !pane || !host->pane_drag(phase, source, pane, x, y)) return 0;
  if (phase == KIWI_GTK_PANE_DROP && source != host->drag_window) {
    GtkEventController *controller = GTK_EVENT_CONTROLLER(target);
    GtkWidget *terminal = gtk_event_controller_get_widget(controller);
    gtk_widget_grab_focus(terminal);
    gdk_toplevel_focus(GDK_TOPLEVEL(host->surface),
                       gtk_event_controller_get_current_event_time(controller));
  }
  return 1;
}

static GdkDragAction kiwi_gtk_pane_drop_motion(GtkDropTarget *target, double x, double y, gpointer data) {
  return kiwi_gtk_pane_drop(target, data, KIWI_GTK_PANE_MOTION, x, y)
      ? gtk_drop_target_get_actions(target) : 0;
}

static void kiwi_gtk_pane_drop_leave(GtkDropTarget *target, gpointer data) {
  (void)target;
  KiwiGtkHost *host = data;
  if (host->pane_drag) host->pane_drag(KIWI_GTK_PANE_LEAVE, 0, 0, 0, 0);
}

static gboolean kiwi_gtk_pane_drop_commit(GtkDropTarget *target, const GValue *value, double x, double y, gpointer data) {
  if (!G_VALUE_HOLDS_UINT(value)) return FALSE;
  return kiwi_gtk_pane_drop(target, data, KIWI_GTK_PANE_DROP, x, y) != 0;
}

void kiwi_gtk_host_set_pane_drag(KiwiGtkHost *host, uint32_t window, KiwiGtkPaneDragCallback callback) {
  if (!host || !host->primary_presentation) return;
  if (!callback) {
    host->pane_drag = NULL;
    return;
  }
  if (host->drag_window != 0) return;
  host->pane_drag = callback;
  host->drag_window = window;
  GtkWidget *terminal = GTK_WIDGET(host->primary_presentation->terminal);
  GdkDragAction action = kiwi_gtk_pane_drag_action(terminal);
  GtkDragSource *source = gtk_drag_source_new();
  /* X11's GDK drag grab handles pointer events. The terminal receives Escape. */
  if (action == GDK_ACTION_COPY) host->pane_drag_source = source;
  gtk_drag_source_set_actions(source, action);
  g_signal_connect(source, "prepare", G_CALLBACK(kiwi_gtk_pane_drag_prepare), host);
  g_signal_connect(source, "drag-begin", G_CALLBACK(kiwi_gtk_pane_drag_begin), host);
  gtk_widget_add_controller(terminal, GTK_EVENT_CONTROLLER(source));
  GtkDropTarget *target = gtk_drop_target_new(G_TYPE_UINT, action);
  g_signal_connect(target, "enter", G_CALLBACK(kiwi_gtk_pane_drop_motion), host);
  g_signal_connect(target, "motion", G_CALLBACK(kiwi_gtk_pane_drop_motion), host);
  g_signal_connect(target, "leave", G_CALLBACK(kiwi_gtk_pane_drop_leave), host);
  g_signal_connect(target, "drop", G_CALLBACK(kiwi_gtk_pane_drop_commit), host);
  gtk_widget_add_controller(terminal, GTK_EVENT_CONTROLLER(target));
}

static KiwiGtkTerminalPresentation *kiwi_gtk_terminal_presentation_new(
    KiwiGtkHost *host, const KiwiGtkCallbacks *callbacks) {
  if (host == NULL || callbacks == NULL) return NULL;
  KiwiGtkTerminalPresentation *presentation = g_new0(KiwiGtkTerminalPresentation, 1);
  presentation->host = host;
  presentation->callbacks = *callbacks;
  presentation->filtered_commit = g_string_new(NULL);
  presentation->reported_keys = g_hash_table_new(g_direct_hash, g_direct_equal);
  presentation->content = gtk_overlay_new();
  presentation->progress = GTK_PROGRESS_BAR(gtk_progress_bar_new());
  presentation->terminal = KIWI_GTK_TERMINAL(
      g_object_new(KIWI_TYPE_GTK_TERMINAL, NULL));
  g_signal_connect(presentation->terminal, "map",
                   G_CALLBACK(kiwi_gtk_terminal_mapped), presentation);
  gtk_widget_set_hexpand(presentation->content, TRUE);
  gtk_widget_set_vexpand(presentation->content, TRUE);
  gtk_widget_set_hexpand(GTK_WIDGET(presentation->terminal), TRUE);
  gtk_widget_set_vexpand(GTK_WIDGET(presentation->terminal), TRUE);
  gtk_overlay_set_child(GTK_OVERLAY(presentation->content),
                        GTK_WIDGET(presentation->terminal));
  gtk_widget_set_halign(GTK_WIDGET(presentation->progress), GTK_ALIGN_FILL);
  gtk_widget_set_valign(GTK_WIDGET(presentation->progress), GTK_ALIGN_START);
  gtk_widget_set_margin_start(GTK_WIDGET(presentation->progress), 12);
  gtk_widget_set_margin_end(GTK_WIDGET(presentation->progress), 12);
  gtk_widget_set_margin_top(GTK_WIDGET(presentation->progress), 8);
  gtk_widget_set_can_target(GTK_WIDGET(presentation->progress), FALSE);
  gtk_widget_set_focusable(GTK_WIDGET(presentation->progress), FALSE);
  gtk_widget_add_css_class(GTK_WIDGET(presentation->progress), "osd");
  gtk_widget_set_visible(GTK_WIDGET(presentation->progress), FALSE);
  gtk_overlay_add_overlay(GTK_OVERLAY(presentation->content),
                          GTK_WIDGET(presentation->progress));
  /* GtkWidget has no width/height GObject properties. Observe its actual
   * allocation virtual method instead of notifications that never arrive. */
  g_signal_connect(presentation->terminal, "terminal-resized",
                   G_CALLBACK(kiwi_gtk_resize), presentation);

  GtkEventController *key = gtk_event_controller_legacy_new();
  gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(key), GTK_PHASE_CAPTURE);
  g_signal_connect(key, "event", G_CALLBACK(kiwi_gtk_key_event), presentation);
  gtk_widget_add_controller(GTK_WIDGET(presentation->terminal),
                            GTK_EVENT_CONTROLLER(key));

  GtkEventControllerKey *im_key = GTK_EVENT_CONTROLLER_KEY(gtk_event_controller_key_new());
  GtkIMContext *im_context = gtk_im_multicontext_new();
  gtk_im_context_set_client_widget(im_context, GTK_WIDGET(presentation->terminal));
  g_signal_connect(im_context, "commit", G_CALLBACK(kiwi_gtk_im_commit), presentation);
  g_signal_connect(im_context, "preedit-changed", G_CALLBACK(kiwi_gtk_im_preedit_changed),
                   presentation);
  gtk_event_controller_key_set_im_context(im_key, im_context);
  presentation->im_context = gtk_event_controller_key_get_im_context(im_key);
  g_object_unref(im_context);
  gtk_widget_add_controller(GTK_WIDGET(presentation->terminal),
                            GTK_EVENT_CONTROLLER(im_key));

  GtkEventController *focus = gtk_event_controller_focus_new();
  g_signal_connect(focus, "enter", G_CALLBACK(kiwi_gtk_focus_enter), presentation);
  g_signal_connect(focus, "leave", G_CALLBACK(kiwi_gtk_focus_leave), presentation);
  gtk_widget_add_controller(GTK_WIDGET(presentation->terminal), focus);
  GtkEventController *motion = gtk_event_controller_motion_new();
  g_signal_connect(motion, "enter", G_CALLBACK(kiwi_gtk_pointer_enter), presentation);
  g_signal_connect(motion, "leave", G_CALLBACK(kiwi_gtk_pointer_leave), presentation);
  g_signal_connect(motion, "motion", G_CALLBACK(kiwi_gtk_motion), presentation);
  gtk_widget_add_controller(GTK_WIDGET(presentation->terminal), motion);
  GtkGesture *click = gtk_gesture_click_new();
  gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click), 0);
  g_signal_connect(click, "pressed", G_CALLBACK(kiwi_gtk_click_pressed), presentation);
  g_signal_connect(click, "released", G_CALLBACK(kiwi_gtk_click_released), presentation);
  gtk_widget_add_controller(GTK_WIDGET(presentation->terminal), GTK_EVENT_CONTROLLER(click));
  GtkEventController *scroll = gtk_event_controller_scroll_new(
      GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
  g_signal_connect(scroll, "scroll", G_CALLBACK(kiwi_gtk_scroll), presentation);
  gtk_widget_add_controller(GTK_WIDGET(presentation->terminal), scroll);
  return presentation;
}

static void kiwi_gtk_native_tab_selected(GObject *object, GParamSpec *parameter,
                                         gpointer userdata) {
  (void)object;
  (void)parameter;
  KiwiGtkTerminalPresentation *presentation = userdata;
  if (presentation != NULL && presentation->tab_page != NULL &&
      adw_tab_page_get_selected(presentation->tab_page)) {
    const char *title = adw_tab_page_get_title(presentation->tab_page);
    if (presentation->host != NULL && presentation->host->window != NULL &&
        title != NULL) {
      gtk_window_set_title(GTK_WINDOW(presentation->host->window), title);
    }
    presentation->focus_when_mapped = TRUE;
    kiwi_gtk_terminal_mapped(GTK_WIDGET(presentation->terminal), presentation);
  } else if (presentation != NULL) {
    presentation->focus_when_mapped = FALSE;
  }
}

static KiwiGtkTerminalPresentation *kiwi_gtk_native_tab_presentation(
    KiwiGtkHost *host, AdwTabPage *page) {
  if (host == NULL || host->presentations == NULL || page == NULL) return NULL;
  for (guint index = 0; index < host->presentations->len; index += 1) {
    KiwiGtkTerminalPresentation *presentation =
        g_ptr_array_index(host->presentations, index);
    if (presentation->tab_page == page) return presentation;
  }
  return NULL;
}

static gboolean kiwi_gtk_native_tab_close_requested(
    AdwTabView *view, AdwTabPage *page, gpointer userdata) {
  KiwiGtkHost *host = userdata;
  KiwiGtkTerminalPresentation *presentation =
      kiwi_gtk_native_tab_presentation(host, page);
  if (presentation == NULL) return TRUE;
  if (host->native_tab_programmatic_close == presentation) return FALSE;
  if (host->native_tab_close == NULL) {
    kiwi_gtk_set_error("GTK native tab close needs an application lifecycle handler");
    return TRUE;
  }
  host->native_tab_close_request = presentation;
  (void)host->native_tab_close(host->native_tab_close_userdata, presentation);
  if (host->native_tab_close_request == presentation) {
    host->native_tab_close_request = NULL;
  }
  (void)view;
  return TRUE;
}

static int kiwi_gtk_native_tab_attach(KiwiGtkHost *host,
                                      KiwiGtkTerminalPresentation *presentation,
                                      const char *title) {
  if (host == NULL || host->tab_view == NULL || presentation == NULL ||
      presentation->content == NULL || title == NULL || title[0] == '\0' ||
      !g_utf8_validate(title, -1, NULL)) {
    kiwi_gtk_set_error("GTK native tab needs a terminal presentation and valid title");
    return 0;
  }
  presentation->tab_page = adw_tab_view_append(host->tab_view, presentation->content);
  if (presentation->tab_page == NULL) {
    kiwi_gtk_set_error("GTK native tab could not attach a terminal presentation");
    return 0;
  }
  adw_tab_page_set_title(presentation->tab_page, title);
  g_signal_connect(presentation->tab_page, "notify::selected",
                   G_CALLBACK(kiwi_gtk_native_tab_selected), presentation);
  if (host->presentations == NULL) host->presentations = g_ptr_array_new();
  g_ptr_array_add(host->presentations, presentation);
  return 1;
}

static int kiwi_gtk_host_enable_native_tab_container(KiwiGtkHost *host,
                                                       const char *title) {
  if (host == NULL || host->primary_presentation == NULL || host->window == NULL) {
    kiwi_gtk_set_error("GTK native tabs need a live application window");
    return 0;
  }
  if (host->tab_view != NULL) return 1;
  if (title == NULL || title[0] == '\0' || !g_utf8_validate(title, -1, NULL)) {
    kiwi_gtk_set_error("GTK native tabs need a valid initial title");
    return 0;
  }

  host->tab_view = ADW_TAB_VIEW(adw_tab_view_new());
  host->tab_bar = ADW_TAB_BAR(adw_tab_bar_new());
  host->tab_root = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  gtk_widget_set_hexpand(GTK_WIDGET(host->tab_view), TRUE);
  gtk_widget_set_vexpand(GTK_WIDGET(host->tab_view), TRUE);
  adw_tab_bar_set_view(host->tab_bar, host->tab_view);
  adw_tab_bar_set_autohide(host->tab_bar, FALSE);
  g_signal_connect(host->tab_view, "close-page",
                   G_CALLBACK(kiwi_gtk_native_tab_close_requested), host);
  gtk_box_append(GTK_BOX(host->tab_root), GTK_WIDGET(host->tab_bar));
  gtk_box_append(GTK_BOX(host->tab_root), GTK_WIDGET(host->tab_view));

  /* GtkWindow owns the existing presentation. Retain it over the reparent so
   * its PTY/input/GL state is never reconstructed merely to add tab chrome. */
  g_object_ref(host->primary_presentation->content);
  gtk_window_set_child(GTK_WINDOW(host->window), NULL);
  if (!kiwi_gtk_native_tab_attach(host, host->primary_presentation, title)) {
    gtk_window_set_child(GTK_WINDOW(host->window), host->primary_presentation->content);
    g_object_unref(host->primary_presentation->content);
    g_object_unref(host->tab_root);
    host->tab_root = NULL;
    host->tab_view = NULL;
    host->tab_bar = NULL;
    return 0;
  }
  /* The first page becomes selected during append, before our selected
   * notification is connected. Reparenting cleared its previous focus; the
   * selected page may not be mapped until GTK's next allocation. */
  host->primary_presentation->focus_when_mapped = TRUE;
  gtk_window_set_child(GTK_WINDOW(host->window), host->tab_root);
  g_object_unref(host->primary_presentation->content);
  kiwi_gtk_terminal_mapped(GTK_WIDGET(host->primary_presentation->terminal),
                           host->primary_presentation);
  return 1;
}

int kiwi_gtk_host_native_tab_probe(KiwiGtkHost *host) {
  if (!kiwi_gtk_host_enable_native_tab_container(host, "Kiwi terminal 1")) return 0;
  if (host->presentations == NULL || host->presentations->len != 1) {
    kiwi_gtk_set_error("GTK native tab probe has an invalid initial page");
    return 0;
  }
  KiwiGtkTerminalPresentation *second = kiwi_gtk_terminal_presentation_new(
      host, &host->primary_presentation->callbacks);
  if (second == NULL || !kiwi_gtk_terminal_presentation_enable_gl_renderer(second) ||
      !kiwi_gtk_native_tab_attach(host, second, "Kiwi terminal 2")) {
    kiwi_gtk_terminal_presentation_destroy(second);
    if (second != NULL && host->presentations != NULL) {
      g_ptr_array_remove(host->presentations, second);
    }
    kiwi_gtk_set_error("GTK native tab probe could not create a second terminal presentation");
    return 0;
  }
  adw_tab_view_set_selected_page(host->tab_view, second->tab_page);
  return host->presentations->len == 2 &&
      adw_tab_view_get_selected_page(host->tab_view) == second->tab_page;
}

uint32_t kiwi_gtk_host_native_tab_count(const KiwiGtkHost *host) {
  return host == NULL || host->presentations == NULL ? 0 : host->presentations->len;
}

int kiwi_gtk_host_enable_native_tabs(KiwiGtkHost *host, const char *title) {
  return kiwi_gtk_host_enable_native_tab_container(host, title);
}

KiwiGtkTerminalPresentation *kiwi_gtk_host_primary_presentation(
    KiwiGtkHost *host) {
  return host == NULL ? NULL : host->primary_presentation;
}

KiwiGtkTerminalPresentation *kiwi_gtk_host_native_tab_new(
    KiwiGtkHost *host, const char *title, const KiwiGtkCallbacks *callbacks) {
  if (host == NULL || host->tab_view == NULL || callbacks == NULL) {
    kiwi_gtk_set_error("GTK native tab needs an enabled tab container and callbacks");
    return NULL;
  }
  KiwiGtkTerminalPresentation *presentation =
      kiwi_gtk_terminal_presentation_new(host, callbacks);
  if (presentation == NULL || !kiwi_gtk_terminal_presentation_enable_gl_renderer(presentation) ||
      !kiwi_gtk_native_tab_attach(host, presentation, title)) {
    if (presentation != NULL && host->presentations != NULL) {
      g_ptr_array_remove(host->presentations, presentation);
    }
    kiwi_gtk_terminal_presentation_destroy(presentation);
    kiwi_gtk_set_error("GTK native tab could not create a terminal presentation");
    return NULL;
  }
  adw_tab_view_set_selected_page(host->tab_view, presentation->tab_page);
  return presentation;
}

int kiwi_gtk_host_native_tab_select(KiwiGtkHost *host,
                                    KiwiGtkTerminalPresentation *presentation) {
  if (host == NULL || host->tab_view == NULL || presentation == NULL ||
      presentation->host != host || presentation->tab_page == NULL) {
    kiwi_gtk_set_error("GTK native tab selection needs a live page in this host");
    return 0;
  }
  adw_tab_view_set_selected_page(host->tab_view, presentation->tab_page);
  return 1;
}

int kiwi_gtk_host_native_tab_select_next(KiwiGtkHost *host) {
  if (host == NULL || host->tab_view == NULL || host->presentations == NULL ||
      host->presentations->len < 2) {
    kiwi_gtk_set_error("GTK native next-tab needs at least two live pages");
    return 0;
  }
  AdwTabPage *selected = adw_tab_view_get_selected_page(host->tab_view);
  for (guint index = 0; index < host->presentations->len; index += 1) {
    KiwiGtkTerminalPresentation *current =
        g_ptr_array_index(host->presentations, index);
    if (current->tab_page == selected) {
      KiwiGtkTerminalPresentation *next = g_ptr_array_index(
          host->presentations, (index + 1) % host->presentations->len);
      adw_tab_view_set_selected_page(host->tab_view, next->tab_page);
      return 1;
    }
  }
  kiwi_gtk_set_error("GTK native tab selection has no matching presentation");
  return 0;
}

KiwiGtkTerminalPresentation *kiwi_gtk_host_native_tab_selected(
    KiwiGtkHost *host) {
  if (host == NULL || host->tab_view == NULL) return NULL;
  return kiwi_gtk_native_tab_presentation(host,
                                          adw_tab_view_get_selected_page(host->tab_view));
}

static int kiwi_gtk_host_contains_presentation(const KiwiGtkHost *host,
                                                const KiwiGtkTerminalPresentation *needle) {
  if (host == NULL || host->presentations == NULL || needle == NULL) return 0;
  for (guint index = 0; index < host->presentations->len; index += 1) {
    if (g_ptr_array_index(host->presentations, index) == needle) return 1;
  }
  return 0;
}

int kiwi_gtk_host_native_tab_close(KiwiGtkHost *host,
                                   KiwiGtkTerminalPresentation *presentation) {
  if (!kiwi_gtk_host_contains_presentation(host, presentation) ||
      host->tab_view == NULL || presentation->tab_page == NULL) {
    kiwi_gtk_set_error("GTK native tab close needs a live page in this host");
    return 0;
  }
  if (host->presentations->len < 2 && host->native_tab_close_request != presentation) {
    kiwi_gtk_set_error("GTK native tab close refuses to remove the final page");
    return 0;
  }
  kiwi_gtk_terminal_presentation_dispose(presentation);
  if (host->native_tab_close_request == presentation) {
    host->native_tab_close_request = NULL;
    adw_tab_view_close_page_finish(host->tab_view, presentation->tab_page, TRUE);
  } else {
    host->native_tab_programmatic_close = presentation;
    adw_tab_view_close_page(host->tab_view, presentation->tab_page);
    host->native_tab_programmatic_close = NULL;
  }
  g_ptr_array_remove(host->presentations, presentation);
  presentation->tab_page = NULL;
  /* AdwTabView removes a page synchronously, but GTK may still emit focus and
   * unmap signals from the terminal widget during the enclosing turn. Those
   * controllers retain this presentation as their callback userdata. Keep the
   * small retired owner alive until GtkWindow teardown completes. */
  if (host->retired_presentations == NULL) host->retired_presentations = g_ptr_array_new();
  g_ptr_array_add(host->retired_presentations, presentation);
  /* Let GTK settle the page removal while callback userdata and the detached
   * presentation are both still retained. Bounded nonblocking iterations avoid
   * entering a nested main loop from a close-page signal. */
  for (unsigned int iteration = 0; iteration < 32 && g_main_context_pending(NULL);
       iteration += 1) {
    g_main_context_iteration(NULL, FALSE);
  }
  return 1;
}

int kiwi_gtk_host_set_native_tab_close_handler(
    KiwiGtkHost *host, KiwiGtkNativeTabCloseCallback callback, void *userdata) {
  if (host == NULL || callback == NULL) {
    kiwi_gtk_set_error("GTK native tab close handler needs a host and callback");
    return 0;
  }
  host->native_tab_close = callback;
  host->native_tab_close_userdata = userdata;
  return 1;
}

int kiwi_gtk_terminal_presentation_enable_gl(
    KiwiGtkTerminalPresentation *presentation) {
  return kiwi_gtk_terminal_presentation_enable_gl_renderer(presentation);
}

int kiwi_gtk_terminal_presentation_request_gl_area_render(
    KiwiGtkTerminalPresentation *presentation) {
  if (presentation == NULL || presentation->gl_presentation == NULL) {
    kiwi_gtk_set_error("GTK GL area render needs an enabled presentation");
    return 0;
  }
  gtk_gl_area_queue_render(presentation->gl_presentation->area);
  return 1;
}

int kiwi_gtk_terminal_presentation_gl_area_state(
    const KiwiGtkTerminalPresentation *presentation, uint64_t *context_generation,
    uint64_t *rendered_frames, int *realized) {
  if (presentation == NULL || presentation->gl_presentation == NULL ||
      context_generation == NULL || rendered_frames == NULL || realized == NULL) {
    kiwi_gtk_set_error("GTK GL area state needs an enabled presentation and destinations");
    return 0;
  }
  *context_generation = presentation->gl_presentation->context_generation;
  *rendered_frames = presentation->gl_presentation->rendered_frames;
  *realized = presentation->gl_presentation->realized;
  return 1;
}

uint64_t kiwi_gtk_terminal_presentation_gl_area_rendered_revision(
    const KiwiGtkTerminalPresentation *presentation) {
  return presentation == NULL || presentation->gl_presentation == NULL ? 0 :
      kiwi_gtk_gl_renderer_rendered_revision(presentation->gl_presentation->renderer);
}

int kiwi_gtk_terminal_presentation_gl_area_count_rgb(
    KiwiGtkTerminalPresentation *presentation, uint8_t red, uint8_t green,
    uint8_t blue, uint8_t tolerance, uint64_t *matching) {
  if (presentation == NULL || presentation->gl_presentation == NULL) return 0;
  return kiwi_gtk_gl_renderer_count_rgb(presentation->gl_presentation->renderer,
                                       red, green, blue, tolerance, matching);
}

int kiwi_gtk_terminal_presentation_gl_area_upload_metrics(
    const KiwiGtkTerminalPresentation *presentation, uint64_t *cell_full_uploads,
    uint64_t *cell_subrange_uploads, uint64_t *cell_subrange_bytes,
    uint64_t *glyph_uploads, uint64_t *glyph_upload_bytes) {
  if (presentation == NULL || presentation->gl_presentation == NULL ||
      cell_full_uploads == NULL || cell_subrange_uploads == NULL ||
      cell_subrange_bytes == NULL || glyph_uploads == NULL || glyph_upload_bytes == NULL) {
    kiwi_gtk_set_error("GTK GL upload metrics need an enabled presentation and destinations");
    return 0;
  }
  kiwi_gtk_gl_renderer_upload_metrics(presentation->gl_presentation->renderer,
                                      cell_full_uploads, cell_subrange_uploads,
                                      cell_subrange_bytes, glyph_uploads,
                                      glyph_upload_bytes);
  return 1;
}

int kiwi_gtk_terminal_presentation_gl_area_submit_snapshot(
    KiwiGtkTerminalPresentation *presentation, const KiwiGtkGlFrame *snapshot) {
  if (presentation == NULL || presentation->gl_presentation == NULL) {
    kiwi_gtk_set_error("GTK GL snapshot needs an enabled presentation");
    return 0;
  }
  if (kiwi_gtk_gl_renderer_submit(presentation->gl_presentation->renderer, snapshot)) return 1;
  kiwi_gtk_set_error(kiwi_gtk_gl_renderer_last_error(presentation->gl_presentation->renderer));
  return 0;
}

double kiwi_gtk_terminal_presentation_content_scale(
    const KiwiGtkTerminalPresentation *presentation) {
  if (presentation == NULL || presentation->content == NULL) return 1.0;
  /* GtkGLArea's viewport uses the widget's integer buffer scale. WGPU owns
   * its buffer and viewport and uses its own Wayland preferred scale. */
  double scale = presentation->gl_presentation != NULL
      ? gtk_widget_get_scale_factor(presentation->content)
      : kiwi_gtk_host_render_scale(presentation->host);
  return scale > 0.0 ? scale : 1.0;
}

void kiwi_gtk_terminal_presentation_drawable_size(
    const KiwiGtkTerminalPresentation *presentation, int *width, int *height) {
  double scale = kiwi_gtk_terminal_presentation_content_scale(presentation);
  /* Renderer cell metrics are pixels, so the grid must use buffer pixels too.
   * GTK allocation and input/caret coordinates remain logical units. */
  if (width != NULL) *width = presentation == NULL || presentation->content == NULL ? 0 :
      (int)(gtk_widget_get_width(presentation->content) * scale + 0.5);
  if (height != NULL) *height = presentation == NULL || presentation->content == NULL ? 0 :
      (int)(gtk_widget_get_height(presentation->content) * scale + 0.5);
}

int kiwi_gtk_terminal_presentation_set_text_input_caret(
    KiwiGtkTerminalPresentation *presentation, int x, int y, int width, int height) {
  if (presentation == NULL || presentation->im_context == NULL || x < 0 || y < 0 ||
      width < 1 || height < 1) {
    kiwi_gtk_set_error("GTK input method received an invalid caret rectangle");
    return 0;
  }
  GdkRectangle rectangle = { x, y, width, height };
  /* GTK can send a Wayland text-input commit even for an unchanged rectangle. */
  if (!gdk_rectangle_equal(&presentation->im_caret, &rectangle)) {
    presentation->im_caret = rectangle;
    gtk_im_context_set_cursor_location(presentation->im_context, &rectangle);
  }
  return 1;
}

int kiwi_gtk_terminal_presentation_set_pointer_shape(
    KiwiGtkTerminalPresentation *presentation, const char *shape) {
  if (presentation == NULL || presentation->terminal == NULL ||
      !kiwi_gtk_pointer_shape_supported(shape)) {
    kiwi_gtk_set_error("GTK pointer shape is invalid or unavailable");
    return 0;
  }
  gtk_widget_set_cursor_from_name(GTK_WIDGET(presentation->terminal), shape);
  return 1;
}

int kiwi_gtk_terminal_presentation_accessibility_update(
    KiwiGtkTerminalPresentation *presentation, const char *text, size_t text_bytes,
    uint32_t character_count, int32_t caret_offset, int32_t selection_start,
    int32_t selection_end, int focused, const char *title) {
  if (presentation == NULL || presentation->terminal == NULL) {
    kiwi_gtk_set_error("GTK accessibility update has no terminal widget");
    return 0;
  }
  (void)focused;
  return kiwi_gtk_terminal_update(presentation->terminal, text, text_bytes,
                                  character_count, caret_offset, selection_start,
                                  selection_end, title);
}

void kiwi_gtk_terminal_presentation_set_title(
    KiwiGtkTerminalPresentation *presentation, const char *title) {
  if (presentation == NULL || title == NULL || !g_utf8_validate(title, -1, NULL)) return;
  if (presentation->tab_page != NULL) adw_tab_page_set_title(presentation->tab_page, title);
  if (presentation->host != NULL && presentation->host->window != NULL &&
      (presentation->tab_page == NULL || adw_tab_page_get_selected(presentation->tab_page))) {
    gtk_window_set_title(GTK_WINDOW(presentation->host->window), title);
  }
}

KiwiGtkHost *kiwi_gtk_host_new(const char *application_id, int width, int height, const char *title, const KiwiGtkCallbacks *callbacks) {
  if (application_id == NULL || title == NULL || callbacks == NULL || width < 1 || height < 1) {
    kiwi_gtk_set_error("GTK host received invalid construction arguments");
    return NULL;
  }
  KiwiGtkHost *host = g_new0(KiwiGtkHost, 1);
  adw_init();
  if (kiwi_gtk_application == NULL) {
    GError *error = NULL;
    kiwi_gtk_application = gtk_application_new(application_id, G_APPLICATION_NON_UNIQUE);
    if (!g_application_register(G_APPLICATION(kiwi_gtk_application), NULL, &error)) {
      kiwi_gtk_set_error(error == NULL ? "GTK application registration failed" : error->message);
      if (error != NULL) g_error_free(error);
      g_object_unref(kiwi_gtk_application);
      kiwi_gtk_application = NULL;
      g_free(host);
      return NULL;
    }
  } else if (g_strcmp0(g_application_get_application_id(G_APPLICATION(kiwi_gtk_application)), application_id) != 0) {
    kiwi_gtk_set_error("GTK process already owns a different application ID");
    g_free(host);
    return NULL;
  }
  host->application = g_object_ref(kiwi_gtk_application);
  g_snprintf(host->notification_id, sizeof(host->notification_id),
             "kiwi-terminal-osc9-%" G_GUINT64_FORMAT,
             ++kiwi_gtk_next_notification_id);
  host->window = gtk_application_window_new(host->application);
  gtk_window_set_default_size(GTK_WINDOW(host->window), width, height);
  gtk_window_set_title(GTK_WINDOW(host->window), title);
  host->primary_presentation = kiwi_gtk_terminal_presentation_new(host, callbacks);
  if (host->primary_presentation == NULL) {
    kiwi_gtk_set_error("GTK host could not create its terminal presentation");
    gtk_window_destroy(GTK_WINDOW(host->window));
    g_object_unref(host->application);
    g_free(host);
    return NULL;
  }
  gtk_window_set_child(GTK_WINDOW(host->window), host->primary_presentation->content);
  g_signal_connect(host->window, "close-request", G_CALLBACK(kiwi_gtk_close), host);
  gtk_window_present(GTK_WINDOW(host->window));
  while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
  host->surface = gtk_native_get_surface(GTK_NATIVE(host->window));
  if (host->surface == NULL) {
    kiwi_gtk_set_error("GTK window did not realize a GDK surface");
    gtk_window_destroy(GTK_WINDOW(host->window));
    kiwi_gtk_terminal_presentation_destroy(host->primary_presentation);
    g_object_unref(host->application);
    g_free(host);
    return NULL;
  }
  gtk_widget_grab_focus(GTK_WIDGET(host->primary_presentation->terminal));
  return host;
}

void kiwi_gtk_host_destroy(KiwiGtkHost *host) {
  if (host == NULL) return;
  kiwi_gtk_host_command_palette_remove(host);
  kiwi_gtk_host_tools_close(host);
  if (host->application != NULL && host->notification_id[0] != '\0') {
    g_application_withdraw_notification(G_APPLICATION(host->application),
                                        host->notification_id);
  }
  host->product_action = NULL;
  host->product_action_userdata = NULL;
  if (host->presentations != NULL) {
    for (guint index = 0; index < host->presentations->len; index += 1) {
      kiwi_gtk_terminal_presentation_dispose(g_ptr_array_index(host->presentations, index));
    }
  } else {
    kiwi_gtk_terminal_presentation_dispose(host->primary_presentation);
  }
#ifdef GDK_WINDOWING_WAYLAND
  if (host->presentation_fractional_scale != NULL) wp_fractional_scale_v1_destroy(host->presentation_fractional_scale);
  if (host->presentation_viewport != NULL) wp_viewport_destroy(host->presentation_viewport);
  if (host->presentation_subsurface != NULL) wl_subsurface_destroy(host->presentation_subsurface);
  if (host->presentation_surface != NULL) wl_surface_destroy(host->presentation_surface);
#endif
  if (host->window != NULL) gtk_window_destroy(GTK_WINDOW(host->window));
  if (host->presentations != NULL) {
    for (guint index = 0; index < host->presentations->len; index += 1) {
      kiwi_gtk_terminal_presentation_destroy(g_ptr_array_index(host->presentations, index));
    }
    g_ptr_array_free(host->presentations, TRUE);
    host->presentations = NULL;
  } else {
    kiwi_gtk_terminal_presentation_destroy(host->primary_presentation);
  }
  if (host->retired_presentations != NULL) {
    for (guint index = 0; index < host->retired_presentations->len; index += 1) {
      kiwi_gtk_terminal_presentation_destroy(
          g_ptr_array_index(host->retired_presentations, index));
    }
    g_ptr_array_free(host->retired_presentations, TRUE);
    host->retired_presentations = NULL;
  }
  host->primary_presentation = NULL;
  if (host->application != NULL) g_object_unref(host->application);
  g_free(host);
}

int kiwi_gtk_host_set_product_action_handler(KiwiGtkHost *host,
                                             KiwiGtkProductActionCallback callback,
                                             void *userdata) {
  if (host == NULL || callback == NULL) {
    kiwi_gtk_set_error("GTK product actions need a host and callback");
    return 0;
  }
  host->product_action = callback;
  host->product_action_userdata = userdata;
  if (kiwi_gtk_install_product_actions(host)) return 1;
  host->product_action = NULL;
  host->product_action_userdata = NULL;
  return 0;
}

int kiwi_gtk_host_product_action_invoke_smoke(KiwiGtkHost *host, uint32_t identifier) {
  const KiwiGtkProductAction *product_action = kiwi_gtk_product_action(identifier);
  if (host == NULL || product_action == NULL || host->window == NULL ||
      host->product_action == NULL ||
      g_action_map_lookup_action(G_ACTION_MAP(host->window), product_action->name) == NULL) {
    kiwi_gtk_set_error("GTK product-menu smoke needs an installed valid action");
    return 0;
  }
  g_action_group_activate_action(G_ACTION_GROUP(host->window), product_action->name, NULL);
  return 1;
}

static gboolean kiwi_gtk_wait_timeout(gpointer userdata) {
  (void)userdata;
  return G_SOURCE_REMOVE;
}

void kiwi_gtk_host_pump(KiwiGtkHost *host, uint32_t timeout_milliseconds) {
  (void)host;
  gboolean dispatched = FALSE;
  for (unsigned int iteration = 0; iteration < 32 && g_main_context_pending(NULL); ++iteration) {
    g_main_context_iteration(NULL, FALSE);
    dispatched = TRUE;
  }
  if (!dispatched && timeout_milliseconds > 0) {
    GSource *timeout = timeout_milliseconds == UINT32_MAX ? NULL : g_timeout_source_new(timeout_milliseconds);
    if (timeout != NULL) {
      g_source_set_callback(timeout, kiwi_gtk_wait_timeout, NULL, NULL);
      g_source_attach(timeout, NULL);
    }
    g_main_context_iteration(NULL, TRUE);
    if (timeout != NULL) {
      g_source_destroy(timeout);
      g_source_unref(timeout);
    }
  }
  for (unsigned int iteration = 0; iteration < 32 && g_main_context_pending(NULL); ++iteration) {
    g_main_context_iteration(NULL, FALSE);
  }
}

int kiwi_gtk_host_should_close(const KiwiGtkHost *host) { return host != NULL && host->should_close; }

double kiwi_gtk_host_time(void) { return (double)g_get_monotonic_time() / 1000000.0; }

void kiwi_gtk_host_request_close(KiwiGtkHost *host) { if (host != NULL) host->should_close = 1; }

void kiwi_gtk_host_request_focus(KiwiGtkHost *host) {
  if (host != NULL && host->window != NULL) gtk_window_present(GTK_WINDOW(host->window));
}

int kiwi_gtk_host_uses_wayland_subsurface(const KiwiGtkHost *host) {
#ifdef GDK_WINDOWING_WAYLAND
  /* GTK needs frame callbacks for motion events, even under the Vulkan child. */
  return host != NULL && host->presentation_subsurface != NULL;
#else
  (void)host;
  return 0;
#endif
}

void kiwi_gtk_host_set_title(KiwiGtkHost *host, const char *title) { if (host != NULL && title != NULL) gtk_window_set_title(GTK_WINDOW(host->window), title); }

void kiwi_gtk_host_drawable_size(const KiwiGtkHost *host, int *width, int *height) {
  double scale = kiwi_gtk_host_render_scale(host);
  if (scale <= 0.0) scale = 1.0;
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  if (width != NULL) *width = terminal == NULL ? 0 : (int)(gtk_widget_get_width(terminal->content) * scale + 0.5);
  if (height != NULL) *height = terminal == NULL ? 0 : (int)(gtk_widget_get_height(terminal->content) * scale + 0.5);
}

double kiwi_gtk_host_content_scale(const KiwiGtkHost *host) { return kiwi_gtk_host_render_scale(host); }

void kiwi_gtk_host_set_size(KiwiGtkHost *host, int width, int height) { if (host != NULL && width > 0 && height > 0) gtk_window_set_default_size(GTK_WINDOW(host->window), width, height); }

int kiwi_gtk_host_clipboard_write(KiwiGtkHost *host, const char *text) {
  if (host == NULL || host->surface == NULL || text == NULL) return 0;
  gdk_clipboard_set_text(gdk_display_get_clipboard(gdk_surface_get_display(host->surface)), text);
  return 1;
}

const char *kiwi_gtk_host_primary_display(KiwiGtkHost *host) {
  if (host == NULL || host->surface == NULL) return NULL;
#ifdef GDK_WINDOWING_X11
  GdkDisplay *display = gdk_surface_get_display(host->surface);
  if (GDK_IS_X11_DISPLAY(display)) return gdk_display_get_name(display);
#endif
  return NULL;
}
int kiwi_gtk_host_primary_supported(KiwiGtkHost *host) {
  if (host == NULL || host->surface == NULL) return 0;
  if (kiwi_gtk_host_primary_display(host) != NULL) return 1;
#ifdef GDK_WINDOWING_WAYLAND
  GdkDisplay *display = gdk_surface_get_display(host->surface);
  if (GDK_IS_WAYLAND_DISPLAY(display)) {
    /* GDK otherwise emulates PRIMARY locally, which is not desktop support. */
    return gdk_wayland_display_query_registry(display, "zwp_primary_selection_device_manager_v1") ||
      gdk_wayland_display_query_registry(display, "gtk_primary_selection_device_manager");
  }
#endif
  return 0;
}

int kiwi_gtk_host_primary_write(KiwiGtkHost *host, const char *text) {
  if (!kiwi_gtk_host_primary_supported(host) || text == NULL ||
      strlen(text) > 1024 * 1024 || !g_utf8_validate(text, -1, NULL)) return 0;
  gdk_clipboard_set_text(gdk_display_get_primary_clipboard(gdk_surface_get_display(host->surface)), text);
  return 1;
}

KiwiGtkPrimaryRead *kiwi_gtk_host_primary_read_new(KiwiGtkHost *host, size_t maximum_bytes) {
  if (!kiwi_gtk_host_primary_supported(host)) return NULL;
  return kiwi_gtk_primary_read_new(
    gdk_display_get_primary_clipboard(gdk_surface_get_display(host->surface)), maximum_bytes, 1000);
}

typedef struct KiwiGtkClipboardItem {
  const char *mime;
  const char *bytes;
  size_t length;
} KiwiGtkClipboardItem;

static GdkClipboard *kiwi_gtk_host_selection(KiwiGtkHost *host, int primary) {
  if (host == NULL || host->surface == NULL) return NULL;
  GdkDisplay *display = gdk_surface_get_display(host->surface);
  if (!primary) return gdk_display_get_clipboard(display);
  return kiwi_gtk_host_primary_supported(host) ? gdk_display_get_primary_clipboard(display) : NULL;
}

static void clipboard_revision_changed(GdkClipboard *clipboard, gpointer data) {
  guint *revision = data;
  (void)clipboard;
  if (++*revision == 0) *revision = 1;
}

uint32_t kiwi_gtk_host_clipboard_revision(KiwiGtkHost *host, int primary) {
  GdkClipboard *clipboard = kiwi_gtk_host_selection(host, primary);
  if (clipboard == NULL) return 0;
  guint *revision = g_object_get_data(G_OBJECT(clipboard), "kiwi-clipboard-revision");
  if (revision == NULL) {
    revision = g_new(guint, 1);
    *revision = 1;
    g_object_set_data_full(G_OBJECT(clipboard), "kiwi-clipboard-revision", revision, g_free);
    g_signal_connect(clipboard, "changed", G_CALLBACK(clipboard_revision_changed), revision);
  }
  return *revision;
}

const char *const *kiwi_gtk_host_clipboard_formats(KiwiGtkHost *host, int primary, size_t *count) {
  GdkClipboard *clipboard = kiwi_gtk_host_selection(host, primary);
  if (clipboard == NULL || count == NULL) return NULL;
  return gdk_content_formats_get_mime_types(gdk_clipboard_get_formats(clipboard), count);
}

KiwiGtkPrimaryRead *kiwi_gtk_host_clipboard_mime_read(KiwiGtkHost *host, int primary,
                                                     const char *mime, size_t maximum_bytes) {
  return kiwi_gtk_clipboard_read_mime(kiwi_gtk_host_selection(host, primary), mime, maximum_bytes);
}

int kiwi_gtk_host_clipboard_mime_write(KiwiGtkHost *host, int primary,
                                       const KiwiGtkClipboardItem *items, size_t count) {
  GdkClipboard *clipboard = kiwi_gtk_host_selection(host, primary);
  if (clipboard == NULL) return -1;
  if (items == NULL || count == 0 || count > 16) return 0;
  GBytes *contents[16] = {0};
  GdkContentProvider *providers[16] = {0};
  size_t total = 0;
  for (size_t i = 0; i < count; ++i) {
    if (items[i].mime == NULL || items[i].bytes == NULL ||
        strlen(items[i].mime) == 0 || strlen(items[i].mime) > 127) goto reject;
    for (size_t j = 0; j < i && contents[i] == NULL; ++j) {
      if (items[i].bytes == items[j].bytes && items[i].length == items[j].length)
        contents[i] = g_bytes_ref(contents[j]);
    }
    if (contents[i] == NULL) {
      if (items[i].length > 64 * (size_t)1024 * 1024 - total) goto reject;
      total += items[i].length;
      contents[i] = g_bytes_new(items[i].bytes, items[i].length);
    }
    providers[i] = gdk_content_provider_new_for_bytes(items[i].mime, contents[i]);
  }
  GdkContentProvider *provider = gdk_content_provider_new_union(providers, count);
  gboolean written = gdk_clipboard_set_content(clipboard, provider);
  g_object_unref(provider);
  for (size_t i = 0; i < count; ++i) g_bytes_unref(contents[i]);
  return written ? 1 : 0;

reject:
  for (size_t i = 0; i < count; ++i) {
    g_clear_object(&providers[i]);
    g_clear_pointer(&contents[i], g_bytes_unref);
  }
  return 0;
}

int kiwi_gtk_host_notify(KiwiGtkHost *host, const char *title, const char *body) {
  if (host == NULL || host->application == NULL || title == NULL || body == NULL ||
      title[0] == '\0' || strlen(title) > KIWI_GTK_NOTIFICATION_TITLE_MAXIMUM_BYTES ||
      strlen(body) > KIWI_GTK_NOTIFICATION_BODY_MAXIMUM_BYTES ||
      !g_utf8_validate(title, -1, NULL) || !g_utf8_validate(body, -1, NULL)) {
    kiwi_gtk_set_error("GTK notification received invalid bounded UTF-8 text");
    return 0;
  }
  GNotification *notification = g_notification_new(title);
  if (notification == NULL) {
    kiwi_gtk_set_error("GTK could not construct a notification");
    return 0;
  }
  g_notification_set_body(notification, body);
  g_application_send_notification(G_APPLICATION(host->application),
                                  host->notification_id, notification);
  g_object_unref(notification);
  return 1;
}

static void kiwi_gtk_clipboard_read_done(GObject *source, GAsyncResult *result, gpointer userdata) {
  KiwiGtkClipboardRead *read = userdata;
  read->text = gdk_clipboard_read_text_finish(GDK_CLIPBOARD(source), result, &read->error);
  if (read->timeout_id != 0) {
    g_source_remove(read->timeout_id);
    read->timeout_id = 0;
  }
  g_main_loop_quit(read->loop);
}

static gboolean kiwi_gtk_clipboard_timeout(gpointer userdata) {
  KiwiGtkClipboardRead *read = userdata;
  read->timeout_id = 0;
  g_cancellable_cancel(read->cancellable);
  return G_SOURCE_REMOVE;
}

int kiwi_gtk_host_clipboard_read(KiwiGtkHost *host, char *destination, size_t capacity, size_t *text_bytes) {
  if (host == NULL || host->surface == NULL || destination == NULL || text_bytes == NULL || capacity == 0) return 0;
  KiwiGtkClipboardRead read = {0};
  read.cancellable = g_cancellable_new();
  read.loop = g_main_loop_new(NULL, FALSE);
  GdkClipboard *clipboard = gdk_display_get_clipboard(gdk_surface_get_display(host->surface));
  read.timeout_id = g_timeout_add(1000, kiwi_gtk_clipboard_timeout, &read);
  gdk_clipboard_read_text_async(clipboard, read.cancellable, kiwi_gtk_clipboard_read_done, &read);
  g_main_loop_run(read.loop);
  g_object_unref(read.cancellable);
  g_main_loop_unref(read.loop);
  if (read.error != NULL) {
    kiwi_gtk_set_error(read.error->message);
    g_error_free(read.error);
    return 0;
  }
  if (read.text == NULL) return 0;
  size_t length = strlen(read.text);
  if (length > capacity) {
    g_free(read.text);
    return -1;
  }
  memcpy(destination, read.text, length);
  destination[length] = '\0';
  *text_bytes = length;
  g_free(read.text);
  return 1;
}

int kiwi_gtk_host_open_uri(KiwiGtkHost *host, const char *uri) {
  if (host == NULL || uri == NULL || uri[0] == '\0') return 0;
  GError *error = NULL;
  gboolean opened = g_app_info_launch_default_for_uri(uri, NULL, &error);
  if (!opened) {
    kiwi_gtk_set_error(error == NULL ? "could not open URI" : error->message);
    if (error != NULL) g_error_free(error);
  }
  return opened ? 1 : 0;
}

int kiwi_gtk_host_open_text_file(KiwiGtkHost *host, const char *path) {
  if (host == NULL || path == NULL || path[0] == '\0') return 0;
  GFile *file = g_file_new_for_path(path);
  char *uri = g_file_get_uri(file);
  GError *error = NULL;
  gboolean opened = g_app_info_launch_default_for_uri(uri, NULL, &error);
  g_free(uri);
  g_object_unref(file);
  if (!opened) {
    kiwi_gtk_set_error(error == NULL ? "could not open text file" : error->message);
    if (error != NULL) g_error_free(error);
  }
  return opened ? 1 : 0;
}

void *kiwi_gtk_host_create_surface(void *instance_pointer, KiwiGtkHost *host) {
  if (instance_pointer == NULL || host == NULL || host->surface == NULL) {
    kiwi_gtk_set_error("GTK host has no realized surface");
    return NULL;
  }
#if defined(GDK_WINDOWING_WAYLAND) || defined(GDK_WINDOWING_X11)
  WGPUInstance instance = (WGPUInstance)instance_pointer;
  WGPUSurfaceDescriptor descriptor = WGPU_SURFACE_DESCRIPTOR_INIT;
  GdkDisplay *display = gdk_surface_get_display(host->surface);
#endif
#ifdef GDK_WINDOWING_WAYLAND
  if (GDK_IS_WAYLAND_DISPLAY(display)) {
    if (!kiwi_gtk_wayland_create_presentation_surface(host, display)) return NULL;
    WGPUSurfaceSourceWaylandSurface source = WGPU_SURFACE_SOURCE_WAYLAND_SURFACE_INIT;
    source.display = gdk_wayland_display_get_wl_display(display);
    source.surface = host->presentation_surface;
    descriptor.nextInChain = (WGPUChainedStruct *)&source;
    return wgpuInstanceCreateSurface(instance, &descriptor);
  }
#endif
#ifdef GDK_WINDOWING_X11
  if (GDK_IS_X11_DISPLAY(display)) {
    WGPUSurfaceSourceXlibWindow source = WGPU_SURFACE_SOURCE_XLIB_WINDOW_INIT;
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    source.display = gdk_x11_display_get_xdisplay(display);
    source.window = gdk_x11_surface_get_xid(host->surface);
    G_GNUC_END_IGNORE_DEPRECATIONS
    descriptor.nextInChain = (WGPUChainedStruct *)&source;
    return wgpuInstanceCreateSurface(instance, &descriptor);
  }
#endif
#if !defined(GDK_WINDOWING_WAYLAND) && !defined(GDK_WINDOWING_X11)
  (void)instance_pointer;
#endif
  kiwi_gtk_set_error("unsupported GDK backend; Kiwi GTK host requires Wayland or X11");
  return NULL;
}

int kiwi_gtk_host_set_drawable_size(KiwiGtkHost *host, uint32_t width, uint32_t height) {
  if (host == NULL || host->surface == NULL || width == 0 || height == 0) {
    kiwi_gtk_set_error("GTK host has no nonzero realized drawable");
    return 0;
  }
  GdkDisplay *display = gdk_surface_get_display(host->surface);
#ifdef GDK_WINDOWING_WAYLAND
  if (GDK_IS_WAYLAND_DISPLAY(display) && host->presentation_surface != NULL) {
    return kiwi_gtk_wayland_update_viewport(host);
  }
#else
  (void)display;
#endif
  return 1;
}

int kiwi_gtk_host_set_text_input_caret(KiwiGtkHost *host, int x, int y,
                                       int width, int height) {
  return kiwi_gtk_terminal_presentation_set_text_input_caret(
      host == NULL ? NULL : host->primary_presentation, x, y, width, height);
}

int kiwi_gtk_host_system_appearance(const KiwiGtkHost *host) {
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  if (terminal == NULL || terminal->content == NULL) return -1;
  GtkSettings *settings = gtk_widget_get_settings(terminal->content);
  if (settings == NULL) return -1;
  gboolean dark = FALSE;
  g_object_get(settings, "gtk-application-prefer-dark-theme", &dark, NULL);
  return dark ? 1 : 0;
}

int kiwi_gtk_host_text_input_inject_smoke(KiwiGtkHost *host) {
  static const char preedit[] = "e\xCC\x81";
  static const char commit[] = "\xE2\x9C\x93";
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  if (terminal == NULL || terminal->callbacks.preedit == NULL ||
      terminal->callbacks.text == NULL) {
    kiwi_gtk_set_error("GTK text-input smoke needs installed preedit and commit callbacks");
    return 0;
  }
  terminal->callbacks.preedit(terminal->callbacks.userdata, preedit, sizeof(preedit) - 1,
                              sizeof(preedit) - 1, sizeof(preedit) - 1);
  terminal->callbacks.text(terminal->callbacks.userdata, commit, sizeof(commit) - 1);
  return 1;
}

int kiwi_gtk_host_key_text_inject_smoke(KiwiGtkHost *host) {
  static const char text[] = "a";
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  if (terminal == NULL || terminal->callbacks.key == NULL ||
      terminal->callbacks.text == NULL) {
    kiwi_gtk_set_error("GTK key/text smoke needs installed key and text callbacks");
    return 0;
  }
  uint32_t result = kiwi_gtk_dispatch_key(terminal, 0, 'a', 0, 0, KIWI_GTK_ACTION_PRESS);
  if ((result & KIWI_GTK_INPUT_HANDLED) != 0 && (result & KIWI_GTK_INPUT_DEFER_TEXT) == 0) {
    kiwi_gtk_set_error("GTK key/text smoke expected the deferred key to reach the input method");
    return 0;
  }
  kiwi_gtk_im_commit(NULL, text, terminal);
  kiwi_gtk_dispatch_key(terminal, 0, 'a', 0, 0, KIWI_GTK_ACTION_RELEASE);
  return 1;
}

uint32_t kiwi_gtk_host_keyboard_supported_flags(const KiwiGtkHost *host) {
  KiwiGtkKeyEvent event = {0};
  kiwi_gtk_key_variants(host == NULL ? NULL : host->primary_presentation, 0, 38, &event);
  return event.layout_key != 0 && event.shifted_key != 0 && event.base_key == 'a'
    ? 0x1f
    : 0x1b;
}

int kiwi_gtk_host_key_variants_inject_smoke(KiwiGtkHost *host) {
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  if (terminal == NULL || terminal->callbacks.key == NULL) {
    kiwi_gtk_set_error("GTK key-variant smoke needs an installed key callback");
    return 0;
  }
  if (kiwi_gtk_host_pc101_base_key(38) != 'a' ||
      kiwi_gtk_host_pc101_base_key(24) != 'q' ||
      kiwi_gtk_host_pc101_base_key(0) != 0 ||
      kiwi_gtk_host_keyboard_supported_flags(host) != 0x1f) {
    kiwi_gtk_set_error("GTK PC-101 keycode table is invalid");
    return 0;
  }
  kiwi_gtk_dispatch_key(terminal, 0, 'A', 38, GDK_CONTROL_MASK | GDK_SHIFT_MASK,
                        KIWI_GTK_ACTION_PRESS);
  kiwi_gtk_dispatch_key(terminal, 0, 'A', 38, GDK_CONTROL_MASK | GDK_SHIFT_MASK,
                        KIWI_GTK_ACTION_RELEASE);
  return 1;
}

int kiwi_gtk_host_accessibility_update(KiwiGtkHost *host, const char *text,
                                       size_t text_bytes, uint32_t character_count,
                                       int32_t caret_offset, int32_t selection_start,
                                       int32_t selection_end, int focused,
                                       const char *title) {
  KiwiGtkTerminalPresentation *terminal = host == NULL ? NULL : host->primary_presentation;
  if (terminal == NULL || terminal->terminal == NULL) {
    kiwi_gtk_set_error("GTK accessibility update has no terminal widget");
    return 0;
  }
  (void)focused;
  return kiwi_gtk_terminal_update(terminal->terminal, text, text_bytes,
                                  character_count, caret_offset, selection_start,
                                  selection_end, title);
}

uint32_t kiwi_gtk_host_abi_version(void) { return KIWI_GTK_HOST_ABI_VERSION; }

const char *kiwi_gtk_host_last_error(void) { return kiwi_gtk_error; }
