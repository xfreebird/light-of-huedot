#ifndef LIGHTOFHUEDOT_SOUND_H
#define LIGHTOFHUEDOT_SOUND_H

#include <stdbool.h>
#include <stdint.h>

// The two ends of a show's sound, on GStreamer: a file turned into samples, and samples turned into sound.
// What lies between them (the loop, the fades, the volume) is the app's own and is written in Swift.
//
// Nothing here keeps a thread of the caller waiting for longer than it says, and neither end is used from
// two threads at once.

// MARK: a file into samples

typedef struct HuedotDecoder HuedotDecoder;

typedef enum {
    // `samples` and `frames` are set, and valid until the next call.
    HUEDOT_DECODER_SAMPLES,
    // Nothing yet; ask again.
    HUEDOT_DECODER_WAIT,
    // The file is through.
    HUEDOT_DECODER_END,
    // The file is gone, damaged, or of a kind this computer cannot play.
    HUEDOT_DECODER_FAILED,
} HuedotDecoderResult;

// Begins to decode the audio of a file into 32-bit floating-point samples, one or two channels interleaved,
// at the file's own rate.
//
// `mp3_from` below 0: GStreamer looks at the file and decides what it is. From 0 on: the file is an MP3 whose
// first frame of sound begins at that byte; what stands before it is not handed to GStreamer, so that every
// version of it delivers the same samples (newer ones cut the ends off by themselves, older ones do not).
HuedotDecoder *huedot_decoder_new(const char *path, int64_t mp3_from);

// Waits for the next piece, up to `timeout_ms`.
HuedotDecoderResult huedot_decoder_next(HuedotDecoder *decoder, unsigned timeout_ms, const float **samples, int *frames);

// Known once the first piece is there.
int huedot_decoder_rate(const HuedotDecoder *decoder);
int huedot_decoder_channels(const HuedotDecoder *decoder);

void huedot_decoder_free(HuedotDecoder *decoder);

// MARK: samples into sound

typedef struct HuedotOutput HuedotOutput;

// Opens the desktop's sound output for samples of this rate and number of channels; it is in the volume
// mixer under the app's name. `sink` puts something else in its place, in the words of gst-launch, for
// tests. NULL when there is none to be had.
HuedotOutput *huedot_output_new(const char *sink, int rate, int channels);

typedef enum {
    HUEDOT_OUTPUT_TAKEN,
    // There is no room yet; offer the same samples again.
    HUEDOT_OUTPUT_FULL,
    // The output is gone, as when the sound server ends.
    HUEDOT_OUTPUT_GONE,
} HuedotOutputResult;

// Hands over some samples. Waits up to `timeout_ms` for room.
HuedotOutputResult huedot_output_push(HuedotOutput *output, const float *samples, int frames, unsigned timeout_ms);

// Closes the output. With `drain`, what was handed over is heard to its end first (two seconds at most).
void huedot_output_free(HuedotOutput *output, bool drain);

#endif
