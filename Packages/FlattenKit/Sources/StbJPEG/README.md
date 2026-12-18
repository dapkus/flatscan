# StbJPEG

The JPEG decoder FlattenKit uses for the photo it flattens (`RGB8Image(jpeg:)`), the
same plain C on iOS, macOS and Linux, so every platform starts from the same pixels.

- `stb_image.h`: stb_image v2.34 by Sean Barrett, unmodified, from
  <https://github.com/nothings/stb>, commit `21866938dc8288aec83f31bb02e655a0d3847cd7`
  (`stb_image.h` sha256 `dfc2aadda6295f67f677587773f25e5bf8c8ad427ed0db7c518525c91e72e020`).
- `LICENSE`: upstream's licence, public domain or MIT, your choice.
- `StbJPEG.c`: builds stb_image with JPEG only, from memory, and no SIMD
  (`STBI_NO_SIMD`): the scalar integer IDCT, upsampling and colour conversion,
  which give the same bytes with any compiler or processor. Output is 8-bit RGB as
  stored: no EXIF rotation, no colour management.

To update: replace `stb_image.h` with a newer upstream copy, record its commit and
hash here, and expect `JPEGDecodeTests` to tell you whether the pixels changed.
