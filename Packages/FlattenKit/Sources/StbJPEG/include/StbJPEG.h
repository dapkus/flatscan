#ifndef FLATTENKIT_STB_JPEG_H
#define FLATTENKIT_STB_JPEG_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Decodes a JPEG held in memory to 8-bit RGB, three bytes a pixel, rows top to bottom,
/// exactly as stored: no EXIF rotation and no colour management. Returns NULL if the
/// bytes are not a JPEG stb_image can read. Free the result with stb_jpeg_free.
unsigned char *stb_jpeg_decode_rgb(const unsigned char *bytes, size_t length, int *width, int *height);

void stb_jpeg_free(unsigned char *pixels);

#ifdef __cplusplus
}
#endif

#endif
