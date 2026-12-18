// The one JPEG decoder FlattenKit uses for the photo it flattens, on every platform, so
// iOS, macOS and Linux start from the same pixels. See README.md in this folder.
#include <limits.h>
#include "StbJPEG.h"

#define STBI_ONLY_JPEG
#define STBI_NO_STDIO
#define STBI_NO_LINEAR
#define STBI_NO_HDR
#define STBI_NO_FAILURE_STRINGS
// Plain C only, no SSE2 or NEON kernels. stb means those to give the same bytes, and
// SSE2 did on the photos tried, but without them there is nothing to check per
// processor; they saved about 30 ms of 185 on a 12 MP photo.
#define STBI_NO_SIMD
#define STB_IMAGE_STATIC
#define STB_IMAGE_IMPLEMENTATION
#include "stb_image.h"

unsigned char *stb_jpeg_decode_rgb(const unsigned char *bytes, size_t length, int *width, int *height) {
    if (bytes == NULL || length == 0 || length > INT_MAX) return NULL;
    int channels = 0;
    return stbi_load_from_memory(bytes, (int)length, width, height, &channels, 3);
}

void stb_jpeg_free(unsigned char *pixels) {
    stbi_image_free(pixels);
}
