#include "my_application.h"

#include <fcntl.h>
#include <flutter_linux/flutter_linux.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  FlMethodChannel* documents;
  GQueue pending;
  gboolean ready;
  gboolean busy;
  gboolean shutting_down;
  guint close_watchdog;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Process local files in order, with a single read in flight. The document
// channel stays idle until the Dart catalog and its handler are ready.
static void dispatch_next(MyApplication* self);

// Keep the visible window and document channel alive until Dart acknowledges
// the last import. A stalled channel must not hold an explicit close forever.
static void cancel_close(MyApplication* self) {
  g_clear_handle_id(&self->close_watchdog, g_source_remove);
}

static gboolean close_stalled(gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  self->close_watchdog = 0;
  self->shutting_down = TRUE;
  g_warning("No document progress for 15 seconds. Closing with unfinished imports.");
  g_application_quit(G_APPLICATION(self));
  return G_SOURCE_REMOVE;
}

static void watch_close(MyApplication* self) {
  cancel_close(self);
  self->close_watchdog = g_timeout_add_seconds(15, close_stalled, self);
}

static gboolean defer_close(GtkWidget*, GdkEvent*, MyApplication* self) {
  if (!self->busy && g_queue_is_empty(&self->pending)) {
    // Flutter can complete its shutdown asynchronously after this event.
    // Do not acknowledge new work once we have allowed the close.
    self->shutting_down = TRUE;
    return FALSE;
  }
  if (!self->close_watchdog) watch_close(self);
  return TRUE;
}

static void read_document(GTask* task, gpointer source, gpointer data,
                          GCancellable* cancellable) {
  constexpr off_t max_size = 4 * 1024 * 1024;
  g_autofree gchar* path = g_file_get_path(G_FILE(data));
  g_autofree gchar* lower = path ? g_ascii_strdown(path, -1) : nullptr;
  if (!lower || !(g_str_has_suffix(lower, ".gm40memory") ||
                  g_str_has_suffix(lower, ".syx"))) {
    g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_NOT_SUPPORTED,
                            "Choose a local .gm40memory or .syx file.");
    return;
  }

  // Inspect the opened descriptor to avoid trusting a pre-open size check.
  // O_NONBLOCK prevents a named pipe masquerading as a document from hanging.
  int fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOCTTY);
  struct stat info;
  if (fd < 0 || fstat(fd, &info) != 0 || !S_ISREG(info.st_mode) ||
      info.st_size <= 0 || info.st_size > max_size) {
    if (fd >= 0) close(fd);
    g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_INVALID_DATA,
                            "Choose a readable, nonempty file up to 4 MiB.");
    return;
  }

  const gsize size = info.st_size;
  g_autofree guint8* buffer = g_new(guint8, size + 1);
  gsize count = 0;
  bool reached_end = false;
  while (count <= size) {
    ssize_t n = read(fd, buffer + count, size + 1 - count);
    if (n == -1 && errno == EINTR) continue;
    if (n <= 0) {
      reached_end = n == 0;
      break;
    }
    count += n;
  }
  close(fd);
  if (!reached_end || count != size) {
    g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_INVALID_DATA,
                            "Could not read the entire memory. Try again.");
    return;
  }
  g_task_return_pointer(
      task, g_bytes_new_take(g_steal_pointer(&buffer), size),
      [](gpointer value) { g_bytes_unref(static_cast<GBytes*>(value)); });
}

static void document_delivered(GObject* source, GAsyncResult* result,
                               gpointer data) {
  g_autoptr(MyApplication) self = MY_APPLICATION(data);
  if (self->shutting_down) return;
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(source), result, &error);
  if (!response || !FL_IS_METHOD_SUCCESS_RESPONSE(response)) {
    g_warning("Cannot deliver document: %s",
              error ? error->message : "Flutter handler unavailable");
  }
  self->busy = FALSE;
  dispatch_next(self);
  if (!self->close_watchdog) return;
  if (self->busy || !g_queue_is_empty(&self->pending)) {
    watch_close(self);
    return;
  }
  cancel_close(self);
  GtkWindow* window = gtk_application_get_active_window(GTK_APPLICATION(self));
  if (window) gtk_window_close(window);
}

static void document_read(GObject* source, GAsyncResult* result,
                          gpointer data) {
  MyApplication* self = MY_APPLICATION(source);
  if (self->shutting_down) return;
  g_autoptr(GError) error = nullptr;
  g_autoptr(GBytes) bytes =
      static_cast<GBytes*>(g_task_propagate_pointer(G_TASK(result), &error));
  g_autoptr(FlValue) payload =
      bytes ? fl_value_new_uint8_list(
                  static_cast<const guint8*>(g_bytes_get_data(bytes, nullptr)),
                  g_bytes_get_size(bytes))
            : fl_value_new_string(error->message);
  fl_method_channel_invoke_method(self->documents, bytes ? "open" : "error",
                                  payload, nullptr, document_delivered,
                                  g_object_ref(self));
}

static void dispatch_next(MyApplication* self) {
  if (self->shutting_down) return;
  if (!self->ready || self->busy || g_queue_is_empty(&self->pending)) return;
  self->busy = TRUE;
  g_autoptr(GTask) task = g_task_new(self, nullptr, document_read, nullptr);
  g_task_set_task_data(task, g_queue_pop_head(&self->pending), g_object_unref);
  g_task_run_in_thread(task, read_document);
}

static void on_document_method(FlMethodChannel* channel, FlMethodCall* call,
                               gpointer data) {
  if (g_strcmp0(fl_method_call_get_name(call), "ready") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  MyApplication* self = MY_APPLICATION(data);
  self->ready = TRUE;
  fl_method_call_respond_success(call, nullptr, nullptr);
  dispatch_next(self);
}

gboolean my_application_accepts_launch(MyApplication* self) {
  GApplication* app = G_APPLICATION(self);
  return !self->shutting_down && g_application_get_is_registered(app) &&
         !g_application_get_is_remote(app);
}

static void my_application_open(GApplication* application, GFile** files,
                                gint count, const gchar* hint) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->shutting_down) return;
  for (int i = 0; i < count; i++) {
    g_queue_push_tail(&self->pending, g_object_ref(files[i]));
  }
  g_application_activate(application);
  dispatch_next(self);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->shutting_down) return;
  cancel_close(self);

  GtkWindow* existing =
      gtk_application_get_active_window(GTK_APPLICATION(application));
  if (existing) {
    // gtk_window_present() also maps a hidden window. Let the first-frame
    // callback finish startup before accepting requests to raise the window.
    if (gtk_widget_get_visible(GTK_WIDGET(existing))) {
      gtk_window_present(existing);
    }
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  // Register before Flutter installs its own delete-event handler.
  g_signal_connect_object(window, "delete-event", G_CALLBACK(defer_close),
                          self, G_CONNECT_DEFAULT);
  gtk_window_set_default_size(window, 1280, 720);

  gtk_window_set_title(window, "OpenMeister");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  FlView* view = fl_view_new(project);
  // Flutter 3.50 detaches the window on quit. Shut down its engine while the
  // process still owns the graphics stack, before static renderer teardown.
  g_signal_connect_object(application, "shutdown", G_CALLBACK(gtk_widget_hide),
                          window, G_CONNECT_SWAPPED);
  g_signal_connect_object(application, "shutdown",
                          G_CALLBACK(g_object_run_dispose),
                          fl_view_get_engine(view), G_CONNECT_SWAPPED);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->documents = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "org.openhkamp.openmeister40/documents", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->documents, on_document_method,
                                            self, nullptr);
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

static void stop_documents(MyApplication* self) {
  self->shutting_down = TRUE;
  cancel_close(self);
  if (self->documents) {
    fl_method_channel_set_method_call_handler(self->documents, nullptr, nullptr,
                                               nullptr);
  }
  g_clear_object(&self->documents);
  g_queue_clear_full(&self->pending, g_object_unref);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  stop_documents(MY_APPLICATION(object));
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->open = my_application_open;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  g_queue_init(&self->pending);
  g_signal_connect(self, "shutdown", G_CALLBACK(stop_documents), nullptr);
}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_OPEN, nullptr));
}
