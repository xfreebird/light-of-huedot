#ifndef LIGHTOFHUEDOT_CZLIB_SHIM_H
#define LIGHTOFHUEDOT_CZLIB_SHIM_H

#include <zlib.h>

// deflateInit2() and inflateInit2() are macros, which Swift does not see. Both ask for raw DEFLATE
// (RFC 1951): no zlib or gzip wrapper around it.
static inline int huedot_deflate_raw_init(z_stream *stream) {
    return deflateInit2(stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY);
}

static inline int huedot_inflate_raw_init(z_stream *stream) {
    return inflateInit2(stream, -15);
}

#endif
