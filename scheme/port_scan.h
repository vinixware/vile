#ifndef VILE_SCHEME_PORT_SCAN_H
#define VILE_SCHEME_PORT_SCAN_H

#include <stdint.h>
#include <stddef.h>
#include <string.h>

#if defined(__SSE2__) && (defined(__GNUC__) || defined(__clang__)) && !defined(__TINYC__)
#include <emmintrin.h>
#define VILE_PORT_SSE2 1
#endif

static inline int64_t vile_scheme_port_quote(const uint8_t *source, int64_t length) {
    if (!length) return 0;
    const uint8_t *found = (const uint8_t *)memchr(source, '"', (size_t)length);
    return found ? (int64_t)(found - source) : length;
}

static inline int64_t vile_scheme_port_word_end(const uint8_t *source, int64_t length) {
    int64_t i = 0;
#ifdef VILE_PORT_SSE2
    const __m128i eight = _mm_set1_epi8(8);
    const __m128i fourteen = _mm_set1_epi8(14);
    const __m128i space = _mm_set1_epi8(' ');
    const __m128i low_bit_clear = _mm_set1_epi8((char)0xfe);
    const __m128i left_paren = _mm_set1_epi8('(');
    const __m128i quote = _mm_set1_epi8('"');
    const __m128i semicolon = _mm_set1_epi8(';');
    while (length - i >= 16) {
        const __m128i bytes = _mm_loadu_si128((const __m128i *)(source + i));
        __m128i hits = _mm_and_si128(_mm_cmpgt_epi8(bytes, eight), _mm_cmpgt_epi8(fourteen, bytes));
        hits = _mm_or_si128(hits, _mm_cmpeq_epi8(bytes, space));
        hits = _mm_or_si128(hits, _mm_cmpeq_epi8(_mm_and_si128(bytes, low_bit_clear), left_paren));
        hits = _mm_or_si128(hits, _mm_cmpeq_epi8(bytes, quote));
        hits = _mm_or_si128(hits, _mm_cmpeq_epi8(bytes, semicolon));
        const unsigned mask = (unsigned)_mm_movemask_epi8(hits);
        if (mask) return i + __builtin_ctz(mask);
        i += 16;
    }
#endif
    for (; i < length; ++i) {
        const unsigned byte = source[i];
        if (byte == ' ' || (byte >= 9 && byte <= 13) || byte == '(' || byte == ')' || byte == '"' || byte == ';') return i;
    }
    return length;
}

/* Stop at extension events as well as ordinary delimiters. High bytes go to
 * the scalar Unicode classifier; all vector loads remain wholly in bounds. */
static inline int64_t vile_scheme_port_event_end(const uint8_t *source, int64_t length) {
    int64_t i = 0;
#ifdef VILE_PORT_SSE2
    const __m128i eight = _mm_set1_epi8(8), fourteen = _mm_set1_epi8(14);
    const __m128i space = _mm_set1_epi8(' '), low_bit_clear = _mm_set1_epi8((char)0xfe);
    const __m128i left_paren = _mm_set1_epi8('('), quote = _mm_set1_epi8('"');
    const __m128i semicolon = _mm_set1_epi8(';'), hash = _mm_set1_epi8('#');
    const __m128i bar = _mm_set1_epi8('|'), slash = _mm_set1_epi8(92);
    while (length - i >= 16) {
        const __m128i bytes = _mm_loadu_si128((const __m128i *)(source + i));
        __m128i hits = _mm_and_si128(_mm_cmpgt_epi8(bytes,eight),_mm_cmpgt_epi8(fourteen,bytes));
        hits = _mm_or_si128(hits,_mm_cmpeq_epi8(bytes,space));
        hits = _mm_or_si128(hits,_mm_cmpeq_epi8(_mm_and_si128(bytes,low_bit_clear),left_paren));
        hits = _mm_or_si128(hits,_mm_cmpeq_epi8(bytes,quote));
        hits = _mm_or_si128(hits,_mm_cmpeq_epi8(bytes,semicolon));
        hits = _mm_or_si128(hits,_mm_cmpeq_epi8(bytes,hash));
        hits = _mm_or_si128(hits,_mm_cmpeq_epi8(bytes,bar));
        hits = _mm_or_si128(hits,_mm_cmpeq_epi8(bytes,slash));
        const unsigned mask = (unsigned)_mm_movemask_epi8(_mm_or_si128(hits,bytes));
        if (mask) return i + __builtin_ctz(mask);
        i += 16;
    }
#endif
    for (; i < length; ++i) {
        const unsigned b = source[i];
        if (b >= 128 || b == ' ' || (b >= 9 && b <= 13) || b == '(' || b == ')' || b == '"' || b == ';' || b == '#' || b == '|' || b == 92) return i;
    }
    return length;
}
static inline int64_t vile_scheme_port_quote_end(const uint8_t *source, int64_t length, uint8_t delimiter) {
    if (!length) return 0;
    const uint8_t *found = (const uint8_t *)memchr(source, delimiter, (size_t)length);
    return found ? (int64_t)(found-source) : length;
}
#endif
