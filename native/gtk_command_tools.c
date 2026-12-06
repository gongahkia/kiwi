#include "gtk_command_tools.h"
#include <string.h>

enum { EDIT = 1, BLOCKS, RESULTS, TEMPLATE };
enum { CLOSE = 1, INSERT, RUN, OPEN_BLOCK, COPY_FIELD, COPY_ROW, SAVE_TEMPLATE };
enum { MAX_DRAFT_BYTES = 8192, MAX_ROWS = 4096, MAX_COLUMNS = 16 };

typedef struct {
  char **cells;
  char *searchable;
  uint32_t id;
} ToolRow;

struct KiwiGtkCommandTools {
  GtkWindow *window;
  GtkLabel *status;
  GtkLabel *count;
  GtkWidget *editor;
  GtkTextBuffer *draft;
  GtkEntry *destination;
  GtkSearchEntry *filter_entry;
  GtkCustomFilter *filter;
  char **needle;
  GtkDropDown *columns;
  GtkColumnView *view;
  GtkSingleSelection *selection;
  GListStore *rows;
  GListModel *visible_rows;
  KiwiGtkToolsAction action;
  uint32_t column_count;
  int kind;
  gboolean finished;
  gboolean partial;
  gboolean preedit;
};

static void row_free(gpointer data) {
  ToolRow *row = data;
  g_strfreev(row->cells);
  g_free(row->searchable);
  g_free(row);
}

static ToolRow *row_at(gpointer object) {
  return object == NULL ? NULL : g_object_get_data(G_OBJECT(object), "kiwi-tools-row");
}

static void refresh_count(KiwiGtkCommandTools *tools) {
  char text[96];
  g_snprintf(text, sizeof(text), "%u of %u rows%s%s",
             g_list_model_get_n_items(tools->visible_rows),
             g_list_model_get_n_items(G_LIST_MODEL(tools->rows)),
             tools->finished ? "" : "   ·   Streaming", tools->partial ? "   ·   Partial" : "");
  gtk_label_set_text(tools->count, text);
}

static void emit_action(KiwiGtkCommandTools *tools, uint32_t action) {
  if (action == CLOSE) {
    tools->action(action, 0, 0, NULL);
  } else if (action == SAVE_TEMPLATE) {
    tools->action(action, 0, 0, gtk_editable_get_text(GTK_EDITABLE(tools->destination)));
  } else if (tools->draft != NULL) {
    GtkTextIter start, finish;
    gtk_text_buffer_get_bounds(tools->draft, &start, &finish);
    char *text = gtk_text_buffer_get_text(tools->draft, &start, &finish, TRUE);
    tools->action(action, 0, 0, text);
    g_free(text);
  } else {
    ToolRow *row = row_at(gtk_single_selection_get_selected_item(tools->selection));
    if (row == NULL) return;
    uint32_t column = tools->columns == NULL ? 1 : gtk_drop_down_get_selected(tools->columns) + 1;
    tools->action(action, row->id, column, NULL);
  }
}

static gboolean close_requested(GtkWindow *window, gpointer data) {
  (void)window;
  emit_action(data, CLOSE);
  return TRUE;
}

static void preedit_changed(GtkWidget *widget, const char *text, gpointer data) {
  (void)widget;
  KiwiGtkCommandTools *tools = data;
  tools->preedit = text != NULL && *text != '\0';
}

static void activate_row(GtkColumnView *view, guint position, gpointer data) {
  (void)view;
  KiwiGtkCommandTools *tools = data;
  gtk_single_selection_set_selected(tools->selection, position);
  emit_action(tools, OPEN_BLOCK);
}

static void activate_filter(GtkSearchEntry *entry, gpointer data) {
  (void)entry;
  emit_action(data, OPEN_BLOCK);
}

static gboolean focus_within(KiwiGtkCommandTools *tools, GtkWidget *widget) {
  GtkWidget *focus = gtk_root_get_focus(GTK_ROOT(tools->window));
  return widget != NULL && focus != NULL && (focus == widget || gtk_widget_is_ancestor(focus, widget));
}

static void sort_selected_column(KiwiGtkCommandTools *tools) {
  guint index = gtk_drop_down_get_selected(tools->columns);
  GtkColumnViewColumn *column = g_list_model_get_item(gtk_column_view_get_columns(tools->view), index);
  if (column == NULL) return;
  gtk_column_view_sort_by_column(tools->view, column, GTK_SORT_ASCENDING);
  g_object_unref(column);
}

static gboolean key_pressed(GtkEventControllerKey *keys, guint key, guint code, GdkModifierType mods, gpointer data) {
  (void)keys;
  (void)code;
  KiwiGtkCommandTools *tools = data;
  if (tools->preedit && (key == GDK_KEY_Escape || key == GDK_KEY_Return || key == GDK_KEY_KP_Enter)) return FALSE;
  gboolean control = (mods & GDK_CONTROL_MASK) != 0;
  gboolean shift = (mods & GDK_SHIFT_MASK) != 0;
  if (key == GDK_KEY_Escape) {
    emit_action(tools, CLOSE);
    return TRUE;
  }
  if (tools->kind == TEMPLATE) {
    if (control && (key == GDK_KEY_a || key == GDK_KEY_A)) {
      gtk_widget_grab_focus(GTK_WIDGET(tools->destination));
      gtk_editable_select_region(GTK_EDITABLE(tools->destination), 0, -1);
      return TRUE;
    }
    return FALSE;
  }
  if (tools->draft != NULL) {
    if (!control || (key != GDK_KEY_Return && key != GDK_KEY_KP_Enter)) return FALSE;
    emit_action(tools, shift ? RUN : INSERT);
    return TRUE;
  }

  GtkWidget *filter = GTK_WIDGET(tools->filter_entry);
  gboolean filtering = focus_within(tools, filter);
  if (filtering && (key == GDK_KEY_Down || key == GDK_KEY_Up)) {
    guint count = g_list_model_get_n_items(tools->visible_rows);
    guint current = gtk_single_selection_get_selected(tools->selection);
    if (count > 0) {
      guint index = current == GTK_INVALID_LIST_POSITION ? 0 :
        key == GDK_KEY_Down ? MIN(current + 1, count - 1) : (current > 0 ? current - 1 : 0);
      gtk_widget_grab_focus(GTK_WIDGET(tools->view));
      gtk_column_view_scroll_to(tools->view, index, NULL,
                                  GTK_LIST_SCROLL_SELECT | GTK_LIST_SCROLL_FOCUS, NULL);
    }
    return TRUE;
  }
  if (control && (key == GDK_KEY_f || key == GDK_KEY_F))
    return gtk_widget_grab_focus(filter);
  if (control && (key == GDK_KEY_c || key == GDK_KEY_C) &&
      (!filtering || !gtk_editable_get_selection_bounds(GTK_EDITABLE(filter), NULL, NULL))) {
    emit_action(tools, shift ? COPY_ROW : COPY_FIELD);
    return TRUE;
  }
  if (tools->columns != NULL && control && (key == GDK_KEY_s || key == GDK_KEY_S)) {
    sort_selected_column(tools);
    return TRUE;
  }
  if (tools->columns != NULL && focus_within(tools, GTK_WIDGET(tools->view)) &&
      (key == GDK_KEY_Left || key == GDK_KEY_Right)) {
    guint index = gtk_drop_down_get_selected(tools->columns);
    index = key == GDK_KEY_Left ? (index > 0 ? index - 1 : 0) : MIN(index + 1, tools->column_count - 1);
    gtk_drop_down_set_selected(tools->columns, index);
    return TRUE;
  }
  return FALSE;
}

static void clicked(GtkButton *button, gpointer data) {
  emit_action(data, GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(button), "kiwi-tools-action")));
}

static GtkWidget *button_new(GtkBox *box, const char *label, uint32_t action, KiwiGtkCommandTools *tools) {
  GtkWidget *button = gtk_button_new_with_label(label);
  g_object_set_data(G_OBJECT(button), "kiwi-tools-action", GUINT_TO_POINTER(action));
  g_signal_connect(button, "clicked", G_CALLBACK(clicked), tools);
  gtk_box_append(box, button);
  return button;
}

static void check_draft(GtkTextBuffer *buffer, GtkTextIter *where, char *text, int length, gpointer data) {
  (void)where;
  KiwiGtkCommandTools *tools = data;
  GtkTextIter start, finish;
  gtk_text_buffer_get_bounds(buffer, &start, &finish);
  char *current = gtk_text_buffer_get_text(buffer, &start, &finish, TRUE);
  gboolean fits = strlen(current) + (size_t)length <= MAX_DRAFT_BYTES;
  g_free(current);
  if (!fits) {
    g_signal_stop_emission_by_name(buffer, "insert-text");
    gtk_label_set_text(tools->status, "Draft is limited to 8 KiB");
    return;
  }
  for (int offset = 0; offset < length; ++offset) {
    unsigned char value = (unsigned char)text[offset];
    if ((value < 32 && value != '\n' && value != '\r' && value != '\t') || value == 127 ||
        (value == 194 && offset + 1 < length && (unsigned char)text[offset + 1] >= 128 &&
         (unsigned char)text[offset + 1] <= 159)) {
      g_signal_stop_emission_by_name(buffer, "insert-text");
      gtk_label_set_text(tools->status, "Unsupported control character");
      return;
    }
  }
}

static void clear_draft_status(GtkTextBuffer *buffer, gpointer data) {
  (void)buffer;
  KiwiGtkCommandTools *tools = data;
  gtk_label_set_text(tools->status, "");
}

static GtkWidget *build_editor(KiwiGtkCommandTools *tools, GtkScrolledWindow *scroll, GtkBox *actions) {
  GtkWidget *editor = gtk_text_view_new();
  tools->editor = editor;
  gtk_text_view_set_monospace(GTK_TEXT_VIEW(editor), TRUE);
  gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(editor), GTK_WRAP_WORD_CHAR);
  gtk_text_view_set_left_margin(GTK_TEXT_VIEW(editor), 8);
  gtk_text_view_set_right_margin(GTK_TEXT_VIEW(editor), 8);
  gtk_text_view_set_top_margin(GTK_TEXT_VIEW(editor), 8);
  gtk_accessible_update_property(GTK_ACCESSIBLE(editor), GTK_ACCESSIBLE_PROPERTY_LABEL, "Command draft", -1);
  tools->draft = gtk_text_view_get_buffer(GTK_TEXT_VIEW(editor));
  g_signal_connect(tools->draft, "insert-text", G_CALLBACK(check_draft), tools);
  g_signal_connect(tools->draft, "changed", G_CALLBACK(clear_draft_status), tools);
  g_signal_connect(editor, "preedit-changed", G_CALLBACK(preedit_changed), tools);
  gtk_scrolled_window_set_child(scroll, editor);
  GtkWidget *insert = button_new(actions, "Insert", INSERT, tools);
  gtk_widget_set_tooltip_text(insert, "Insert at the shell prompt (Ctrl+Enter)");
  GtkWidget *run = button_new(actions, "Run", RUN, tools);
  gtk_widget_set_tooltip_text(run, "Insert and send Enter (Ctrl+Shift+Enter)");
  gtk_widget_add_css_class(run, "suggested-action");
  return editor;
}

static void filter_changed(GtkEditable *entry, gpointer data) {
  KiwiGtkCommandTools *tools = data;
  g_free(*tools->needle);
  *tools->needle = g_ascii_strdown(gtk_editable_get_text(entry), -1);
  gtk_filter_changed(GTK_FILTER(tools->filter), GTK_FILTER_CHANGE_DIFFERENT);
  gtk_single_selection_set_selected(tools->selection, 0);
  refresh_count(tools);
}

static gboolean matches_filter(gpointer item, gpointer data) {
  char **needle = data;
  ToolRow *row = row_at(item);
  return **needle == '\0' || strstr(row->searchable, *needle) != NULL;
}

static void filter_free(gpointer data) {
  char **needle = data;
  g_free(*needle);
  g_free(needle);
}

static gint sort_field(gconstpointer left, gconstpointer right, gpointer data) {
  guint column = GPOINTER_TO_UINT(data);
  return g_ascii_strcasecmp(row_at((gpointer)left)->cells[column], row_at((gpointer)right)->cells[column]);
}

static void cell_click(GtkGestureClick *gesture, int presses, double x, double y, gpointer data) {
  (void)presses;
  (void)x;
  (void)y;
  GtkListItem *item = data;
  GtkWidget *label = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(gesture));
  KiwiGtkCommandTools *tools = g_object_get_data(G_OBJECT(label), "kiwi-tools");
  guint column = GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(label), "kiwi-tools-column"));
  gtk_drop_down_set_selected(tools->columns, column);
  gtk_single_selection_set_selected(tools->selection, gtk_list_item_get_position(item));
}

static void setup_cell(GtkSignalListItemFactory *factory, GtkListItem *item, gpointer data) {
  KiwiGtkCommandTools *tools = data;
  GtkWidget *label = gtk_label_new(NULL);
  gtk_label_set_xalign(GTK_LABEL(label), 0.0f);
  gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
  gtk_widget_set_margin_start(label, 4);
  gtk_widget_set_margin_end(label, 4);
  if (tools->columns != NULL) {
    g_object_set_data(G_OBJECT(label), "kiwi-tools", tools);
    g_object_set_data(G_OBJECT(label), "kiwi-tools-column", g_object_get_data(G_OBJECT(factory), "kiwi-tools-column"));
    GtkGesture *click = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click), GDK_BUTTON_PRIMARY);
    g_signal_connect_object(click, "pressed", G_CALLBACK(cell_click), item, 0);
    gtk_widget_add_controller(label, GTK_EVENT_CONTROLLER(click));
  }
  gtk_list_item_set_child(item, label);
}

static void bind_cell(GtkSignalListItemFactory *factory, GtkListItem *item, gpointer data) {
  (void)factory;
  guint column = GPOINTER_TO_UINT(data);
  const char *text = row_at(gtk_list_item_get_item(item))->cells[column];
  GtkWidget *label = gtk_list_item_get_child(item);
  gtk_label_set_text(GTK_LABEL(label), text);
  gtk_widget_set_tooltip_text(label, *text == '\0' ? NULL : text);
}

static GtkWidget *build_table(KiwiGtkCommandTools *tools, GtkBox *content, GtkScrolledWindow *scroll,
                               GtkBox *actions, const char *const *columns) {
  tools->filter_entry = GTK_SEARCH_ENTRY(gtk_search_entry_new());
  const char *placeholder = tools->kind == BLOCKS ? "Filter command blocks" : "Filter rows";
  gtk_search_entry_set_placeholder_text(tools->filter_entry, placeholder);
  gtk_editable_set_max_width_chars(GTK_EDITABLE(tools->filter_entry), 60);
  gtk_accessible_update_property(GTK_ACCESSIBLE(tools->filter_entry), GTK_ACCESSIBLE_PROPERTY_LABEL, placeholder, -1);
  gtk_box_prepend(content, GTK_WIDGET(tools->filter_entry));
  GtkEditable *text = gtk_editable_get_delegate(GTK_EDITABLE(tools->filter_entry));
  if (text != NULL) {
    gtk_text_set_max_length(GTK_TEXT(text), 256);
    g_signal_connect(text, "preedit-changed", G_CALLBACK(preedit_changed), tools);
  }

  tools->rows = g_list_store_new(G_TYPE_OBJECT);
  tools->needle = g_new(char *, 1);
  *tools->needle = g_strdup("");
  tools->filter = gtk_custom_filter_new(matches_filter, tools->needle, filter_free);
  GtkFilterListModel *filtered = gtk_filter_list_model_new(G_LIST_MODEL(tools->rows), GTK_FILTER(tools->filter));
  GtkSortListModel *sorted = gtk_sort_list_model_new(G_LIST_MODEL(filtered), NULL);
  tools->visible_rows = G_LIST_MODEL(sorted);
  tools->selection = gtk_single_selection_new(tools->visible_rows);
  tools->view = GTK_COLUMN_VIEW(gtk_column_view_new(GTK_SELECTION_MODEL(tools->selection)));
  gtk_column_view_set_show_row_separators(tools->view, TRUE);
  gtk_column_view_set_show_column_separators(tools->view, TRUE);
  gtk_scrolled_window_set_child(scroll, GTK_WIDGET(tools->view));
  gtk_sort_list_model_set_sorter(sorted, gtk_column_view_get_sorter(tools->view));

  tools->count = GTK_LABEL(gtk_label_new(NULL));
  gtk_widget_add_css_class(GTK_WIDGET(tools->count), "dim-label");
  gtk_box_prepend(actions, GTK_WIDGET(tools->count));
  if (tools->kind == BLOCKS) {
    GtkWidget *open = button_new(actions, "Open Output", OPEN_BLOCK, tools);
    gtk_widget_add_css_class(open, "suggested-action");
    g_signal_connect(tools->view, "activate", G_CALLBACK(activate_row), tools);
    g_signal_connect(tools->filter_entry, "activate", G_CALLBACK(activate_filter), tools);
  } else {
    tools->columns = GTK_DROP_DOWN(gtk_drop_down_new_from_strings(columns));
    gtk_accessible_update_property(GTK_ACCESSIBLE(tools->columns), GTK_ACCESSIBLE_PROPERTY_LABEL, "Column to copy or sort", -1);
    gtk_box_append(actions, GTK_WIDGET(tools->columns));
    button_new(actions, "Copy Field", COPY_FIELD, tools);
    button_new(actions, "Copy Row", COPY_ROW, tools);
  }
  for (guint column = 0; column < tools->column_count; ++column) {
    GtkListItemFactory *factory = gtk_signal_list_item_factory_new();
    g_object_set_data(G_OBJECT(factory), "kiwi-tools-column", GUINT_TO_POINTER(column));
    g_signal_connect(factory, "setup", G_CALLBACK(setup_cell), tools);
    g_signal_connect(factory, "bind", G_CALLBACK(bind_cell), GUINT_TO_POINTER(column));
    GtkColumnViewColumn *field = gtk_column_view_column_new(columns[column], factory);
    gtk_column_view_column_set_resizable(field, TRUE);
    gtk_column_view_column_set_expand(field, tools->kind == RESULTS || column != 1);
    GtkSorter *sorter = GTK_SORTER(gtk_custom_sorter_new(sort_field, GUINT_TO_POINTER(column), NULL));
    gtk_column_view_column_set_sorter(field, sorter);
    g_object_unref(sorter);
    gtk_column_view_append_column(tools->view, field);
    g_object_unref(field);
  }
  g_signal_connect(tools->filter_entry, "changed", G_CALLBACK(filter_changed), tools);
  refresh_count(tools);
  return GTK_WIDGET(tools->filter_entry);
}

static void save_destination(GtkEntry *entry, gpointer data) {
  (void)entry;
  emit_action(data, SAVE_TEMPLATE);
}

static GtkWidget *build_template(KiwiGtkCommandTools *tools, GtkBox *content, GtkScrolledWindow *scroll,
                                 GtkBox *actions, const char *preview, const char *destination) {
  GtkWidget *summary = gtk_label_new("Review the startup command and directory for each pane.");
  gtk_label_set_xalign(GTK_LABEL(summary), 0.0f);
  gtk_box_prepend(content, summary);
  GtkWidget *view = gtk_text_view_new();
  gtk_text_view_set_editable(GTK_TEXT_VIEW(view), FALSE);
  gtk_text_view_set_cursor_visible(GTK_TEXT_VIEW(view), FALSE);
  gtk_text_view_set_monospace(GTK_TEXT_VIEW(view), TRUE);
  gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(view), GTK_WRAP_WORD_CHAR);
  gtk_text_view_set_left_margin(GTK_TEXT_VIEW(view), 8);
  gtk_text_view_set_top_margin(GTK_TEXT_VIEW(view), 8);
  char *valid_preview = g_utf8_make_valid(preview, -1);
  gtk_text_buffer_set_text(gtk_text_view_get_buffer(GTK_TEXT_VIEW(view)), valid_preview, -1);
  g_free(valid_preview);
  gtk_scrolled_window_set_child(scroll, view);
  GtkWidget *entry = gtk_entry_new();
  tools->destination = GTK_ENTRY(entry);
  gtk_entry_set_placeholder_text(tools->destination, "Absolute path for the template");
  gtk_entry_set_max_length(tools->destination, 4096);
  gtk_editable_set_text(GTK_EDITABLE(entry), destination);
  gtk_accessible_update_property(GTK_ACCESSIBLE(entry), GTK_ACCESSIBLE_PROPERTY_LABEL, "Save template as", -1);
  gtk_box_insert_child_after(content, entry, GTK_WIDGET(scroll));
  gtk_label_set_wrap(tools->status, TRUE);
  GtkWidget *save = button_new(actions, "Save Template", SAVE_TEMPLATE, tools);
  gtk_widget_add_css_class(save, "suggested-action");
  g_signal_connect(entry, "activate", G_CALLBACK(save_destination), tools);
  GtkEditable *text = gtk_editable_get_delegate(GTK_EDITABLE(entry));
  if (text != NULL) g_signal_connect(text, "preedit-changed", G_CALLBACK(preedit_changed), tools);
  return entry;
}

KiwiGtkCommandTools *kiwi_gtk_command_tools_new(GtkWindow *parent, int kind, const char *const *columns,
                                                uint32_t count, KiwiGtkToolsAction action) {
  if (parent == NULL || action == NULL || kind < EDIT || kind > TEMPLATE ||
      (kind == TEMPLATE && (columns == NULL || count != 2 || !columns[0] || !columns[1])) ||
      (kind != EDIT && (columns == NULL || count == 0 || count > MAX_COLUMNS))) return NULL;
  KiwiGtkCommandTools *tools = g_new0(KiwiGtkCommandTools, 1);
  tools->action = action;
  tools->column_count = count;
  tools->kind = kind;
  tools->finished = kind != RESULTS;
  tools->window = GTK_WINDOW(gtk_window_new());
  g_object_set_data_full(G_OBJECT(tools->window), "kiwi-command-tools", tools, g_free);
  const char *titles[] = { "Compose Command", "Command Blocks", "Result Table", "Save Workspace Template" };
  gtk_window_set_title(tools->window, titles[kind - EDIT]);
  gtk_window_set_transient_for(tools->window, parent);
  gtk_window_set_modal(tools->window, TRUE);
  gtk_window_set_default_size(tools->window, kind == EDIT ? 680 : 800, kind == EDIT ? 340 : 440);
  GtkBox *content = GTK_BOX(gtk_box_new(GTK_ORIENTATION_VERTICAL, 8));
  gtk_widget_set_margin_top(GTK_WIDGET(content), 12);
  gtk_widget_set_margin_bottom(GTK_WIDGET(content), 12);
  gtk_widget_set_margin_start(GTK_WIDGET(content), 12);
  gtk_widget_set_margin_end(GTK_WIDGET(content), 12);
  GtkScrolledWindow *scroll = GTK_SCROLLED_WINDOW(gtk_scrolled_window_new());
  gtk_scrolled_window_set_has_frame(scroll, TRUE);
  gtk_widget_set_vexpand(GTK_WIDGET(scroll), TRUE);
  gtk_box_append(content, GTK_WIDGET(scroll));
  GtkBox *actions = GTK_BOX(gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8));
  gtk_box_append(content, GTK_WIDGET(actions));
  tools->status = GTK_LABEL(gtk_label_new(NULL));
  gtk_label_set_xalign(tools->status, 0.0f);
  gtk_widget_set_hexpand(GTK_WIDGET(tools->status), TRUE);
  gtk_box_append(actions, GTK_WIDGET(tools->status));

  GtkWidget *focus;
  if (kind == EDIT) focus = build_editor(tools, scroll, actions);
  else if (kind == TEMPLATE) focus = build_template(tools, content, scroll, actions, columns[0], columns[1]);
  else focus = build_table(tools, content, scroll, actions, columns);
  GtkEventController *keys = gtk_event_controller_key_new();
  gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
  g_signal_connect(keys, "key-pressed", G_CALLBACK(key_pressed), tools);
  gtk_widget_add_controller(GTK_WIDGET(tools->window), keys);
  g_signal_connect(tools->window, "close-request", G_CALLBACK(close_requested), tools);
  gtk_window_set_child(tools->window, GTK_WIDGET(content));
  gtk_window_set_focus(tools->window, focus);
  gtk_window_present(tools->window);
  return tools;
}

void kiwi_gtk_command_tools_close(KiwiGtkCommandTools *tools) {
  if (tools == NULL) return;
  /* The clipboard may still hold the editable or buffer during a paste. */
  if (tools->draft != NULL) {
    g_signal_handlers_disconnect_by_data(tools->draft, tools);
    g_signal_handlers_disconnect_by_data(tools->editor, tools);
  }
  if (tools->filter_entry != NULL) {
    GtkEditable *text = gtk_editable_get_delegate(GTK_EDITABLE(tools->filter_entry));
    if (text != NULL) g_signal_handlers_disconnect_by_data(text, tools);
    g_signal_handlers_disconnect_by_data(tools->filter_entry, tools);
  }
  if (tools->destination != NULL) {
    GtkEditable *text = gtk_editable_get_delegate(GTK_EDITABLE(tools->destination));
    if (text != NULL) g_signal_handlers_disconnect_by_data(text, tools);
    g_signal_handlers_disconnect_by_data(tools->destination, tools);
  }
  gtk_window_destroy(tools->window);
}

void kiwi_gtk_command_tools_rows(KiwiGtkCommandTools *tools, const char *const *cells,
                                 uint32_t count, int finished, int partial) {
  if (tools == NULL || tools->rows == NULL) return;
  guint offset = g_list_model_get_n_items(G_LIST_MODEL(tools->rows));
  if (count > MAX_ROWS - offset || (count > 0 && cells == NULL)) return;
  gpointer *additions = g_new(gpointer, count);
  for (guint index = 0; index < count; ++index) {
    ToolRow *row = g_new0(ToolRow, 1);
    row->id = index + offset + 1;
    row->cells = g_new0(char *, tools->column_count + 1);
    for (guint column = 0; column < tools->column_count; ++column)
      row->cells[column] = g_strdup(cells[index * tools->column_count + column]);
    char *joined = g_strjoinv("\n", row->cells);
    row->searchable = g_ascii_strdown(joined, -1);
    g_free(joined);
    GObject *item = g_object_new(G_TYPE_OBJECT, NULL);
    g_object_set_data_full(item, "kiwi-tools-row", row, row_free);
    additions[index] = item;
  }
  if (count > 0) g_list_store_splice(tools->rows, offset, 0, additions, count);
  for (guint index = 0; index < count; ++index) g_object_unref(additions[index]);
  g_free(additions);
  tools->finished = finished != 0;
  tools->partial = partial != 0;
  refresh_count(tools);
}

void kiwi_gtk_command_tools_status(KiwiGtkCommandTools *tools, const char *message) {
  if (tools == NULL) return;
  gtk_label_set_text(tools->status, message);
  if (tools->destination != NULL) {
    gtk_widget_grab_focus(GTK_WIDGET(tools->destination));
    gtk_editable_select_region(GTK_EDITABLE(tools->destination), 0, -1);
  }
}
