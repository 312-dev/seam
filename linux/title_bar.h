#ifndef SEAM_TITLE_BAR_H_
#define SEAM_TITLE_BAR_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Whether Seam's window should draw its own decorations, with the app's
// header as the title bar: on desktops whose windows decorate themselves
// (GNOME and other compositors without server-side decorations), and not
// where the window manager draws a title bar (KDE Plasma, most X11 window
// managers, or GTK_CSD set to anything but 1).
gboolean title_bar_use_client_side(GtkWindow* window);

// Gives a client-decorated [window] a hidden titlebar, so GTK keeps its
// shadow and resize borders but draws no title bar of its own, unless
// something (the handy_window plugin's HdyWindow) already set one.
void title_bar_hide_native(GtkWindow* window);

// Sets up the "dev.seam/title_bar" channel through which the Dart title bar
// reads the window's decoration settings and asks for the window menu.
void title_bar_register(FlView* view, gboolean client_side);

#endif  // SEAM_TITLE_BAR_H_
