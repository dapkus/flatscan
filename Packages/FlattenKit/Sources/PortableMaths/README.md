# PortableMaths

The maths functions FlattenKit uses — sin, cos, tan, asin, acos, atan, atan2, exp,
log, pow and hypot — as the same plain C on iOS, macOS and Linux, so every platform
gets the same last bit. Apple's libm and glibc give different answers in the last
bit for all of these (only sqrt agrees, as IEEE 754 requires), and the pipeline's
borderline outline decisions turn last-bit differences into different pictures.

- Source: musl 1.2.5, `src/math/`, the double-precision routines (fdlibm-derived
  sin/cos/tan/asin/acos/atan/atan2 and the shared `__sin`, `__cos`, `__tan`,
  `__rem_pio2`, `__rem_pio2_large`; ARM optimized-routines exp, log and pow with
  their tables; hypot; and musl's own `scalbn` and `floor`, which the others call).
  Taken from the release tarball `musl-1.2.5.tar.gz`, git tag `v1.2.5`, sha256
  `a9a118bbe84d8764da0ea0d28b3ab3fae8477fc7e4085d90102b8596fc7c75e4`.
- `LICENSE`: musl's COPYRIGHT file, MIT. The fdlibm-derived files keep Sun's
  permissive notice at their top.
- `libm.h`: ours, in place of musl's internal `libm.h`, `<math.h>` and `<features.h>`.
  It renames every function, helper and table with an `fk_` prefix (so nothing can
  collide with the system's `sin` or `__rem_pio2`), turns floating-point contraction
  off (`#pragma STDC FP_CONTRACT OFF` and `#pragma clang fp contract(off)`: clang
  fuses `a*b+c` by default on arm64 but not on x86-64), stops the build under
  fast-math, and uses the compiler's builtin `sqrt` and `fabs` (exact). Nothing here
  calls the platform's maths library; on Linux the builtin sqrt may call libc's
  sqrt for a negative argument only, which gives NaN either way.
- `include/PortableMaths.h`: the eleven public `fk_` functions.

Changes to the upstream files, and nothing else:

- `#include <math.h>` and `#include <features.h>` read `#include "libm.h"`
  (exp.c, log.c, pow.c, hypot.c, scalbn.c, exp_data.h, log_data.h, pow_data.h);
- `__FP_FAST_FMA` reads `FK_FP_FAST_FMA`, which `libm.h` sets to 0 (log.c,
  log_data.c, log_data.h, pow.c), so log and pow take their plain multiply-add path
  on every processor, not a fused one only where the compiler says it is fast.

Swift does not call these directly: FlattenKit's `Maths` (Maths.swift) wraps them,
and `MathsTests` fails if a FlattenKit source calls a platform transcendental. The
same tests hash a million results per function and check the hashes, which are the
same on the Linux and macOS CI runners.

To update: copy newer files from musl's `src/math/`, redo the two changes above,
record the release and its hash here, and expect `MathsTests` to say whether any
result moved.
