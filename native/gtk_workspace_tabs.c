#include "gtk_workspace_tabs.h"

enum { TAB_SELECT = 1, TAB_CLOSE, TAB_NEW, TAB_REORDER };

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
  uint32_t selected;
  guint scroll_tick;
};

typedef struct {
  KiwiGtkWorkspaceTabs *bar;
  uint32_t id;
  GtkRevealer *revealer;
  GtkButton *button;
  GtkLabel *label;
  GtkWidget *row;
  uint32_t drop_id;
  gboolean dragging, drop_before;
  gboolean seen, marked, extend;
} WorkspaceTab;

static void add_tab(GtkButton *button, gpointer data) {
  (void)button;
  KiwiGtkWorkspaceTabs *bar = data;
  bar->action(TAB_NEW, 0, 0, 0);
}

static void select_tab(GtkButton *button, gpointer data) {
  (void)button;
  WorkspaceTab *tab = data;
  gboolean extend = tab->extend;
  tab->extend = FALSE;
  tab->bar->action(TAB_SELECT, tab->id, 0, extend);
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
  tab->bar->action(TAB_CLOSE, tab->id, 0, 0);
}

static void set_drop(WorkspaceTab *tab, WorkspaceTab *target, gboolean before) {
  WorkspaceTab *old = g_hash_table_lookup(tab->bar->items, GUINT_TO_POINTER(tab->drop_id));
  if (old) {
    gtk_widget_remove_css_class(old->row, "drop-before");
    gtk_widget_remove_css_class(old->row, "drop-after");
  }
  tab->drop_id = target ? target->id : 0;
  tab->drop_before = before;
  if (target) gtk_widget_add_css_class(target->row, before ? "drop-before" : "drop-after");
}

static void style_drag(WorkspaceTab *source, gboolean active) {
  GHashTableIter iter;
  gpointer value;
  g_hash_table_iter_init(&iter, source->bar->items);
  while (g_hash_table_iter_next(&iter, NULL, &value)) {
    WorkspaceTab *tab = value;
    if (active && (tab == source || (source->marked && tab->marked)))
      gtk_widget_add_css_class(tab->row, "dragging");
    else
      gtk_widget_remove_css_class(tab->row, "dragging");
  }
}

static void update_drag(GtkGestureDrag *drag, double dx, double dy, gpointer data) {
  WorkspaceTab *tab = data;
  GtkWidget *button = GTK_WIDGET(tab->button);
  double x, y;
  if (!gtk_gesture_drag_get_start_point(drag, &x, &y)) return;
  if (!tab->dragging) {
    if (!gtk_drag_check_threshold(button, x, y, x + dx, y + dy)) return;
    if (!gtk_gesture_set_state(GTK_GESTURE(drag), GTK_EVENT_SEQUENCE_CLAIMED)) return;
    tab->dragging = TRUE;
    style_drag(tab, TRUE);
    gtk_widget_set_cursor_from_name(button, "grabbing");
  }
  graphene_point_t origin = GRAPHENE_POINT_INIT(x + dx, y + dy), point;
  GtkWidget *scroll = GTK_WIDGET(tab->bar->scroll);
  if (gtk_widget_compute_point(button, scroll, &origin, &point)
      && gtk_widget_contains(scroll, point.x, point.y)) {
    GHashTableIter iter;
    gpointer value;
    g_hash_table_iter_init(&iter, tab->bar->items);
    while (g_hash_table_iter_next(&iter, NULL, &value)) {
      WorkspaceTab *target = value;
      if (target == tab || (tab->marked && target->marked)
          || !gtk_widget_compute_point(button, target->row, &origin, &point)
          || !gtk_widget_contains(target->row, point.x, point.y)) continue;
      gboolean before = tab->bar->orientation == GTK_ORIENTATION_HORIZONTAL
          ? point.x < gtk_widget_get_width(target->row) / 2.0
          : point.y < gtk_widget_get_height(target->row) / 2.0;
      if (target->id != tab->drop_id || before != tab->drop_before) set_drop(tab, target, before);
      return;
    }
  }
  if (tab->drop_id) set_drop(tab, NULL, FALSE);
}

static void reset_drag(WorkspaceTab *tab) {
  tab->dragging = FALSE;
  set_drop(tab, NULL, FALSE);
  style_drag(tab, FALSE);
  gtk_widget_set_cursor(GTK_WIDGET(tab->button), NULL);
}

static void end_drag(GtkGestureDrag *drag, double dx, double dy, gpointer data) {
  WorkspaceTab *tab = data;
  if (!tab->dragging) return;
  update_drag(drag, dx, dy, tab);
  uint32_t drop_id = tab->drop_id;
  gboolean before = tab->drop_before;
  reset_drag(tab);
  if (drop_id) tab->bar->action(TAB_REORDER, tab->id, drop_id, before);
}

static void cancel_drag(GtkGesture *gesture, GdkEventSequence *sequence, gpointer data) {
  (void)gesture;
  (void)sequence;
  WorkspaceTab *tab = data;
  if (tab->dragging) reset_drag(tab);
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
  /* keep the gesture local to the bar's popup on both GDK backends */
  GtkGesture *drag = gtk_gesture_drag_new();
  gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(drag), GDK_BUTTON_PRIMARY);
  gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(drag), GTK_PHASE_CAPTURE);
  g_signal_connect(drag, "drag-update", G_CALLBACK(update_drag), tab);
  g_signal_connect(drag, "drag-end", G_CALLBACK(end_drag), tab);
  g_signal_connect(drag, "cancel", G_CALLBACK(cancel_drag), tab);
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
        ".kiwi-tab.dragging { opacity: 0.6; }"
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
      gdk_rectangle_equal(&bar->anchor, &anchor)) return;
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
                                   int thickness, KiwiGtkTabAction action) {
  bar->action = action;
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
    if (sibling != previous)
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
  if (bar->scroll_tick) gtk_widget_remove_tick_callback(GTK_WIDGET(bar->tabs), bar->scroll_tick);
  gtk_widget_unparent(GTK_WIDGET(bar->popup));
  g_hash_table_unref(bar->items);
  g_free(bar);
}
