#ifndef KIWI_GTK_COMMAND_TOOLS_H
#define KIWI_GTK_COMMAND_TOOLS_H

#include <gtk/gtk.h>
#include <stdint.h>

typedef struct KiwiGtkCommandTools KiwiGtkCommandTools;
typedef void (*KiwiGtkToolsAction)(uint32_t action, uint32_t row, uint32_t column, const char *text);

KiwiGtkCommandTools *kiwi_gtk_command_tools_new(GtkWindow *parent, int kind, const char *const *columns,
                                                uint32_t count, KiwiGtkToolsAction action);
void kiwi_gtk_command_tools_close(KiwiGtkCommandTools *tools);
void kiwi_gtk_command_tools_rows(KiwiGtkCommandTools *tools, const char *const *cells,
                                 uint32_t count, int finished, int partial);
void kiwi_gtk_command_tools_status(KiwiGtkCommandTools *tools, const char *message);

#endif
