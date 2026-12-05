#include "title_bar.h"

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

namespace {

constexpr char kChannel[] = "dev.seam/title_bar";

// The GtkSettings the Dart title bar follows: which window buttons it shows
// and on which side, and what clicks on its empty parts do.
constexpr const char* kSettings[] = {
    "gtk-decoration-layout",
    "gtk-titlebar-double-click",
    "gtk-titlebar-middle-click",
    "gtk-titlebar-right-click",
};

struct TitleBar {
  FlMethodChannel* channel;
  GtkWindow* window;
  gboolean client_side;
  // The last button press in the window, which the window menu needs: on
  // Wayland the compositor only opens it for a real input event's serial.
  GdkEvent* last_press;
};

TitleBar* title_bar = nullptr;

FlValue* decorations(TitleBar* self) {
  GtkSettings* settings = gtk_settings_get_for_screen(
      gtk_window_get_screen(self->window));
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "clientSide",
                           fl_value_new_bool(self->client_side));
  for (const char* name : kSettings) {
    g_autofree gchar* value = nullptr;
    g_object_get(settings, name, &value, nullptr);
    fl_value_set_string_take(map, name,
                             fl_value_new_string(value ? value : ""));
  }
  return map;
}

void settings_changed(GtkSettings*, GParamSpec*, gpointer data) {
  TitleBar* self = static_cast<TitleBar*>(data);
  g_autoptr(FlValue) args = decorations(self);
  fl_method_channel_invoke_method(self->channel, "decorationsChanged", args,
                                  nullptr, nullptr, nullptr);
}

gboolean remember_press(GSignalInvocationHint*, guint n_values,
                        const GValue* values, gpointer data) {
  TitleBar* self = static_cast<TitleBar*>(data);
  if (n_values < 2) return TRUE;
  GtkWidget* widget = GTK_WIDGET(g_value_get_object(values));
  if (gtk_widget_get_toplevel(widget) != GTK_WIDGET(self->window)) return TRUE;
  GdkEvent* event = static_cast<GdkEvent*>(g_value_get_boxed(values + 1));
  if (event == nullptr || event->type != GDK_BUTTON_PRESS) return TRUE;
  g_clear_pointer(&self->last_press, gdk_event_free);
  self->last_press = gdk_event_copy(event);
  return TRUE;
}

void method_call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  TitleBar* self = static_cast<TitleBar*>(data);
  const gchar* method = fl_method_call_get_name(call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(method, "decorations") == 0) {
    g_autoptr(FlValue) result = decorations(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "showWindowMenu") == 0) {
    GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(self->window));
    gboolean shown = window != nullptr && self->last_press != nullptr &&
                     gdk_window_show_window_menu(window, self->last_press);
    g_autoptr(FlValue) result = fl_value_new_bool(shown);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "lower") == 0) {
    GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(self->window));
    if (window != nullptr) gdk_window_lower(window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

}  // namespace

gboolean title_bar_use_client_side(GtkWindow* window) {
  const gchar* gtk_csd = g_getenv("GTK_CSD");
  if (gtk_csd != nullptr && g_strcmp0(gtk_csd, "1") != 0) return FALSE;
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
#ifdef GDK_WINDOWING_X11
  // On X11 only GNOME Shell is taken to expect client-side decorations:
  // other window managers draw title bars, and tiling ones lay windows out
  // in ways a self-decorated window does not fit.
  if (GDK_IS_X11_DISPLAY(display)) {
    const gchar* wm_name =
        gdk_x11_screen_get_window_manager_name(gtk_window_get_screen(window));
    return g_strcmp0(wm_name, "GNOME Shell") == 0;
  }
#endif
#ifdef GDK_WINDOWING_WAYLAND
  // The same test GTK makes for a window without a titlebar of its own: a
  // compositor that offers server-side decorations (KWin) draws the title
  // bar, any other (Mutter) leaves it to the window.
  if (GDK_IS_WAYLAND_DISPLAY(display)) {
    return !gdk_wayland_display_prefers_ssd(display);
  }
#endif
  return TRUE;
}

void title_bar_hide_native(GtkWindow* window) {
  if (gtk_window_get_titlebar(window) != nullptr) return;
  GtkWidget* titlebar = gtk_event_box_new();
  gtk_widget_set_no_show_all(titlebar, TRUE);
  gtk_window_set_titlebar(window, titlebar);
}

void title_bar_register(FlView* view, gboolean client_side) {
  GtkWindow* window =
      GTK_WINDOW(gtk_widget_get_toplevel(GTK_WIDGET(view)));
  title_bar = g_new0(TitleBar, 1);
  title_bar->window = window;
  title_bar->client_side = client_side;

  FlEngine* engine = fl_view_get_engine(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  title_bar->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine), kChannel, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(title_bar->channel, method_call,
                                            title_bar, nullptr);

  GtkSettings* settings =
      gtk_settings_get_for_screen(gtk_window_get_screen(window));
  for (const char* name : kSettings) {
    g_autofree gchar* signal = g_strdup_printf("notify::%s", name);
    g_signal_connect(settings, signal, G_CALLBACK(settings_changed),
                     title_bar);
  }
  g_signal_add_emission_hook(
      g_signal_lookup("button-press-event", GTK_TYPE_WIDGET), 0,
      remember_press, title_bar, nullptr);
}
