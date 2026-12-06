#include "gtk_workspace_tabs.h"
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/wayland/gdkwayland.h>
#endif

enum { TAB_SELECT = 1, TAB_CLOSE, TAB_NEW, TAB_REORDER, TAB_TRANSFER, TAB_DETACH };

struct KiwiGtkWorkspaceTabs {
  GtkWidget *parent;
  GtkPopover *popup;
  GtkBox *box, *tabs;
  GtkScrolledWindow *scroll;
  GHashTable *items;
  KiwiGtkTabAction action;
  GtkOrientation orientation;
  GtkPositionType edge;
  GdkRectangle anchor;
  int width, height;
  uint32_t selected, window, dragged, drop_id;
  unsigned drag_count;
  gboolean drop_before;
  GdkDrag *drag;
  GtkDragSource *drag_source;
  GtkDropTargetAsync *window_drop;
  GdkDrop *popup_offer;
  GWeakRef popup_target;
  gboolean performed, committed, cancelled, disposing;
  guint scroll_tick;
};

typedef struct {
  KiwiGtkWorkspaceTabs *bar;
  uint32_t id;
  GtkRevealer *revealer;
  GtkButton *button;
  GtkLabel *label;
  GtkWidget *row;
  unsigned order;
  gboolean seen, marked, extend;
} WorkspaceTab;

static void add_tab(GtkButton *button, gpointer data) {
  (void)button;
  KiwiGtkWorkspaceTabs *bar = data;
  bar->action(TAB_NEW, 0, 0, 0, 0);
}

static void select_tab(GtkButton *button, gpointer data) {
  (void)button;
  WorkspaceTab *tab = data;
  gboolean extend = tab->extend;
  tab->extend = FALSE;
  tab->bar->action(TAB_SELECT, tab->id, 0, extend, 0);
}

static gboolean tab_button_event(GtkEventControllerLegacy *controller, GdkEvent *event, gpointer data) {
  (void)controller;
  WorkspaceTab *tab = data;
  if (gdk_event_get_event_type(event) == GDK_BUTTON_PRESS
      && gdk_button_event_get_button(event) == GDK_BUTTON_PRIMARY)
    tab->extend = (gdk_event_get_modifier_state(event) & GDK_SHIFT_MASK) != 0;
  return FALSE;
}

static void close_tab(GtkButton *button, gpointer data) {
  (void)button;
  WorkspaceTab *tab = data;
  tab->bar->action(TAB_CLOSE, tab->id, 0, 0, 0);
}

static WorkspaceTab *find_tab(KiwiGtkWorkspaceTabs *bar, uint32_t id) {
  return g_hash_table_lookup(bar->items, GUINT_TO_POINTER(id));
}

static void set_drop(KiwiGtkWorkspaceTabs *bar, WorkspaceTab *target, gboolean before) {
  WorkspaceTab *old = find_tab(bar, bar->drop_id);
  if (old) {
    gtk_widget_remove_css_class(old->row, "drop-before");
    gtk_widget_remove_css_class(old->row, "drop-after");
  }
  bar->drop_id = target ? target->id : 0;
  bar->drop_before = before;
  if (target) gtk_widget_add_css_class(target->row, before ? "drop-before" : "drop-after");
}

static gboolean in_drag(WorkspaceTab *tab, WorkspaceTab *source) {
  return tab == source || (source->marked && tab->marked);
}

static void restore_order(KiwiGtkWorkspaceTabs *bar) {
  WorkspaceTab *ordered[32] = {0};
  GHashTableIter iter;
  gpointer value;
  g_hash_table_iter_init(&iter, bar->items);
  while (g_hash_table_iter_next(&iter, NULL, &value)) {
    WorkspaceTab *tab = value;
    ordered[tab->order] = tab;
    gtk_widget_remove_css_class(tab->row, "dragging");
  }
  GtkWidget *previous = NULL;
  for (unsigned index = 0; index < G_N_ELEMENTS(ordered); index++) {
    WorkspaceTab *tab = ordered[index];
    if (!tab) continue;
    gtk_box_reorder_child_after(bar->tabs, GTK_WIDGET(tab->revealer), previous);
    previous = GTK_WIDGET(tab->revealer);
  }
}

static void preview_order(KiwiGtkWorkspaceTabs *bar, WorkspaceTab *source, WorkspaceTab *target, gboolean before) {
  GtkWidget *moving[32];
  unsigned count = 0;
  GtkWidget *previous = NULL;
  GtkWidget *insertion = NULL;
  for (GtkWidget *widget = gtk_widget_get_first_child(GTK_WIDGET(bar->tabs)); widget;
       widget = gtk_widget_get_next_sibling(widget)) {
    WorkspaceTab *tab = g_object_get_data(G_OBJECT(widget), "kiwi-workspace-tab");
    if (find_tab(bar, tab->id) != tab) continue;
    if (in_drag(tab, source)) {
      moving[count++] = widget;
    } else {
      if (tab == target) insertion = before ? previous : widget;
      previous = widget;
    }
  }
  for (unsigned index = 0; index < count; index++) {
    gtk_box_reorder_child_after(bar->tabs, moving[index], insertion);
    insertion = moving[index];
  }
}

static GdkContentProvider *prepare_drag(GtkDragSource *source, double x, double y, gpointer data) {
  (void)source;
  (void)x;
  (void)y;
  (void)data;
  GBytes *payload = g_bytes_new_static("", 0);
  GdkContentProvider *provider = gdk_content_provider_new_for_bytes("application/x-kiwi-workspace-tab", payload);
  g_bytes_unref(payload);
  return provider;
}

typedef struct {
  GdkDrop *drop;
  GWeakRef popup;
  uint32_t target;
  gboolean before;
} PopupDrop;

static KiwiGtkWorkspaceTabs *drop_source(GdkDrop *drop);
static gboolean finish_drop(GdkDrop *drop, KiwiGtkWorkspaceTabs *bar, uint32_t target, gboolean strip,
                            gboolean before, GdkDragAction action, guint32 time);

static gboolean finish_popup_drop(gpointer data) {
  PopupDrop *pending = data;
  GtkWidget *popup = g_weak_ref_get(&pending->popup);
  if (popup) {
    KiwiGtkWorkspaceTabs *bar = g_object_get_data(G_OBJECT(popup), "kiwi-workspace-tabs");
    GdkDragAction action = gdk_drop_get_actions(pending->drop) & GDK_ACTION_MOVE ? GDK_ACTION_MOVE : GDK_ACTION_COPY;
    if (bar) finish_drop(pending->drop, bar, pending->target, TRUE, pending->before, action, GDK_CURRENT_TIME);
    g_object_unref(popup);
  }
  g_weak_ref_clear(&pending->popup);
  g_object_unref(pending->drop);
  g_free(pending);
  return G_SOURCE_REMOVE;
}

static void source_drop(GdkDrag *drag, gpointer data) {
  (void)data;
  KiwiGtkWorkspaceTabs *source = g_object_get_data(G_OBJECT(drag), "kiwi-workspace-tab-source");
  if (!source) return;
  source->performed = TRUE;
  if (!source->popup_offer || source->committed) return;
  GtkWidget *popup = g_weak_ref_get(&source->popup_target);
  if (!popup) return;
  KiwiGtkWorkspaceTabs *target = g_object_get_data(G_OBJECT(popup), "kiwi-workspace-tabs");
  if (target) {
    /* GTK can deliver popup motion without dispatching the queued drop to
     * the widget. Finish that already accepted Wayland offer on release. */
    PopupDrop *pending = g_new0(PopupDrop, 1);
    pending->drop = g_object_ref(source->popup_offer);
    g_weak_ref_init(&pending->popup, popup);
    pending->target = target->drop_id;
    pending->before = target->drop_before;
    g_idle_add(finish_popup_drop, pending);
  }
  g_object_unref(popup);
}

static void start_native_drag(GtkDragSource *source, GdkDrag *drag, gpointer data) {
  WorkspaceTab *tab = data;
  KiwiGtkWorkspaceTabs *bar = tab->bar;
  bar->drag = drag;
  bar->committed = bar->performed = bar->cancelled = FALSE;
  tab->extend = FALSE;
  bar->drag_count = 0;
  g_signal_connect(drag, "drop-performed", G_CALLBACK(source_drop), NULL);
  bar->dragged = tab->id;
  bar->drag_source = source;
  g_object_set_data(G_OBJECT(drag), "kiwi-workspace-tab-source", bar);
  GtkWidget *icon = gtk_box_new(bar->orientation, 4);
  gtk_widget_add_css_class(icon, "kiwi-tab-drag");
  for (GtkWidget *widget = gtk_widget_get_first_child(GTK_WIDGET(bar->tabs)); widget;
       widget = gtk_widget_get_next_sibling(widget)) {
    WorkspaceTab *item = g_object_get_data(G_OBJECT(widget), "kiwi-workspace-tab");
    if (find_tab(bar, item->id) != item || !in_drag(item, tab)) continue;
    bar->drag_count++;
    gtk_widget_add_css_class(item->row, "dragging");
    GtkWidget *label = gtk_label_new(gtk_label_get_text(item->label));
    gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
    gtk_label_set_max_width_chars(GTK_LABEL(label), 18);
    gtk_box_append(GTK_BOX(icon), label);
  }
  gtk_drag_icon_set_child(GTK_DRAG_ICON(gtk_drag_icon_get_for_drag(drag)), icon);
  gdk_drag_set_hotspot(drag, 12, 12);
}

static void finish_native_drag(GtkDragSource *source, GdkDrag *drag, gboolean delete_data, gpointer data) {
  (void)source;
  (void)delete_data;
  WorkspaceTab *tab = data;
  KiwiGtkWorkspaceTabs *bar = tab->bar;
  g_object_set_data(G_OBJECT(drag), "kiwi-workspace-tab-source", NULL);
  g_clear_object(&bar->popup_offer);
  g_weak_ref_set(&bar->popup_target, NULL);
  bar->drag = NULL;
  bar->dragged = 0;
  bar->drag_source = NULL;
  set_drop(bar, NULL, FALSE);
  restore_order(bar);
  if (!bar->disposing && gtk_widget_get_mapped(bar->parent) && !gtk_widget_get_visible(GTK_WIDGET(bar->popup)))
    gtk_popover_popup(bar->popup);
}

static gboolean cancel_native_drag(GtkDragSource *controller, GdkDrag *drag, GdkDragCancelReason reason, gpointer data) {
  (void)controller;
  (void)drag;
  WorkspaceTab *tab = data;
  KiwiGtkWorkspaceTabs *bar = tab->bar;
  if (bar->cancelled || bar->performed || bar->committed || bar->drag_count != 1) return FALSE;
  return reason == GDK_DRAG_CANCEL_NO_TARGET && bar->action(TAB_DETACH, tab->id, 0, 0, 0);
}

gboolean kiwi_gtk_workspace_tabs_cancel(KiwiGtkWorkspaceTabs *bar) {
  if (!bar || !bar->drag_source) return FALSE;
  bar->cancelled = TRUE;
  gtk_drag_source_drag_cancel(bar->drag_source);
  return TRUE;
}

static KiwiGtkWorkspaceTabs *drop_source(GdkDrop *drop) {
  GdkDrag *drag = gdk_drop_get_drag(drop);
  return drag ? g_object_get_data(G_OBJECT(drag), "kiwi-workspace-tab-source") : NULL;
}

static gboolean accept_drop(GtkDropTargetAsync *target, GdkDrop *drop, gpointer data) {
  KiwiGtkWorkspaceTabs *bar = data;
  KiwiGtkWorkspaceTabs *source = drop_source(drop);
  return source && (source->drag_count == 1 ||
      (source == bar && gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(target)) == GTK_WIDGET(bar->box)));
}

static GdkDragAction preview_drop(GtkDropTargetAsync *target, GdkDrop *drop, double x, double y, gpointer data) {
  KiwiGtkWorkspaceTabs *bar = data;
  KiwiGtkWorkspaceTabs *source = drop_source(drop);
  if (!source || !accept_drop(target, drop, data)) return 0;
  GtkWidget *widget = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(target));
  if (widget == GTK_WIDGET(bar->box)) {
#ifdef GDK_WINDOWING_WAYLAND
    if (GDK_IS_WAYLAND_DISPLAY(gtk_widget_get_display(widget))) {
      g_set_object(&source->popup_offer, drop);
      g_weak_ref_set(&source->popup_target, bar->popup);
    }
#endif
    WorkspaceTab *origin = find_tab(source, source->dragged);
    if (!origin) return 0;
    graphene_point_t point = GRAPHENE_POINT_INIT(x, y), local;
    GHashTableIter iter;
    gpointer value;
    g_hash_table_iter_init(&iter, bar->items);
    while (g_hash_table_iter_next(&iter, NULL, &value)) {
      WorkspaceTab *tab = value;
      if ((source == bar && in_drag(tab, origin)) || !gtk_widget_compute_point(widget, tab->row, &point, &local)
          || !gtk_widget_contains(tab->row, local.x, local.y)) continue;
      gboolean before = bar->orientation == GTK_ORIENTATION_HORIZONTAL
          ? local.x < gtk_widget_get_width(tab->row) / 2.0 : local.y < gtk_widget_get_height(tab->row) / 2.0;
      if (tab->id != bar->drop_id || before != bar->drop_before) {
        set_drop(bar, tab, before);
        if (bar == source) preview_order(bar, origin, tab, before);
      }
      break;
    }
  }
  return gdk_drop_get_actions(drop) & GDK_ACTION_MOVE ? GDK_ACTION_MOVE : GDK_ACTION_COPY;
}

static void leave_drop(GtkDropTargetAsync *target, GdkDrop *drop, gpointer data) {
  KiwiGtkWorkspaceTabs *bar = data;
  KiwiGtkWorkspaceTabs *source = drop_source(drop);
  if (source && source->popup_offer == drop) {
    g_clear_object(&source->popup_offer);
    g_weak_ref_set(&source->popup_target, NULL);
  }
  if (source == bar && gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(target)) == GTK_WIDGET(bar->box)) {
    restore_order(bar);
  }
  set_drop(bar, NULL, FALSE);
}

static gboolean finish_drop(GdkDrop *drop, KiwiGtkWorkspaceTabs *bar, uint32_t target, gboolean strip,
                            gboolean before, GdkDragAction action, guint32 time) {
  KiwiGtkWorkspaceTabs *source = drop_source(drop);
  if (!source || !action) return FALSE;
  if (source->committed) return TRUE;
  source->committed = TRUE;
  set_drop(bar, NULL, FALSE);
  gboolean accepted;
  if (source != bar)
    accepted = bar->action(TAB_TRANSFER, source->dragged, target, before, source->window);
  else if (strip)
    accepted = !target || bar->action(TAB_REORDER, source->dragged, target, before, 0);
  else
    accepted = bar->action(TAB_DETACH, source->dragged, 0, 0, 0);
  if (accepted && source != bar) {
    GtkNative *native = gtk_widget_get_native(bar->parent);
    GdkSurface *surface = native ? gtk_native_get_surface(native) : NULL;
    if (surface && GDK_IS_TOPLEVEL(surface)) gdk_toplevel_focus(GDK_TOPLEVEL(surface), time);
  }
  gdk_drop_finish(drop, accepted ? action : 0);
  return TRUE;
}

static gboolean commit_drop(GtkDropTargetAsync *target, GdkDrop *drop, double x, double y, gpointer data) {
  KiwiGtkWorkspaceTabs *bar = data;
  GdkDragAction action = preview_drop(target, drop, x, y, data);
  gboolean strip = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(target)) == GTK_WIDGET(bar->box);
  return finish_drop(drop, bar, bar->drop_id, strip, bar->drop_before, action,
                     gtk_event_controller_get_current_event_time(GTK_EVENT_CONTROLLER(target)));
}

static GtkDropTargetAsync *add_drop_target(GtkWidget *widget, KiwiGtkWorkspaceTabs *bar) {
  const char *types[] = { "application/x-kiwi-workspace-tab" };
  GtkDropTargetAsync *drop = gtk_drop_target_async_new(gdk_content_formats_new(types, 1), GDK_ACTION_MOVE | GDK_ACTION_COPY);
  g_signal_connect(drop, "accept", G_CALLBACK(accept_drop), bar);
  g_signal_connect(drop, "drag-enter", G_CALLBACK(preview_drop), bar);
  g_signal_connect(drop, "drag-motion", G_CALLBACK(preview_drop), bar);
  g_signal_connect(drop, "drag-leave", G_CALLBACK(leave_drop), bar);
  g_signal_connect(drop, "drop", G_CALLBACK(commit_drop), bar);
  gtk_widget_add_controller(widget, GTK_EVENT_CONTROLLER(drop));
  return drop;
}

static void remove_hidden(GObject *object, GParamSpec *spec, gpointer data) {
  (void)spec;
  (void)data;
  GtkRevealer *revealer = GTK_REVEALER(object);
  GtkWidget *widget = GTK_WIDGET(revealer);
  GtkWidget *parent = gtk_widget_get_parent(widget);
  if (parent && !gtk_revealer_get_reveal_child(revealer) && !gtk_revealer_get_child_revealed(revealer))
    gtk_box_remove(GTK_BOX(parent), widget);
}

static void set_direction(WorkspaceTab *tab, GtkOrientation orientation) {
  gtk_widget_set_hexpand(GTK_WIDGET(tab->button), orientation == GTK_ORIENTATION_VERTICAL);
  gtk_revealer_set_transition_type(tab->revealer, orientation == GTK_ORIENTATION_HORIZONTAL
      ? GTK_REVEALER_TRANSITION_TYPE_SLIDE_RIGHT : GTK_REVEALER_TRANSITION_TYPE_SLIDE_DOWN);
}

static WorkspaceTab *create_tab(KiwiGtkWorkspaceTabs *bar, uint32_t id) {
  WorkspaceTab *tab = g_new0(WorkspaceTab, 1);
  tab->bar = bar;
  tab->id = id;
  tab->revealer = GTK_REVEALER(gtk_revealer_new());
  g_object_set_data_full(G_OBJECT(tab->revealer), "kiwi-workspace-tab", tab, g_free);
  gtk_revealer_set_transition_duration(tab->revealer, 170);
  tab->row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_widget_add_css_class(tab->row, "kiwi-tab");
  tab->button = GTK_BUTTON(gtk_button_new());
  gtk_widget_set_focus_on_click(GTK_WIDGET(tab->button), FALSE);
  tab->label = GTK_LABEL(gtk_label_new(NULL));
  gtk_label_set_xalign(tab->label, 0);
  gtk_label_set_ellipsize(tab->label, PANGO_ELLIPSIZE_END);
  gtk_label_set_max_width_chars(tab->label, 18);
  gtk_button_set_child(GTK_BUTTON(tab->button), GTK_WIDGET(tab->label));
  g_signal_connect(tab->button, "clicked", G_CALLBACK(select_tab), tab);
  GtkEventController *events = gtk_event_controller_legacy_new();
  gtk_event_controller_set_propagation_phase(events, GTK_PHASE_CAPTURE);
  g_signal_connect(events, "event", G_CALLBACK(tab_button_event), tab);
  gtk_widget_add_controller(GTK_WIDGET(tab->button), events);
  gtk_box_append(GTK_BOX(tab->row), GTK_WIDGET(tab->button));
  GtkWidget *close = gtk_button_new_from_icon_name("window-close-symbolic");
  gtk_widget_set_focus_on_click(close, FALSE);
  gtk_widget_set_tooltip_text(close, "Close tab");
  gtk_accessible_update_property(GTK_ACCESSIBLE(close), GTK_ACCESSIBLE_PROPERTY_LABEL, "Close tab", -1);
  g_signal_connect(close, "clicked", G_CALLBACK(close_tab), tab);
  gtk_box_append(GTK_BOX(tab->row), close);
  GtkDragSource *drag = gtk_drag_source_new();
  gtk_drag_source_set_actions(drag, GDK_ACTION_MOVE | GDK_ACTION_COPY);
  g_signal_connect(drag, "prepare", G_CALLBACK(prepare_drag), tab);
  g_signal_connect(drag, "drag-begin", G_CALLBACK(start_native_drag), tab);
  g_signal_connect(drag, "drag-end", G_CALLBACK(finish_native_drag), tab);
  g_signal_connect(drag, "drag-cancel", G_CALLBACK(cancel_native_drag), tab);
  gtk_widget_add_controller(GTK_WIDGET(tab->button), GTK_EVENT_CONTROLLER(drag));
  gtk_revealer_set_child(tab->revealer, tab->row);
  set_direction(tab, bar->orientation);
  gtk_box_append(bar->tabs, GTK_WIDGET(tab->revealer));
  return tab;
}

static gboolean scroll_tabs(GtkEventControllerScroll *controller, double dx, double dy, gpointer data) {
  (void)controller;
  KiwiGtkWorkspaceTabs *bar = data;
  if (bar->orientation != GTK_ORIENTATION_HORIZONTAL || dy == 0 || dx != 0) return FALSE;
  GtkAdjustment *position = gtk_scrolled_window_get_hadjustment(bar->scroll);
  gtk_adjustment_set_value(position, gtk_adjustment_get_value(position)
                                     + dy * gtk_adjustment_get_step_increment(position));
  return TRUE;
}

static gboolean scroll_to_selected(GtkWidget *widget, GdkFrameClock *clock, gpointer data) {
  (void)widget;
  (void)clock;
  KiwiGtkWorkspaceTabs *bar = data;
  WorkspaceTab *tab = g_hash_table_lookup(bar->items, GUINT_TO_POINTER(bar->selected));
  if (tab) {
    graphene_rect_t bounds;
    if (gtk_widget_compute_bounds(GTK_WIDGET(tab->revealer), GTK_WIDGET(bar->tabs), &bounds)) {
      if (bar->orientation == GTK_ORIENTATION_HORIZONTAL)
        gtk_adjustment_clamp_page(gtk_scrolled_window_get_hadjustment(bar->scroll),
                                  bounds.origin.x, bounds.origin.x + bounds.size.width);
      else
        gtk_adjustment_clamp_page(gtk_scrolled_window_get_vadjustment(bar->scroll),
                                  bounds.origin.y, bounds.origin.y + bounds.size.height);
    }
    if (!gtk_revealer_get_child_revealed(tab->revealer)) return G_SOURCE_CONTINUE;
  }
  bar->scroll_tick = 0;
  return G_SOURCE_REMOVE;
}

KiwiGtkWorkspaceTabs *kiwi_gtk_workspace_tabs_new(GtkWidget *parent) {
  KiwiGtkWorkspaceTabs *bar = g_new0(KiwiGtkWorkspaceTabs, 1);
  bar->parent = parent;
  bar->items = g_hash_table_new(g_direct_hash, g_direct_equal);
  GdkDisplay *display = gtk_widget_get_display(parent);
  if (!g_object_get_data(G_OBJECT(display), "kiwi-workspace-tabs-css")) {
    GtkCssProvider *style = gtk_css_provider_new();
    gtk_css_provider_load_from_string(style,
        "popover.kiwi-tab-bar > contents { background: #252a33; color: #d8dee9; margin: 0;"
        " border: 0; padding: 0; border-radius: 0; box-shadow: none; }"
        ".kiwi-tab-strip { padding: 4px; }"
        ".kiwi-tab-strip button { color: #d8dee9; border: 0; box-shadow: none;"
        " min-height: 28px; min-width: 22px; padding: 0 5px; background: transparent; }"
        ".kiwi-tab { background: #303640; border-radius: 6px; }"
        ".kiwi-tab.marked { background: #3e4c60; }"
        ".kiwi-tab.selected { background: #47566b; }"
        ".kiwi-tab:hover, .kiwi-tab-strip > button:hover { background: #50596a; }"
        ".kiwi-tab button:hover, .kiwi-tab button:active { background: transparent; }"
        ".kiwi-tab.dragging { opacity: 0.4; }"
        ".kiwi-tab-drag label { background: #47566b; color: #d8dee9; border-radius: 6px;"
        " padding: 7px 12px; font-weight: bold; }"
        ".kiwi-tab-strip.horizontal .drop-before { box-shadow: inset 3px 0 #93bbfc; }"
        ".kiwi-tab-strip.horizontal .drop-after { box-shadow: inset -3px 0 #93bbfc; }"
        ".kiwi-tab-strip.vertical .drop-before { box-shadow: inset 0 3px #93bbfc; }"
        ".kiwi-tab-strip.vertical .drop-after { box-shadow: inset 0 -3px #93bbfc; }");
    gtk_style_context_add_provider_for_display(display, GTK_STYLE_PROVIDER(style), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(style);
    g_object_set_data(G_OBJECT(display), "kiwi-workspace-tabs-css", GINT_TO_POINTER(1));
  }
  GtkWidget *popup = gtk_popover_new();
  bar->popup = GTK_POPOVER(popup);
  g_weak_ref_init(&bar->popup_target, NULL);
  g_object_set_data(G_OBJECT(popup), "kiwi-workspace-tabs", bar);
  gtk_widget_add_css_class(popup, "kiwi-tab-bar");
  gtk_widget_set_can_focus(popup, FALSE);
  gtk_popover_set_has_arrow(bar->popup, FALSE);
  gtk_popover_set_autohide(bar->popup, FALSE);
  gtk_widget_set_parent(popup, parent);
  bar->box = GTK_BOX(gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4));
  bar->tabs = GTK_BOX(gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4));
  gtk_widget_add_css_class(GTK_WIDGET(bar->box), "kiwi-tab-strip");
  bar->scroll = GTK_SCROLLED_WINDOW(gtk_scrolled_window_new());
  gtk_widget_set_hexpand(GTK_WIDGET(bar->scroll), TRUE);
  gtk_widget_set_vexpand(GTK_WIDGET(bar->scroll), TRUE);
  gtk_scrolled_window_set_child(bar->scroll, GTK_WIDGET(bar->tabs));
  GtkEventController *wheel = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
  gtk_event_controller_set_propagation_phase(wheel, GTK_PHASE_CAPTURE);
  g_signal_connect(wheel, "scroll", G_CALLBACK(scroll_tabs), bar);
  gtk_widget_add_controller(GTK_WIDGET(bar->scroll), wheel);
  gtk_box_append(bar->box, GTK_WIDGET(bar->scroll));
  GtkWidget *add = gtk_button_new_from_icon_name("tab-new-symbolic");
  gtk_widget_set_focus_on_click(add, FALSE);
  gtk_widget_set_tooltip_text(add, "New tab");
  gtk_accessible_update_property(GTK_ACCESSIBLE(add), GTK_ACCESSIBLE_PROPERTY_LABEL, "New tab", -1);
  g_signal_connect(add, "clicked", G_CALLBACK(add_tab), bar);
  gtk_box_append(bar->box, add);
  gtk_popover_set_child(bar->popup, GTK_WIDGET(bar->box));
  add_drop_target(GTK_WIDGET(bar->box), bar);
  bar->window_drop = add_drop_target(parent, bar);
  return bar;
}

static void place_bar(KiwiGtkWorkspaceTabs *bar, GtkPositionType edge, int thickness) {
  int width = gtk_widget_get_width(bar->parent), height = gtk_widget_get_height(bar->parent);
  gboolean horizontal = edge == GTK_POS_TOP || edge == GTK_POS_BOTTOM;
  GdkRectangle anchor = { edge == GTK_POS_RIGHT ? width - 1 : 0, edge == GTK_POS_BOTTOM ? height - 1 : 0,
                           horizontal ? width : 1, horizontal ? 1 : height };
  int bar_width = horizontal ? width : thickness;
  int bar_height = horizontal ? thickness : height;
  if (bar->width == bar_width && bar->height == bar_height && bar->edge == edge &&
      gdk_rectangle_equal(&bar->anchor, &anchor) && gtk_widget_get_visible(GTK_WIDGET(bar->popup))) return;
  bar->width = bar_width;
  bar->height = bar_height;
  bar->edge = edge;
  bar->anchor = anchor;
  GtkPositionType facing = edge == GTK_POS_TOP ? GTK_POS_BOTTOM : edge == GTK_POS_BOTTOM ? GTK_POS_TOP
      : edge == GTK_POS_LEFT ? GTK_POS_RIGHT : GTK_POS_LEFT;
  gtk_popover_set_position(bar->popup, facing);
  gtk_widget_set_size_request(GTK_WIDGET(bar->box), MAX(1, bar_width - 2), MAX(1, bar_height - 1));
  gtk_popover_set_pointing_to(bar->popup, &anchor);
  if (!gtk_widget_get_visible(GTK_WIDGET(bar->popup))) gtk_popover_popup(bar->popup);
  gtk_popover_present(bar->popup);
}

void kiwi_gtk_workspace_tabs_sync(KiwiGtkWorkspaceTabs *bar, const KiwiGtkWorkspaceTab *entries,
                                   unsigned count, uint32_t selected, GtkPositionType edge,
                                   int thickness, uint32_t window, KiwiGtkTabAction action) {
  bar->action = action;
  bar->window = window;
  GtkOrientation orientation = edge == GTK_POS_TOP || edge == GTK_POS_BOTTOM
      ? GTK_ORIENTATION_HORIZONTAL : GTK_ORIENTATION_VERTICAL;
  bar->orientation = orientation;
  gtk_orientable_set_orientation(GTK_ORIENTABLE(bar->box), orientation);
  gtk_orientable_set_orientation(GTK_ORIENTABLE(bar->tabs), orientation);
  gtk_scrolled_window_set_policy(bar->scroll,
      orientation == GTK_ORIENTATION_HORIZONTAL ? GTK_POLICY_EXTERNAL : GTK_POLICY_NEVER,
      orientation == GTK_ORIENTATION_VERTICAL ? GTK_POLICY_EXTERNAL : GTK_POLICY_NEVER);
  GHashTableIter iter;
  gpointer value;
  g_hash_table_iter_init(&iter, bar->items);
  while (g_hash_table_iter_next(&iter, NULL, &value)) ((WorkspaceTab *)value)->seen = FALSE;
  for (unsigned index = 0; index < count; index++) {
    WorkspaceTab *tab = g_hash_table_lookup(bar->items, GUINT_TO_POINTER(entries[index].id));
    if (tab) tab->seen = TRUE;
  }
  GtkWidget *previous = NULL;
  for (unsigned index = 0; index < count; index++) {
    const KiwiGtkWorkspaceTab *entry = &entries[index];
    gpointer key = GUINT_TO_POINTER(entry->id);
    WorkspaceTab *tab = g_hash_table_lookup(bar->items, key);
    if (!tab) {
      tab = create_tab(bar, entry->id);
      g_hash_table_insert(bar->items, key, tab);
    }
    tab->seen = TRUE;
    tab->order = index;
    set_direction(tab, orientation);
    char *title = g_utf8_make_valid(entry->title, -1);
    gtk_label_set_text(tab->label, title);
    gtk_widget_set_tooltip_text(GTK_WIDGET(tab->button), title);
    g_free(title);
    tab->marked = entry->marked;
    gtk_accessible_update_state(GTK_ACCESSIBLE(tab->button), GTK_ACCESSIBLE_STATE_SELECTED,
                                tab->marked || entry->id == selected, -1);
    if (tab->marked) gtk_widget_add_css_class(tab->row, "marked");
    else gtk_widget_remove_css_class(tab->row, "marked");
    if (entry->id == selected) gtk_widget_add_css_class(tab->row, "selected");
    else gtk_widget_remove_css_class(tab->row, "selected");
    GtkWidget *widget = GTK_WIDGET(tab->revealer);
    GtkWidget *sibling = gtk_widget_get_prev_sibling(widget);
    while (sibling) {
      WorkspaceTab *candidate = g_object_get_data(G_OBJECT(sibling), "kiwi-workspace-tab");
      if (candidate->seen && g_hash_table_contains(bar->items, GUINT_TO_POINTER(candidate->id))) break;
      sibling = gtk_widget_get_prev_sibling(sibling);
    }
    if (!bar->drag && sibling != previous)
      gtk_box_reorder_child_after(bar->tabs, widget, previous);
    gtk_revealer_set_reveal_child(tab->revealer, TRUE);
    previous = widget;
  }
  g_hash_table_iter_init(&iter, bar->items);
  while (g_hash_table_iter_next(&iter, NULL, &value)) {
    WorkspaceTab *tab = value;
    if (tab->seen) continue;
    g_hash_table_iter_remove(&iter);
    GtkRevealer *revealer = g_object_ref(tab->revealer);
    g_signal_connect(revealer, "notify::child-revealed", G_CALLBACK(remove_hidden), NULL);
    gtk_widget_set_sensitive(GTK_WIDGET(revealer), FALSE);
    gtk_revealer_set_reveal_child(revealer, FALSE);
    remove_hidden(G_OBJECT(revealer), NULL, NULL);
    g_object_unref(revealer);
  }
  if (bar->selected != selected || bar->edge != edge) {
    bar->selected = selected;
    if (!bar->scroll_tick)
      bar->scroll_tick = gtk_widget_add_tick_callback(GTK_WIDGET(bar->tabs), scroll_to_selected, bar, NULL);
  }
  place_bar(bar, edge, thickness);
}

void kiwi_gtk_workspace_tabs_destroy(KiwiGtkWorkspaceTabs *bar) {
  if (!bar) return;
  bar->disposing = TRUE;
  kiwi_gtk_workspace_tabs_cancel(bar);
  g_object_set_data(G_OBJECT(bar->popup), "kiwi-workspace-tabs", NULL);
  g_clear_object(&bar->popup_offer);
  g_weak_ref_clear(&bar->popup_target);
  gtk_widget_remove_controller(bar->parent, GTK_EVENT_CONTROLLER(bar->window_drop));
  if (bar->scroll_tick) gtk_widget_remove_tick_callback(GTK_WIDGET(bar->tabs), bar->scroll_tick);
  gtk_widget_unparent(GTK_WIDGET(bar->popup));
  g_hash_table_unref(bar->items);
  g_free(bar);
}
