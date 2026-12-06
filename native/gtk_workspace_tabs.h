#ifndef KIWI_GTK_WORKSPACE_TABS_H
#define KIWI_GTK_WORKSPACE_TABS_H

#include <gtk/gtk.h>
#include <stdint.h>

typedef struct KiwiGtkWorkspaceTabs KiwiGtkWorkspaceTabs;
typedef struct {
  uint32_t id;
  const char *title;
  int marked;
} KiwiGtkWorkspaceTab;
typedef void (*KiwiGtkTabAction)(int action, uint32_t tab, uint32_t target, int before);

KiwiGtkWorkspaceTabs *kiwi_gtk_workspace_tabs_new(GtkWidget *parent);
void kiwi_gtk_workspace_tabs_sync(KiwiGtkWorkspaceTabs *bar, const KiwiGtkWorkspaceTab *entries,
                                   unsigned count, uint32_t selected, GtkPositionType edge,
                                   int thickness, KiwiGtkTabAction action);
void kiwi_gtk_workspace_tabs_destroy(KiwiGtkWorkspaceTabs *bar);

#endif
