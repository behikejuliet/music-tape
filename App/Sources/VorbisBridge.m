//
//  VorbisBridge.m
//  Music Tape
//
//  Single translation unit that owns the stb_vorbis implementation.
//

#import <stdlib.h>
#import "VorbisBridge.h"

#define STB_VORBIS_NO_PUSHDATA_API
#include "stb_vorbis.c"

struct mt_vorbis {
    stb_vorbis *stream;
    int channels;
    int sampleRate;
    int64_t position;
    int64_t total;
};

mt_vorbis *mt_vorbis_open(const char *path,
                          int *channels,
                          int *sample_rate,
                          int64_t *frames,
                          int *error_out)
{
    if (path == NULL) { return NULL; }

    int error = 0;
    stb_vorbis *stream = stb_vorbis_open_filename(path, &error, NULL);
    if (stream == NULL) {
        if (error_out) { *error_out = error; }
        return NULL;
    }

    stb_vorbis_info info = stb_vorbis_get_info(stream);
    unsigned int total = stb_vorbis_stream_length_in_samples(stream);

    mt_vorbis *decoder = (mt_vorbis *)calloc(1, sizeof(mt_vorbis));
    if (decoder == NULL) {
        stb_vorbis_close(stream);
        return NULL;
    }

    decoder->stream = stream;
    decoder->channels = (int)info.channels;
    decoder->sampleRate = (int)info.sample_rate;
    decoder->position = 0;
    decoder->total = (int64_t)total;

    if (channels) { *channels = decoder->channels; }
    if (sample_rate) { *sample_rate = decoder->sampleRate; }
    if (frames) { *frames = decoder->total; }
    if (error_out) { *error_out = 0; }
    return decoder;
}

int mt_vorbis_read(mt_vorbis *decoder, float *interleaved, int frames)
{
    if (decoder == NULL || interleaved == NULL || frames <= 0) { return -1; }

    int got = stb_vorbis_get_samples_float_interleaved(
        decoder->stream,
        decoder->channels,
        interleaved,
        frames * decoder->channels
    );
    if (got > 0) {
        decoder->position += (int64_t)got;
    }
    return got;
}

int mt_vorbis_seek(mt_vorbis *decoder, int64_t frame)
{
    if (decoder == NULL || frame < 0) { return 0; }
    int ok = stb_vorbis_seek_frame(decoder->stream, (unsigned int)frame);
    if (ok) {
        decoder->position = frame;
    }
    return ok;
}

void mt_vorbis_close(mt_vorbis *decoder)
{
    if (decoder == NULL) { return; }
    if (decoder->stream) {
        stb_vorbis_close(decoder->stream);
        decoder->stream = NULL;
    }
    free(decoder);
}
