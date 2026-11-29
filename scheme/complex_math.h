#ifndef VILE_COMPLEX_MATH_H
#define VILE_COMPLEX_MATH_H
#include <complex.h>
#include <string.h>
/* Keep the platform ABI inside this header; V exchanges two ordinary doubles.
 * C11 6.2.5p13 specifies the array-of-two-real complex representation.
 * Microsoft's documented CRT equivalent is _Dcomplex constructed by _Cbuild.
 */
typedef struct VileComplexParts { double re; double im; } VileComplexParts;
#if defined(_MSC_VER)
typedef _Dcomplex VileNativeComplex;
static inline VileNativeComplex vile_build_complex(double re, double im) {
    return _Cbuild(re, im);
}
#else
typedef double _Complex VileNativeComplex;
static inline VileNativeComplex vile_build_complex(double re, double im) {
    double parts[2] = { re, im };
    VileNativeComplex result;
    memcpy(&result, parts, sizeof result);
    return result;
}
#endif
/* Do not leak complex.h's convenience macros into compiler-generated code. */
#ifdef I
#undef I
#endif
#ifdef complex
#undef complex
#endif
static inline VileComplexParts vile_complex_math(int operation, double re,
        double im, double power_re, double power_im) {
    VileNativeComplex z = vile_build_complex(re, im);
    VileNativeComplex answer;
    switch (operation) {
        case 0: answer = cexp(z); break;
        case 1: answer = clog(z); break;
        case 2: answer = csin(z); break;
        case 3: answer = ccos(z); break;
        case 4: answer = ctan(z); break;
        case 5: answer = casin(z); break;
        case 6: answer = catan(z); break;
        case 7: answer = csqrt(z); break;
        default: answer = cpow(z, vile_build_complex(power_re, power_im)); break;
    }
    VileComplexParts result = { creal(answer), cimag(answer) };
    return result;
}
#endif
