module scheme

#flag @DIR/unicode_backend.c
#include "@DIR/unicode_backend.h"

fn C.vile_unicode17_scalar(cp i32, mode int) i32
fn C.vile_unicode17_property(cp i32, mode int) i32
fn C.vile_unicode17_category(cp i32) i32
fn C.vile_unicode17_fold(cp i32, pending &i32) i32
fn C.vile_unicode17_case(mode int, source &u8, length i64, dest &u8, capacity i64) i64
fn C.vile_unicode17_normalize(mode int, source &u8, length i64, buffer &i32, capacity i64, characters &i64) i64

fn C.vile_unicode17_encode(cp i32, dest &u8) i32

fn C.vile_unicode17_equal(left &u8, right &u8, length i64) i32
fn C.vile_unicode17_length(text &u8, length i64) i64
fn C.vile_unicode17_word_break(text &u8, length i64) i64

fn C.vile_unicode17_decode(source &u8, length i32, scalar &i32) i32
