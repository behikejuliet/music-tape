//
//  VorbisBridge.h
//  Music Tape
//
//  Ogg Vorbis streaming decode. stb_vorbis (public domain, v1.25) is compiled
//  exactly once inside VorbisBridge.m; this header exposes a small C surface so
//  Swift never sees stb's internals.
//

#ifndef VorbisBridge_h
#define VorbisBridge_h

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct mt_vorbis mt_vorbis;

/// Opens `path` for streaming decode. Writes channel count, sample rate and
/// total frame count through the out pointers. Returns NULL on failure.
mt_vorbis * _Nullable mt_vorbis_open(const char *path,
                                     int *channels,
                                     int *sample_rate,
                                     int64_t *frames,
                                     int *error);

/// Decodes up to `frames` frames into an interleaved float buffer.
/// Returns frames decoded per channel (0 at end of stream, -1 on error).
int mt_vorbis_read(mt_vorbis *decoder, float *interleaved, int frames);

/// Seeks to an absolute sample frame. Returns 1 on success.
int mt_vorbis_seek(mt_vorbis *decoder, int64_t frame);

void mt_vorbis_close(mt_vorbis *decoder);

#ifdef __cplusplus
}
#endif

#endif /* VorbisBridge_h */
