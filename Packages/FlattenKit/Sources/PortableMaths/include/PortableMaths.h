/* One implementation of the maths functions FlattenKit uses, the same C on every
 * platform: musl 1.2.5's double routines (see ../README.md), renamed with an fk_
 * prefix so they never collide with the system's. Swift calls them through
 * `Maths` in FlattenKit (Maths.swift), never directly. */
#ifndef PORTABLE_MATHS_H
#define PORTABLE_MATHS_H

#ifdef __cplusplus
extern "C" {
#endif

double fk_sin(double x);
double fk_cos(double x);
double fk_tan(double x);
double fk_asin(double x);
double fk_acos(double x);
double fk_atan(double x);
double fk_atan2(double y, double x);
double fk_exp(double x);
double fk_log(double x);
double fk_pow(double x, double y);
double fk_hypot(double x, double y);

#ifdef __cplusplus
}
#endif

#endif
