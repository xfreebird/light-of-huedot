#include "huedot_sleep.h"
#include <unistd.h>

// From <gio/gunixfdlist.h>, which some systems keep in a folder of its own. It is part of GIO itself.
extern gint g_unix_fd_list_get(GUnixFDList *list, gint index_, GError **error);

static const char *const LOGIND = "org.freedesktop.login1";
static const char *const MANAGER_PATH = "/org/freedesktop/login1";
static const char *const MANAGER = "org.freedesktop.login1.Manager";

struct HuedotSleep {
    int references;
    GDBusConnection *bus;
    guint subscription;
    HuedotSleepCallback callback;
    void *data;
    char *who;
    char *why;
    gboolean wanted;
    gboolean asked;
    int lock;
};

static HuedotSleep *keep(HuedotSleep *self) {
    self->references++;
    return self;
}

static void let_go(HuedotSleep *self) {
    if (--self->references > 0) return;
    g_clear_object(&self->bus);
    g_free(self->who);
    g_free(self->why);
    g_free(self);
}

static void close_lock(HuedotSleep *self) {
    if (self->lock >= 0) close(self->lock);
    self->lock = -1;
}

static void given(GObject *source, GAsyncResult *result, gpointer data) {
    HuedotSleep *self = data;
    GUnixFDList *files = NULL;
    GVariant *answer = g_dbus_connection_call_with_unix_fd_list_finish(G_DBUS_CONNECTION(source), &files, result, NULL);
    self->asked = FALSE;
    if (answer) {
        gint32 index = -1;
        g_variant_get(answer, "(h)", &index);
        if (files && index >= 0) {
            close_lock(self);
            self->lock = g_unix_fd_list_get(files, index, NULL);
        }
        g_variant_unref(answer);
    }
    g_clear_object(&files);
    // It was let go of while the answer was on its way.
    if (!self->wanted) close_lock(self);
    let_go(self);
}

static void ask(HuedotSleep *self) {
    if (!self->bus || !self->wanted || self->asked || self->lock >= 0) return;
    self->asked = TRUE;
    g_dbus_connection_call_with_unix_fd_list(
        self->bus, LOGIND, MANAGER_PATH, MANAGER, "Inhibit",
        g_variant_new("(ssss)", "sleep", self->who, self->why, "delay"), G_VARIANT_TYPE("(h)"),
        G_DBUS_CALL_FLAGS_NONE, 5000, NULL, NULL, given, keep(self));
}

static void told(GDBusConnection *bus, const char *sender, const char *path, const char *interface,
                 const char *signal, GVariant *values, gpointer data) {
    HuedotSleep *self = data;
    if (!g_variant_is_of_type(values, G_VARIANT_TYPE("(b)"))) return;
    gboolean sleeps = FALSE;
    g_variant_get(values, "(b)", &sleeps);
    if (self->callback) self->callback(sleeps, self->data);
}

static void connected(GObject *source, GAsyncResult *result, gpointer data) {
    HuedotSleep *self = data;
    self->bus = g_bus_get_finish(result, NULL);
    // Without a system bus the app goes on; GIO would end it.
    if (self->bus) g_dbus_connection_set_exit_on_close(self->bus, FALSE);
    if (self->bus && self->callback) {
        self->subscription = g_dbus_connection_signal_subscribe(
            self->bus, LOGIND, MANAGER, "PrepareForSleep", MANAGER_PATH, NULL, G_DBUS_SIGNAL_FLAGS_NONE, told, self, NULL);
        ask(self);
    }
    let_go(self);
}

HuedotSleep *huedot_sleep_new(HuedotSleepCallback callback, void *data) {
    HuedotSleep *self = g_new0(HuedotSleep, 1);
    self->references = 1;
    self->callback = callback;
    self->data = data;
    self->lock = -1;
    g_bus_get(G_BUS_TYPE_SYSTEM, NULL, connected, keep(self));
    return self;
}

void huedot_sleep_hold(HuedotSleep *self, bool hold, const char *who, const char *why) {
    self->wanted = hold;
    if (!hold) {
        close_lock(self);
        return;
    }
    g_free(self->who);
    g_free(self->why);
    self->who = g_strdup(who);
    self->why = g_strdup(why);
    ask(self);
}

bool huedot_sleep_is_held(const HuedotSleep *self) { return self->lock >= 0; }

void huedot_sleep_free(HuedotSleep *self) {
    self->callback = NULL;
    self->wanted = FALSE;
    close_lock(self);
    if (self->bus && self->subscription) g_dbus_connection_signal_unsubscribe(self->bus, self->subscription);
    self->subscription = 0;
    let_go(self);
}
