#ifndef RUNNER_PLATFORM_CHANNEL_H_
#define RUNNER_PLATFORM_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// `envanter/platform` yöntem kanalını kurar (dosya/klasör seçici, kaydetme,
// dosya ve bağlantı açma). Dönen kanalın sahipliği çağırana aittir.
FlMethodChannel* envanter_register_platform_channel(FlBinaryMessenger* messenger,
                                                    GtkWindow* window);

#endif  // RUNNER_PLATFORM_CHANNEL_H_
