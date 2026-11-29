#ifndef VILE_UNICODE_BACKEND_H
#define VILE_UNICODE_BACKEND_H
#include <stdint.h>
#include <stddef.h>
int32_t vile_unicode17_scalar(int32_t cp, int mode);
int32_t vile_unicode17_property(int32_t cp, int mode);
int32_t vile_unicode17_category(int32_t cp);
int32_t vile_unicode17_fold(int32_t cp, int32_t *pending);
int64_t vile_unicode17_case(int mode, const uint8_t *source, int64_t length, uint8_t *dest, int64_t capacity);
int64_t vile_unicode17_normalize(int mode, const uint8_t *source, int64_t length, int32_t *buffer, int64_t capacity, int64_t *characters);
int32_t vile_unicode17_encode(int32_t cp, uint8_t *dest);
int32_t vile_unicode17_decode(const uint8_t *source, int32_t length, int32_t *scalar);
int32_t vile_unicode17_equal(const uint8_t *left, const uint8_t *right, int64_t length);
int64_t vile_unicode17_length(const uint8_t *text, int64_t length);
int64_t vile_unicode17_word_break(const uint8_t *text, int64_t length);
#endif
