#ifndef LIGHTOFHUEDOT_CSOUP_SHIM_H
#define LIGHTOFHUEDOT_CSOUP_SHIM_H

// libsoup 3 (which includes GIO and GLib).
#include <libsoup/soup.h>
#include <glib-unix.h>

// A session that asks no proxy and keeps a few connections to one host. soup_session_new_with_options() is
// variadic and cannot be called from Swift.
static inline SoupSession *huedot_soup_session_new(guint timeout_seconds, int max_connections_per_host) {
    SoupSession *session = soup_session_new_with_options(
        "timeout", timeout_seconds,
        "idle-timeout", (guint)30,
        "max-conns-per-host", max_connections_per_host,
        NULL);
    soup_session_set_proxy_resolver(session, NULL);
    return session;
}

// A session for one fetch from the website: the computer's own proxy settings and its own check of the
// certificate, no cookies (a session has none unless it is given a jar), and the answer as it was sent,
// not unpacked on the way. `trusted` is a file with the certificates to trust instead, for tests.
static inline SoupSession *huedot_soup_session_new_for_website(guint timeout_seconds, const char *trusted) {
    SoupSession *session = soup_session_new_with_options("timeout", timeout_seconds, NULL);
    soup_session_remove_feature_by_type(session, SOUP_TYPE_CONTENT_DECODER);
    if (trusted) {
        GTlsDatabase *database = g_tls_file_database_new(trusted, NULL);
        if (!database) {
            g_object_unref(session);
            return NULL;
        }
        soup_session_set_tls_database(session, database);
        g_object_unref(database);
    }
    return session;
}

// The certificate itself (DER) of a GTlsCertificate; g_object_get() is variadic. NULL when it has none.
static inline GByteArray *huedot_certificate_der(GTlsCertificate *certificate) {
    GByteArray *der = NULL;
    if (certificate) g_object_get(certificate, "certificate", &der, NULL);
    return der;
}

#endif
