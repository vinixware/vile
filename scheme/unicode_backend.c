/* The five unmodified upstream C sources form one private translation unit.
 * No system library or runtime-generated tables are required. */
#include "unicode_backend.h"
#include <string.h>
#include "unicode_prefix.h"
#define UTF8PROC_STATIC
#include "../thirdparty/utf8proc/utf8proc.c"
#include "../thirdparty/libgrapheme/src/case.c"
#include "../thirdparty/libgrapheme/src/word.c"
#include "../thirdparty/libgrapheme/src/utf8.c"
#include "../thirdparty/libgrapheme/src/util.c"

int32_t vile_unicode17_scalar(int32_t cp, int mode) {
    /* UnicodeData17 simple mappings leave U+00DF unchanged. utf8proc adds
     * the reverse of U+1E9E's lower mapping; full string casing stays separate. */
    if (cp == 0xdf && mode != 1) return cp;
    return mode == 0 ? utf8proc_toupper(cp) : mode == 1 ? utf8proc_tolower(cp) : utf8proc_totitle(cp);
}
int32_t vile_unicode17_property(int32_t cp, int mode) {
    return mode == 0 ? utf8proc_isupper(cp) : utf8proc_islower(cp);
}
int32_t vile_unicode17_category(int32_t cp) { return utf8proc_category(cp); }
int32_t vile_unicode17_fold(int32_t cp, int32_t *pending) {
    return (int32_t)utf8proc_decompose_char(cp, pending, 3, UTF8PROC_CASEFOLD, NULL);
}
int64_t vile_unicode17_case(int mode, const uint8_t *source, int64_t length, uint8_t *dest, int64_t capacity) {
    if (length < 0 || capacity < 0 || (uint64_t)length > SIZE_MAX || (uint64_t)capacity > SIZE_MAX) return -2;
    size_t result = mode == 0 ? grapheme_to_uppercase_utf8((const char*)source, (size_t)length, (char*)dest, (size_t)capacity)
        : mode == 1 ? grapheme_to_lowercase_utf8((const char*)source, (size_t)length, (char*)dest, (size_t)capacity)
        : grapheme_to_titlecase_utf8((const char*)source, (size_t)length, (char*)dest, (size_t)capacity);
    return result > INT64_MAX ? -2 : (int64_t)result;
}
int64_t vile_unicode17_normalize(int mode, const uint8_t *source, int64_t length, int32_t *buffer, int64_t capacity, int64_t *characters) {
    if (length < 0 || capacity < 0 || (uint64_t)length > PTRDIFF_MAX || (uint64_t)capacity > PTRDIFF_MAX) return -2;
    utf8proc_option_t options = mode == 4 ? UTF8PROC_CASEFOLD : (utf8proc_option_t)(UTF8PROC_STABLE | ((mode & 1) ? UTF8PROC_COMPOSE : UTF8PROC_DECOMPOSE) | ((mode & 2) ? UTF8PROC_COMPAT : 0));
    if (!buffer) return utf8proc_decompose(source, (ptrdiff_t)length, NULL, 0, options);
    /* One spare i32 leaves room for reencode's trailing NUL byte. */
    if (capacity < 1) return -2;
    ptrdiff_t count = utf8proc_decompose(source, (ptrdiff_t)length, buffer, (ptrdiff_t)capacity - 1, options);
    if (count < 0 || count >= capacity) return count < 0 ? count : -2;
    count = utf8proc_normalize_utf32(buffer, count, options);
    if (count < 0) return count;
    *characters = count;
    return utf8proc_reencode(buffer, count, 0);
}

int32_t vile_unicode17_encode(int32_t cp, uint8_t *dest) { return utf8proc_encode_char(cp, dest); }
/* One already-framed scalar only; callers retain subsequence/error policy.
 * Borrowed prefix/target pointers are consumed synchronously and never kept. */
int32_t vile_unicode17_decode(const uint8_t *source, int32_t length, int32_t *scalar) {
    if (length < 1 || length > 4) return -1;
    return (int32_t)utf8proc_iterate(source, length, scalar);
}

int32_t vile_unicode17_equal(const uint8_t *a, const uint8_t *b, int64_t n) { return memcmp(a, b, (size_t)n) == 0; }
int64_t vile_unicode17_length(const uint8_t *text, int64_t n) { int64_t count = 0; for (int64_t i = 0; i < n; i++) count += (text[i] & 0xc0) != 0x80; return count; }
int64_t vile_unicode17_word_break(const uint8_t *text, int64_t n) { return (int64_t)grapheme_next_word_break_utf8((const char*)text, (size_t)n); }
