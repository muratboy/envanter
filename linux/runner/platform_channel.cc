#include "platform_channel.h"

#include <gio/gio.h>
#include <glib.h>
#include <gtk/gtk.h>

#include <cstring>

namespace {

static const char* kChannelName = "envanter/platform";

// Harita argümanından isteğe bağlı metin okur.
static const char* get_string_arg(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* v = fl_value_lookup_string(args, key);
  if (v == nullptr || fl_value_get_type(v) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  return fl_value_get_string(v);
}

// Yedekten geri yükleme: `.zip` dosyası seçtirir.
static FlMethodResponse* handle_pick_file(GtkWindow* window) {
  GtkFileChooserNative* dialog = gtk_file_chooser_native_new(
      "Yedek seç / Choose backup", window, GTK_FILE_CHOOSER_ACTION_OPEN,
      nullptr, nullptr);

  GtkFileFilter* zip_filter = gtk_file_filter_new();
  gtk_file_filter_set_name(zip_filter, "Envanter (*.zip)");
  gtk_file_filter_add_pattern(zip_filter, "*.zip");
  gtk_file_filter_add_pattern(zip_filter, "*.ZIP");
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), zip_filter);

  GtkFileFilter* all_filter = gtk_file_filter_new();
  gtk_file_filter_set_name(all_filter, "*");
  gtk_file_filter_add_pattern(all_filter, "*");
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), all_filter);

  g_autoptr(FlValue) result = nullptr;
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(dialog)) == GTK_RESPONSE_ACCEPT) {
    gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
    if (path != nullptr) {
      result = fl_value_new_string(path);
      g_free(path);
    }
  }
  if (result == nullptr) {
    result = fl_value_new_null();
  }
  g_object_unref(dialog);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
}

// Dışa aktarılan dosya (yedek, PDF, CSV, QR PNG, ek) için "Farklı kaydet" penceresi.
static FlMethodResponse* handle_save_file(GtkWindow* window, FlValue* args) {
  const char* suggested = get_string_arg(args, "suggestedName");
  const char* mime = get_string_arg(args, "mime");

  GtkFileChooserNative* dialog = gtk_file_chooser_native_new(
      "Kaydet / Save", window, GTK_FILE_CHOOSER_ACTION_SAVE, nullptr, nullptr);
  gtk_file_chooser_set_do_overwrite_confirmation(GTK_FILE_CHOOSER(dialog),
                                                 TRUE);
  if (suggested != nullptr && suggested[0] != '\0') {
    gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(dialog), suggested);
  }
  if (mime != nullptr && mime[0] != '\0') {
    GtkFileFilter* filter = gtk_file_filter_new();
    gtk_file_filter_set_name(filter, mime);
    gtk_file_filter_add_mime_type(filter, mime);
    gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), filter);

    GtkFileFilter* all_filter = gtk_file_filter_new();
    gtk_file_filter_set_name(all_filter, "*");
    gtk_file_filter_add_pattern(all_filter, "*");
    gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), all_filter);
  }

  g_autoptr(FlValue) result = nullptr;
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(dialog)) == GTK_RESPONSE_ACCEPT) {
    gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
    if (path != nullptr) {
      result = fl_value_new_string(path);
      g_free(path);
    }
  }
  if (result == nullptr) {
    result = fl_value_new_null();
  }
  g_object_unref(dialog);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
}

// Otomatik yedek için klasör seçici.
static FlMethodResponse* handle_pick_folder(GtkWindow* window) {
  GtkFileChooserNative* dialog = gtk_file_chooser_native_new(
      "Klasör seç / Choose folder", window,
      GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER, nullptr, nullptr);

  g_autoptr(FlValue) result = nullptr;
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(dialog)) == GTK_RESPONSE_ACCEPT) {
    gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
    if (path != nullptr) {
      gchar* base = g_path_get_basename(path);
      result = fl_value_new_map();
      fl_value_set_string_take(result, "uri", fl_value_new_string(path));
      fl_value_set_string_take(result, "name",
                               fl_value_new_string(base != nullptr ? base : path));
      g_free(base);
      g_free(path);
    }
  }
  if (result == nullptr) {
    result = fl_value_new_null();
  }
  g_object_unref(dialog);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
}

// Ekler için birden çok dosya seçtirir; kopyalama ve boyut sınırı Dart tarafında yapılır.
static FlMethodResponse* handle_pick_documents(GtkWindow* window) {
  GtkFileChooserNative* dialog = gtk_file_chooser_native_new(
      "Dosya seç / Choose files", window, GTK_FILE_CHOOSER_ACTION_OPEN,
      nullptr, nullptr);
  gtk_file_chooser_set_select_multiple(GTK_FILE_CHOOSER(dialog), TRUE);

  g_autoptr(FlValue) result = fl_value_new_list();
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(dialog)) == GTK_RESPONSE_ACCEPT) {
    GSList* files = gtk_file_chooser_get_filenames(GTK_FILE_CHOOSER(dialog));
    for (GSList* it = files; it != nullptr; it = it->next) {
      const char* path = static_cast<const char*>(it->data);
      if (path != nullptr) {
        fl_value_append_take(result, fl_value_new_string(path));
      }
    }
    g_slist_free_full(files, g_free);
  }
  g_object_unref(dialog);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
}

// Seri ekleme: birden çok fotoğraf seçtirir (`[{uri, name}, ...]`).
static FlMethodResponse* handle_pick_images(GtkWindow* window) {
  GtkFileChooserNative* dialog = gtk_file_chooser_native_new(
      "Fotoğraf seç / Choose photos", window, GTK_FILE_CHOOSER_ACTION_OPEN,
      nullptr, nullptr);
  gtk_file_chooser_set_select_multiple(GTK_FILE_CHOOSER(dialog), TRUE);

  GtkFileFilter* img_filter = gtk_file_filter_new();
  gtk_file_filter_set_name(img_filter, "Images");
  gtk_file_filter_add_mime_type(img_filter, "image/*");
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), img_filter);

  GtkFileFilter* all_filter = gtk_file_filter_new();
  gtk_file_filter_set_name(all_filter, "*");
  gtk_file_filter_add_pattern(all_filter, "*");
  gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), all_filter);

  g_autoptr(FlValue) result = fl_value_new_list();
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(dialog)) == GTK_RESPONSE_ACCEPT) {
    GSList* files = gtk_file_chooser_get_filenames(GTK_FILE_CHOOSER(dialog));
    for (GSList* it = files; it != nullptr; it = it->next) {
      const char* path = static_cast<const char*>(it->data);
      if (path != nullptr) {
        gchar* base = g_path_get_basename(path);
        FlValue* item = fl_value_new_map();
        fl_value_set_string_take(item, "uri", fl_value_new_string(path));
        fl_value_set_string_take(item, "name",
                                 fl_value_new_string(base != nullptr ? base : ""));
        fl_value_append_take(result, item);
        g_free(base);
      }
    }
    g_slist_free_full(files, g_free);
  }
  g_object_unref(dialog);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
}

// Yerel dosyayı masaüstünün varsayılan uygulamasıyla açar.
static FlMethodResponse* handle_open_file(GtkWindow* window, FlValue* args) {
  const char* path = get_string_arg(args, "path");
  if (path == nullptr || path[0] == '\0') {
    g_autoptr(FlValue) r = fl_value_new_bool(FALSE);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(r));
  }
  g_autoptr(GError) error = nullptr;
  gchar* uri = g_filename_to_uri(path, nullptr, &error);
  gboolean ok = FALSE;
  if (uri != nullptr) {
    ok = gtk_show_uri_on_window(window, uri, GDK_CURRENT_TIME, &error);
    if (!ok) {
      g_clear_error(&error);
      ok = g_app_info_launch_default_for_uri(uri, nullptr, &error);
    }
    g_free(uri);
  }
  g_autoptr(FlValue) r = fl_value_new_bool(ok);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(r));
}

// Yalnızca http/https bağlantılarını varsayılan tarayıcıda açar.
static FlMethodResponse* handle_open_url(GtkWindow* window, FlValue* args) {
  const char* url = get_string_arg(args, "url");
  gboolean ok = FALSE;
  if (url != nullptr &&
      (g_str_has_prefix(url, "http://") || g_str_has_prefix(url, "https://"))) {
    g_autoptr(GError) error = nullptr;
    ok = gtk_show_uri_on_window(window, url, GDK_CURRENT_TIME, &error);
    if (!ok) {
      g_clear_error(&error);
      ok = g_app_info_launch_default_for_uri(url, nullptr, &error);
    }
  }
  g_autoptr(FlValue) r = fl_value_new_bool(ok);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(r));
}

static void method_call_cb(FlMethodChannel* channel,
                           FlMethodCall* method_call,
                           gpointer user_data) {
  GtkWindow* window = GTK_WINDOW(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  g_autoptr(FlMethodResponse) response = nullptr;
  if (std::strcmp(method, "pickFile") == 0) {
    response = handle_pick_file(window);
  } else if (std::strcmp(method, "saveFile") == 0) {
    response = handle_save_file(window, args);
  } else if (std::strcmp(method, "pickFolder") == 0) {
    response = handle_pick_folder(window);
  } else if (std::strcmp(method, "pickDocuments") == 0) {
    response = handle_pick_documents(window);
  } else if (std::strcmp(method, "pickImages") == 0) {
    response = handle_pick_images(window);
  } else if (std::strcmp(method, "openFile") == 0) {
    response = handle_open_file(window, args);
  } else if (std::strcmp(method, "openUrl") == 0) {
    response = handle_open_url(window, args);
  } else if (std::strcmp(method, "ensureCamera") == 0) {
    g_autoptr(FlValue) r = fl_value_new_bool(FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(r));
  } else if (std::strcmp(method, "autoTime") == 0) {
    g_autoptr(FlValue) r = fl_value_new_bool(TRUE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(r));
  } else if (std::strcmp(method, "currentLocation") == 0) {
    g_autoptr(FlValue) map = fl_value_new_map();
    fl_value_set_string_take(map, "error", fl_value_new_string("unavailable"));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(map));
  } else if (std::strcmp(method, "takeShortcut") == 0 ||
             std::strcmp(method, "waitBackgroundIdle") == 0 ||
             std::strcmp(method, "backgroundDone") == 0 ||
             std::strcmp(method, "setEdgeExclusion") == 0 ||
             std::strcmp(method, "releaseFolder") == 0 ||
             std::strcmp(method, "setMulticastLock") == 0 ||
             std::strcmp(method, "updateShoppingWidget") == 0) {
    g_autoptr(FlValue) r = fl_value_new_null();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(r));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Platform channel response failed: %s", error->message);
  }
}

}  // namespace

FlMethodChannel* envanter_register_platform_channel(FlBinaryMessenger* messenger,
                                                    GtkWindow* window) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel =
      fl_method_channel_new(messenger, kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, window,
                                            nullptr);
  return channel;
}
