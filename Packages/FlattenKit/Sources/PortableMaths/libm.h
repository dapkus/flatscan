/* The internal header for the vendored musl maths routines in this target.
 *
 * It takes the place of musl's src/internal/libm.h (and the <math.h> and
 * <features.h> the sources include), cut down to what the double functions here
 * need, so that nothing in this target reaches the platform's maths library:
 *
 * - every function, internal helper and table is renamed with an fk_ prefix by the
 *   macros below, so none can collide with the system's own sin, __rem_pio2, ...;
 * - sqrt and fabs are the compiler's builtins (one instruction, exact by IEEE 754);
 *   floor and scalbn are musl's own C, vendored beside the rest;
 * - FP contraction is off for every file that includes this header, whatever the
 *   compiler's default (clang fuses a*b+c by default on arm64, not on x86-64), and
 *   the fused-multiply-add paths in log and pow are switched off (FK_FP_FAST_FMA is
 *   the upstream __FP_FAST_FMA, renamed so it is always 0), so the same arithmetic
 *   happens on every processor;
 * - fast-math, or a target that evaluates double in wider precision, is an error.
 *
 * Everything else below is musl's, unchanged. See README.md.
 */
#ifndef FK_LIBM_H
#define FK_LIBM_H

#pragma STDC FP_CONTRACT OFF
#ifdef __clang__
#pragma clang fp contract(off)
/* musl's fp_force_eval stores to a volatile it never reads, on purpose. */
#pragma clang diagnostic ignored "-Wunused-but-set-variable"
#endif

#include <stdint.h>
#include <float.h>

#if defined(__FAST_MATH__)
#error "PortableMaths must not be built with fast-math: it would change results by platform"
#endif
#if !defined(FLT_EVAL_METHOD) || FLT_EVAL_METHOD != 0
#error "PortableMaths expects double arithmetic in double precision (FLT_EVAL_METHOD 0)"
#endif

#define FK_FP_FAST_FMA 0

typedef double double_t;
typedef float float_t;

/* The public names. */
#define sin    fk_sin
#define cos    fk_cos
#define tan    fk_tan
#define asin   fk_asin
#define acos   fk_acos
#define atan   fk_atan
#define atan2  fk_atan2
#define exp    fk_exp
#define log    fk_log
#define pow    fk_pow
#define hypot  fk_hypot
#define scalbn fk_scalbn
#define floor  fk_floor

/* The internal helpers and tables. */
#define __sin             fk__sin
#define __cos             fk__cos
#define __tan             fk__tan
#define __rem_pio2        fk__rem_pio2
#define __rem_pio2_large  fk__rem_pio2_large
#define __math_oflow      fk__math_oflow
#define __math_uflow      fk__math_uflow
#define __math_xflow      fk__math_xflow
#define __math_divzero    fk__math_divzero
#define __math_invalid    fk__math_invalid
#define __exp_data        fk__exp_data
#define __log_data        fk__log_data
#define __pow_log_data    fk__pow_log_data

/* Exact operations: one instruction on every processor this runs on. */
#define sqrt(x) __builtin_sqrt(x)
#define fabs(x) __builtin_fabs(x)
#define isnan(x) __builtin_isnan(x)
#define INFINITY __builtin_inff()

#define hidden __attribute__((__visibility__("hidden")))

double fk_sin(double);
double fk_cos(double);
double fk_tan(double);
double fk_asin(double);
double fk_acos(double);
double fk_atan(double);
double fk_atan2(double, double);
double fk_exp(double);
double fk_log(double);
double fk_pow(double, double);
double fk_hypot(double, double);
double fk_scalbn(double, int);
double fk_floor(double);

/* ---- from musl src/internal/libm.h, unchanged ---- */

/* Support non-nearest rounding mode.  */
#define WANT_ROUNDING 1
/* Support signaling NaNs.  */
#define WANT_SNAN 0

#if WANT_SNAN
#error SNaN is unsupported
#else
#define issignalingf_inline(x) 0
#define issignaling_inline(x) 0
#endif

#ifndef TOINT_INTRINSICS
#define TOINT_INTRINSICS 0
#endif

/* Helps static branch prediction so hot path can be better optimized.  */
#ifdef __GNUC__
#define predict_true(x) __builtin_expect(!!(x), 1)
#define predict_false(x) __builtin_expect(x, 0)
#else
#define predict_true(x) (x)
#define predict_false(x) (x)
#endif

static inline float eval_as_float(float x)
{
	float y = x;
	return y;
}

static inline double eval_as_double(double x)
{
	double y = x;
	return y;
}

#ifndef fp_barrierf
#define fp_barrierf fp_barrierf
static inline float fp_barrierf(float x)
{
	volatile float y = x;
	return y;
}
#endif

#ifndef fp_barrier
#define fp_barrier fp_barrier
static inline double fp_barrier(double x)
{
	volatile double y = x;
	return y;
}
#endif

#ifndef fp_force_evalf
#define fp_force_evalf fp_force_evalf
static inline void fp_force_evalf(float x)
{
	volatile float y;
	y = x;
}
#endif

#ifndef fp_force_eval
#define fp_force_eval fp_force_eval
static inline void fp_force_eval(double x)
{
	volatile double y;
	y = x;
}
#endif

#define FORCE_EVAL(x) do {                        \
	if (sizeof(x) == sizeof(float)) {         \
		fp_force_evalf(x);                \
	} else {                                  \
		fp_force_eval(x);                 \
	}                                         \
} while(0)

#define asuint(f) ((union{float _f; uint32_t _i;}){f})._i
#define asfloat(i) ((union{uint32_t _i; float _f;}){i})._f
#define asuint64(f) ((union{double _f; uint64_t _i;}){f})._i
#define asdouble(i) ((union{uint64_t _i; double _f;}){i})._f

#define EXTRACT_WORDS(hi,lo,d)                    \
do {                                              \
  uint64_t __u = asuint64(d);                     \
  (hi) = __u >> 32;                               \
  (lo) = (uint32_t)__u;                           \
} while (0)

#define GET_HIGH_WORD(hi,d)                       \
do {                                              \
  (hi) = asuint64(d) >> 32;                       \
} while (0)

#define GET_LOW_WORD(lo,d)                        \
do {                                              \
  (lo) = (uint32_t)asuint64(d);                   \
} while (0)

#define INSERT_WORDS(d,hi,lo)                     \
do {                                              \
  (d) = asdouble(((uint64_t)(hi)<<32) | (uint32_t)(lo)); \
} while (0)

#define SET_HIGH_WORD(d,hi)                       \
  INSERT_WORDS(d, hi, (uint32_t)asuint64(d))

#define SET_LOW_WORD(d,lo)                        \
  INSERT_WORDS(d, asuint64(d)>>32, lo)

#define GET_FLOAT_WORD(w,d)                       \
do {                                              \
  (w) = asuint(d);                                \
} while (0)

#define SET_FLOAT_WORD(d,w)                       \
do {                                              \
  (d) = asfloat(w);                               \
} while (0)

hidden int    __rem_pio2_large(double*,double*,int,int,int);

hidden int    __rem_pio2(double,double*);
hidden double __sin(double,double,int);
hidden double __cos(double,double);
hidden double __tan(double,double,int);

/* error handling functions */
hidden double __math_xflow(uint32_t, double);
hidden double __math_uflow(uint32_t);
hidden double __math_oflow(uint32_t);
hidden double __math_divzero(uint32_t);
hidden double __math_invalid(double);

#endif
