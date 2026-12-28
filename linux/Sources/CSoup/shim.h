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

// The certificate itself (DER) of a GTlsCertificate; g_object_get() is variadic. NULL when it has none.
static inline GByteArray *huedot_certificate_der(GTlsCertificate *certificate) {
    GByteArray *der = NULL;
    if (certificate) g_object_get(certificate, "certificate", &der, NULL);
    return der;
}

#endif
