#include "huedot_sound.h"
#include <gst/app/gstappsink.h>
#include <gst/app/gstappsrc.h>
#include <gst/gst.h>
#include <stdio.h>

// The way this computer writes a number: GST_AUDIO_NE(F32) without the library that has it.
#if G_BYTE_ORDER == G_LITTLE_ENDIAN
#define HUEDOT_FLOAT "F32LE"
#else
#define HUEDOT_FLOAT "F32BE"
#endif

static gpointer start_gstreamer(gpointer data) {
    return GINT_TO_POINTER(gst_init_check(NULL, NULL, NULL));
}

static gboolean has_gstreamer(void) {
    static GOnce once = G_ONCE_INIT;
    return GPOINTER_TO_INT(g_once(&once, start_gstreamer, NULL));
}

// Whether something went wrong in a pipeline. Warnings do not count: a missing sound card is one.
static gboolean has_failed(GstElement *pipeline) {
    GstBus *bus = gst_element_get_bus(pipeline);
    GstMessage *message = gst_bus_pop_filtered(bus, GST_MESSAGE_ERROR);
    gst_object_unref(bus);
    if (!message) return FALSE;
    gst_message_unref(message);
    return TRUE;
}

static void set_from_string(GstElement *element, const char *property, const char *value) {
    if (g_object_class_find_property(G_OBJECT_GET_CLASS(element), property)) {
        gst_util_set_object_arg(G_OBJECT(element), property, value);
    }
}

// MARK: a file into samples

struct HuedotDecoder {
    GstElement *pipeline;
    GstElement *sink;
    GstElement *convert;
    FILE *file;
    GstSample *sample;
    GstMapInfo map;
    gboolean failed;
    int rate;
    int channels;
};

// The streaming thread of the source asks for more of the file.
static void feed(GstAppSrc *source, guint wanted, gpointer data) {
    HuedotDecoder *self = data;
    const gsize size = 32 * 1024;
    guint8 *bytes = g_malloc(size);
    gsize got = fread(bytes, 1, size, self->file);
    if (got == 0) {
        g_free(bytes);
        gst_app_src_end_of_stream(source);
        return;
    }
    gst_app_src_push_buffer(source, gst_buffer_new_wrapped_full(0, bytes, size, 0, got, bytes, g_free));
}

// The file was understood; its sound goes on to the converter. Of several tracks the first counts.
static void found_audio(GstElement *decodebin, GstPad *pad, gpointer data) {
    HuedotDecoder *self = data;
    GstPad *into = gst_element_get_static_pad(self->convert, "sink");
    if (!gst_pad_is_linked(into)) gst_pad_link(pad, into);
    gst_object_unref(into);
}

HuedotDecoder *huedot_decoder_new(const char *path, int64_t mp3_from) {
    HuedotDecoder *self = g_new0(HuedotDecoder, 1);
    if (!has_gstreamer()) {
        self->failed = TRUE;
        return self;
    }
    GstElement *source = NULL;
    if (mp3_from >= 0) {
        self->file = fopen(path, "rb");
        if (!self->file || fseeko(self->file, mp3_from, SEEK_SET) != 0) {
            self->failed = TRUE;
            return self;
        }
        source = gst_element_factory_make("appsrc", NULL);
    } else {
        source = gst_element_factory_make("filesrc", NULL);
    }
    GstElement *decode = gst_element_factory_make("decodebin", NULL);
    self->convert = gst_element_factory_make("audioconvert", NULL);
    self->sink = gst_element_factory_make("appsink", NULL);
    if (!source || !decode || !self->convert || !self->sink) {
        if (source) gst_object_unref(source);
        if (decode) gst_object_unref(decode);
        if (self->convert) gst_object_unref(self->convert);
        if (self->sink) gst_object_unref(self->sink);
        self->sink = NULL;
        self->failed = TRUE;
        return self;
    }
    self->pipeline = gst_pipeline_new(NULL);
    gst_bin_add_many(GST_BIN(self->pipeline), source, decode, self->convert, self->sink, NULL);

    if (mp3_from >= 0) {
        GstCaps *caps = gst_caps_from_string("audio/mpeg, mpegversion=(int)1, layer=(int)3");
        g_object_set(source, "caps", caps, "format", GST_FORMAT_BYTES, NULL);
        gst_caps_unref(caps);
        g_signal_connect(source, "need-data", G_CALLBACK(feed), self);
    } else {
        g_object_set(source, "location", path, NULL);
    }
    // A picture on the cover, or a film's picture, is not decoded.
    GstCaps *audio = gst_caps_from_string("audio/x-raw");
    g_object_set(decode, "caps", audio, "expose-all-streams", FALSE, NULL);
    gst_caps_unref(audio);
    g_signal_connect(decode, "pad-added", G_CALLBACK(found_audio), self);

    GstCaps *wanted = gst_caps_from_string(
        "audio/x-raw, format=(string)" HUEDOT_FLOAT ", layout=(string)interleaved, channels=(int)[1, 2]");
    g_object_set(self->sink, "caps", wanted, "sync", FALSE, "max-buffers", 8, NULL);
    gst_caps_unref(wanted);

    gst_element_link(source, decode);
    gst_element_link(self->convert, self->sink);
    if (gst_element_set_state(self->pipeline, GST_STATE_PLAYING) == GST_STATE_CHANGE_FAILURE) self->failed = TRUE;
    return self;
}

static void let_go(HuedotDecoder *self) {
    if (!self->sample) return;
    gst_buffer_unmap(gst_sample_get_buffer(self->sample), &self->map);
    gst_sample_unref(self->sample);
    self->sample = NULL;
}

HuedotDecoderResult huedot_decoder_next(HuedotDecoder *self, unsigned timeout_ms, const float **samples, int *frames) {
    let_go(self);
    if (self->failed) return HUEDOT_DECODER_FAILED;
    GstSample *sample = gst_app_sink_try_pull_sample(GST_APP_SINK(self->sink), timeout_ms * GST_MSECOND);
    if (!sample) {
        if (has_failed(self->pipeline)) {
            self->failed = TRUE;
            return HUEDOT_DECODER_FAILED;
        }
        return gst_app_sink_is_eos(GST_APP_SINK(self->sink)) ? HUEDOT_DECODER_END : HUEDOT_DECODER_WAIT;
    }
    GstStructure *format = gst_caps_get_structure(gst_sample_get_caps(sample), 0);
    int rate = 0, channels = 0;
    gst_structure_get_int(format, "rate", &rate);
    gst_structure_get_int(format, "channels", &channels);
    // A file that changes its rate on the way is not one a loop can be made of.
    if (rate <= 0 || channels <= 0 || (self->rate && (rate != self->rate || channels != self->channels)) ||
        !gst_buffer_map(gst_sample_get_buffer(sample), &self->map, GST_MAP_READ)) {
        gst_sample_unref(sample);
        self->failed = TRUE;
        return HUEDOT_DECODER_FAILED;
    }
    self->rate = rate;
    self->channels = channels;
    self->sample = sample;
    *samples = (const float *)self->map.data;
    *frames = (int)(self->map.size / sizeof(float) / channels);
    return HUEDOT_DECODER_SAMPLES;
}

int huedot_decoder_rate(const HuedotDecoder *self) { return self->rate; }
int huedot_decoder_channels(const HuedotDecoder *self) { return self->channels; }

void huedot_decoder_free(HuedotDecoder *self) {
    let_go(self);
    if (self->pipeline) {
        gst_element_set_state(self->pipeline, GST_STATE_NULL);
        gst_object_unref(self->pipeline);
    }
    if (self->file) fclose(self->file);
    g_free(self);
}

// MARK: samples into sound

struct HuedotOutput {
    GstElement *pipeline;
    GstElement *source;
    int rate;
    int channels;
    guint64 pushed;
    // How much waits in front of the output, in bytes.
    guint64 most;
    // The real output keeps the time itself. Where there is none, GStreamer puts something in its place
    // that takes everything at once; `began` is what the samples are held back by then. 0 in tests.
    gint64 began;
};

// The real output is made only when the pipeline starts: here it is told what this app wants of it.
static void chosen_output(GstBin *bin, GstElement *element, gpointer data) {
    // A quarter of a second lies between a change of the volume and what is heard by default.
    set_from_string(element, "buffer-time", "100000");
    set_from_string(element, "latency-time", "20000");
    set_from_string(element, "stream-properties", "props, media.role=(string)music");
}

HuedotOutput *huedot_output_new(const char *sink, int rate, int channels) {
    if (!has_gstreamer()) return NULL;
    char *words = g_strdup_printf(
        "appsrc name=in ! audioconvert ! audioresample ! %s", sink ? sink : "autoaudiosink name=out sync=false");
    GstElement *pipeline = gst_parse_launch_full(words, NULL, GST_PARSE_FLAG_FATAL_ERRORS, NULL);
    g_free(words);
    if (!pipeline) return NULL;

    HuedotOutput *self = g_new0(HuedotOutput, 1);
    self->pipeline = pipeline;
    self->rate = rate;
    self->channels = channels;
    self->most = (guint64)rate * channels * sizeof(float) * 60 / 1000;
    self->source = gst_bin_get_by_name(GST_BIN(pipeline), "in");
    GstCaps *caps = gst_caps_new_simple(
        "audio/x-raw", "format", G_TYPE_STRING, HUEDOT_FLOAT, "layout", G_TYPE_STRING, "interleaved",
        "rate", G_TYPE_INT, rate, "channels", G_TYPE_INT, channels, NULL);
    if (channels == 2) {
        gst_caps_set_simple(caps, "channel-mask", GST_TYPE_BITMASK, (guint64)3, NULL);
    }
    g_object_set(self->source, "caps", caps, "format", GST_FORMAT_TIME, "max-bytes", (guint64)0, NULL);
    gst_caps_unref(caps);
    if (!sink) {
        GstElement *out = gst_bin_get_by_name(GST_BIN(pipeline), "out");
        g_signal_connect(out, "element-added", G_CALLBACK(chosen_output), NULL);
        gst_object_unref(out);
        self->began = g_get_monotonic_time();
    }
    if (gst_element_set_state(pipeline, GST_STATE_PLAYING) == GST_STATE_CHANGE_FAILURE) {
        huedot_output_free(self, false);
        return NULL;
    }
    return self;
}

static gboolean has_room(HuedotOutput *self) {
    if (gst_app_src_get_current_level_bytes(GST_APP_SRC(self->source)) >= self->most) return FALSE;
    if (self->began == 0) return TRUE;
    gint64 played = g_get_monotonic_time() - self->began;
    return (gint64)gst_util_uint64_scale(self->pushed, G_USEC_PER_SEC, self->rate) - played < G_USEC_PER_SEC / 2;
}

HuedotOutputResult huedot_output_push(HuedotOutput *self, const float *samples, int frames, unsigned timeout_ms) {
    gint64 until = g_get_monotonic_time() + (gint64)timeout_ms * 1000;
    while (!has_room(self)) {
        if (has_failed(self->pipeline)) return HUEDOT_OUTPUT_GONE;
        if (g_get_monotonic_time() >= until) return HUEDOT_OUTPUT_FULL;
        g_usleep(5000);
    }
    if (has_failed(self->pipeline)) return HUEDOT_OUTPUT_GONE;
    // After a pause in what was handed over, as when the computer slept, the time begins anew.
    gint64 now = g_get_monotonic_time();
    gint64 ahead = (gint64)gst_util_uint64_scale(self->pushed, G_USEC_PER_SEC, self->rate) - (now - self->began);
    if (self->began && ahead < 0) self->began -= ahead;

    gsize size = (gsize)frames * self->channels * sizeof(float);
    GstBuffer *buffer = gst_buffer_new_memdup(samples, size);
    GST_BUFFER_PTS(buffer) = gst_util_uint64_scale(self->pushed, GST_SECOND, self->rate);
    GST_BUFFER_DURATION(buffer) = gst_util_uint64_scale(self->pushed + frames, GST_SECOND, self->rate) - GST_BUFFER_PTS(buffer);
    self->pushed += frames;
    GstFlowReturn flow = gst_app_src_push_buffer(GST_APP_SRC(self->source), buffer);
    return flow == GST_FLOW_OK ? HUEDOT_OUTPUT_TAKEN : HUEDOT_OUTPUT_GONE;
}

void huedot_output_free(HuedotOutput *self, bool drain) {
    if (drain) {
        gst_app_src_end_of_stream(GST_APP_SRC(self->source));
        GstBus *bus = gst_element_get_bus(self->pipeline);
        GstMessage *message = gst_bus_timed_pop_filtered(bus, 2 * GST_SECOND, GST_MESSAGE_EOS | GST_MESSAGE_ERROR);
        if (message) gst_message_unref(message);
        gst_object_unref(bus);
    }
    gst_element_set_state(self->pipeline, GST_STATE_NULL);
    gst_object_unref(self->source);
    gst_object_unref(self->pipeline);
    g_free(self);
}
