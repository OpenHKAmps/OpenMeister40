#include "my_application.h"

#include <gio/gunixsocketaddress.h>
#include <unistd.h>

#include <string>

// GTK normally forwards activations through the session bus. Also guard the
// process boundary across separate sessions and on desktops without D-Bus.
// An abstract Unix socket belongs to the kernel until the last fd closes.
// No lock files, stale PIDs, TCP ports, or background daemon are involved.
namespace {
constexpr gsize kMaxPacket = 64 * 1024;
constexpr guint kTimeoutSeconds = 3;
constexpr char kAccepted = 'K';

bool same_user(GSocket* peer) {
  g_autoptr(GCredentials) credentials = g_socket_get_credentials(peer, nullptr);
  return credentials && g_credentials_get_unix_user(credentials, nullptr) == geteuid();
}

// The owner can be preempted between bind() and listen(). Retry only the
// connection, never a sent packet. An unresponsive owner must not cause a
// second Flutter engine to open the same application data.
GSocket* connect_owner(GSocketAddress* address) {
  const gint64 deadline = g_get_monotonic_time() + G_TIME_SPAN_SECOND;
  do {
    g_autoptr(GSocket) peer = g_socket_new(
        G_SOCKET_FAMILY_UNIX, G_SOCKET_TYPE_SEQPACKET,
        G_SOCKET_PROTOCOL_DEFAULT, nullptr);
    if (!peer) return nullptr;
    g_socket_set_blocking(peer, FALSE);
    g_autoptr(GError) error = nullptr;
    if (g_socket_connect(peer, address, nullptr, &error))
      return same_user(peer) ? g_steal_pointer(&peer) : nullptr;
    if (!g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CONNECTION_REFUSED) &&
        !g_error_matches(error, G_IO_ERROR, G_IO_ERROR_WOULD_BLOCK))
      break;
    g_usleep(10 * G_TIME_SPAN_MILLISECOND);
  } while (g_get_monotonic_time() < deadline);
  return nullptr;
}

// Send one atomic packet. Resolve relative paths in the launching process,
// before handing them to the existing local file validation and import queue.
int forward(GSocketAddress* address, int argc, char** argv) {
  std::string packet("A");
  const int first = argc > 1 && g_str_equal(argv[1], "--") ? 2 : 1;
  if (argc - first > 128) return 1;
  for (int i = first; i < argc; ++i) {
    g_autoptr(GFile) file = g_file_new_for_commandline_arg(argv[i]);
    g_autofree gchar* path = g_file_get_path(file);
    if (!path) return 1;
    packet.append(path).push_back('\0');
    if (packet.size() > kMaxPacket) return 1;
  }
  g_autoptr(GSocket) client = connect_owner(address);
  if (!client ||
      g_socket_send(client, packet.data(), packet.size(), nullptr, nullptr) !=
          static_cast<gssize>(packet.size())) {
    g_printerr("Could not reach the existing application.\n");
    return 1;
  }
  // A successful send only means the kernel buffered a packet. Wait for
  // the owner's GTK thread to accept it, but never retry a sent request.
  g_socket_set_blocking(client, TRUE);
  g_socket_set_timeout(client, kTimeoutSeconds);
  char reply[2];
  if (g_socket_receive(client, reply, sizeof(reply), nullptr, nullptr) != 1 ||
      reply[0] != kAccepted) {
    g_printerr("The running application did not confirm the request.\n");
    return 1;
  }
  return 0;
}

gboolean receive_launch(GSocket* peer, GIOCondition condition, gpointer data) {
  auto* app = G_APPLICATION(data);
  char buffer[kMaxPacket + 1];
  const gssize size = g_socket_receive(peer, buffer, sizeof(buffer), nullptr, nullptr);
  if (size < 1 || size > static_cast<gssize>(kMaxPacket) || buffer[0] != 'A')
    return G_SOURCE_REMOVE;
  if (!my_application_accepts_launch(MY_APPLICATION(app))) return G_SOURCE_REMOVE;
  if (size == 1) {
    g_application_activate(app);
    g_socket_send(peer, &kAccepted, 1, nullptr, nullptr);
    return G_SOURCE_REMOVE;
  }

  if (buffer[size - 1] != '\0') return G_SOURCE_REMOVE;
  g_autoptr(GPtrArray) files = g_ptr_array_new_with_free_func(g_object_unref);
  for (char* path = buffer + 1; path < buffer + size; path += strlen(path) + 1) {
    if (!g_path_is_absolute(path) || files->len >= 128) return G_SOURCE_REMOVE;
    g_ptr_array_add(files, g_file_new_for_path(path));
  }
  g_application_open(app, reinterpret_cast<GFile**>(files->pdata), files->len, "");
  // The local open signal is synchronous. Its handler has queued every
  // path. File validation and Dart persistence happen asynchronously.
  g_socket_send(peer, &kAccepted, 1, nullptr, nullptr);
  return G_SOURCE_REMOVE;
}

// Never block the UI while waiting for a launcher to send its request.
gboolean accept_launch(GSocket* listener, GIOCondition condition, gpointer data) {
  g_autoptr(GSocket) peer = g_socket_accept(listener, nullptr, nullptr);
  if (!peer || !same_user(peer)) return G_SOURCE_CONTINUE;
  g_socket_set_blocking(peer, FALSE);
  g_socket_set_timeout(peer, kTimeoutSeconds);
  g_autoptr(GSource) source = g_socket_create_source(peer, G_IO_IN, nullptr);
  g_source_set_callback(source, G_SOURCE_FUNC(receive_launch), g_object_ref(data),
                        g_object_unref);
  g_source_attach(source, nullptr);
  return G_SOURCE_CONTINUE;
}
}  // namespace

int main(int argc, char** argv) {
  g_autoptr(MyApplication) app = my_application_new();
  g_autofree gchar* name = g_strdup_printf("%s.%u", APPLICATION_ID, geteuid());
  g_autoptr(GSocketAddress) address = g_unix_socket_address_new_with_type(
      name, -1, G_UNIX_SOCKET_ADDRESS_ABSTRACT);
  g_autoptr(GSocket) socket = g_socket_new(
      G_SOCKET_FAMILY_UNIX, G_SOCKET_TYPE_SEQPACKET, G_SOCKET_PROTOCOL_DEFAULT, nullptr);
  if (!socket) return 1;
  g_autoptr(GError) error = nullptr;
  if (!g_socket_bind(socket, address, FALSE, &error)) {
    if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_ADDRESS_IN_USE))
      return forward(address, argc, argv);
    g_printerr("Could not reserve the application endpoint: %s\n", error->message);
    return 1;
  }
  if (!g_socket_listen(socket, nullptr)) return 1;
  g_socket_set_blocking(socket, FALSE);
  g_autoptr(GSource) listener = g_socket_create_source(socket, G_IO_IN, nullptr);
  g_source_set_callback(listener, G_SOURCE_FUNC(accept_launch), app, nullptr);
  g_source_attach(listener, nullptr);
  const int status = g_application_run(G_APPLICATION(app), argc, argv);
  g_source_destroy(listener);
  return status;
}
