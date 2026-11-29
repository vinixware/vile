#ifndef VILE_READER_BYTE_SCAN_H
#define VILE_READER_BYTE_SCAN_H

#include <stdint.h>
#include <string.h>

#if !defined(__TINYC__) && (defined(__GNUC__) || defined(__clang__))
#define VILE_READER_GNU_INTRINSICS 1
#endif

/* All ranges are validated arena spans. Borrow exactly length bytes, never
 * inspect padding, and retain no pointers. The source may be unaligned. */
#if defined(__SSE2__) && defined(VILE_READER_GNU_INTRINSICS)
#include <emmintrin.h>
static inline int64_t vile_first_upper(const unsigned char *source, int64_t length) {
    int64_t i = 0;
    const __m128i lo = _mm_set1_epi8('A' - 1);
    const __m128i hi = _mm_set1_epi8('Z' + 1);
    for (; i <= length - 16; i += 16) {
        __m128i c = _mm_loadu_si128((const __m128i *)(source + i));
        unsigned int mask = (unsigned int)_mm_movemask_epi8(
            _mm_and_si128(_mm_cmpgt_epi8(c, lo), _mm_cmpgt_epi8(hi, c)));
        if (mask) return i + __builtin_ctz(mask);
    }
    for (; i < length; ++i) if (source[i] >= 'A' && source[i] <= 'Z') return i;
    return length;
}
#elif defined(__aarch64__) && defined(__ARM_NEON) && defined(VILE_READER_GNU_INTRINSICS)
#include <arm_neon.h>
static inline int64_t vile_first_upper(const unsigned char *source, int64_t length) {
    static const unsigned char lanes[16] = {0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15};
    int64_t i = 0;
    for (; i <= length - 16; i += 16) {
        uint8x16_t c = vld1q_u8(source + i);
        uint8x16_t upper = vandq_u8(vcgeq_u8(c, vdupq_n_u8('A')), vcleq_u8(c, vdupq_n_u8('Z')));
        int lane = vminvq_u8(vbslq_u8(upper, vld1q_u8(lanes), vdupq_n_u8(16)));
        if (lane < 16) return i + lane;
    }
    for (; i < length; ++i) if (source[i] >= 'A' && source[i] <= 'Z') return i;
    return length;
}
#else
static inline int64_t vile_first_upper(const unsigned char *source, int64_t length) {
    for (int64_t i = 0; i < length; ++i) if (source[i] >= 'A' && source[i] <= 'Z') return i;
    return length;
}
#endif

static inline int64_t vile_find_backslash(const unsigned char *source, int64_t length) {
    /* Dense escapes usually leave only zero or one ordinary byte. Avoid a
     * libc call for these short runs, while retaining memchr for long ones. */
    int64_t i = 0;
    int64_t prefix = length < 8 ? length : 8;
    for (; i < prefix; ++i) if (source[i] == '\\') return i;
    if (i == length) return length;
    const unsigned char *found = (const unsigned char *)memchr(source + i, '\\', (size_t)(length - i));
    return found ? (int64_t)(found - source) : length;
}
/* destination is the caller's new, exclusively owned string payload. */
static inline void vile_fold_ascii(unsigned char *destination, int64_t length) {
    int64_t i = 0;
#if defined(__SSE2__) && defined(VILE_READER_GNU_INTRINSICS)
    for (; i <= length - 16; i += 16) {
        __m128i c = _mm_loadu_si128((const __m128i *)(destination + i));
        __m128i upper = _mm_and_si128(_mm_cmpgt_epi8(c, _mm_set1_epi8('A' - 1)),
                                      _mm_cmpgt_epi8(_mm_set1_epi8('Z' + 1), c));
        _mm_storeu_si128((__m128i *)(destination + i), _mm_or_si128(c, _mm_and_si128(upper, _mm_set1_epi8(32))));
    }
#elif defined(__aarch64__) && defined(__ARM_NEON) && defined(VILE_READER_GNU_INTRINSICS)
    for (; i <= length - 16; i += 16) {
        uint8x16_t c = vld1q_u8(destination + i);
        uint8x16_t upper = vandq_u8(vcgeq_u8(c, vdupq_n_u8('A')), vcleq_u8(c, vdupq_n_u8('Z')));
        vst1q_u8(destination + i, vorrq_u8(c, vandq_u8(upper, vdupq_n_u8(32))));
    }
#endif
    for (; i < length; ++i) {
        if (destination[i] >= 'A' && destination[i] <= 'Z') destination[i] += 32;
    }
}
/* Decode only the two lexer-validated R5RS escapes into a new, independent
 * allocation with length+1 writable bytes. first is the first escape offset.
 * Short runs copy directly; long runs use memchr/memcpy without byte callbacks. */
#if defined(VILE_READER_GNU_INTRINSICS)
__attribute__((noinline))
#endif
static int64_t vile_decode_string(unsigned char *destination, const unsigned char *source,
                                  int64_t length, int64_t first) {
    if (first) memcpy(destination, source, (size_t)first);
    int64_t write = first;
    destination[write++] = source[first + 1];
    int64_t read = first + 2;
    while (read < length) {
        int64_t stop = length - read < 8 ? length : read + 8;
        while (read < stop && source[read] != '\\') destination[write++] = source[read++];
        if (read == length) break;
        if (read == stop) {
            const unsigned char *found = (const unsigned char *)memchr(source + read, '\\', (size_t)(length - read));
            int64_t end = found ? (int64_t)(found - source) : length;
            int64_t count = end - read;
            if (count) memcpy(destination + write, source + read, (size_t)count);
            write += count;
            read = end;
            if (read == length) break;
        }
        /* Every backslash has its following quote/backslash within length. */
        destination[write++] = source[read + 1];
        read += 2;
    }
    destination[write] = 0;
    return write;
}
#endif
