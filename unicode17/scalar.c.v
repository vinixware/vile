module unicode17

// The exact same absolute source flag is deduplicated when Scheme also imports
// this backend. It reuses the pinned vendor translation unit, not a system lib.
#flag @VMODROOT/scheme/unicode_backend.c
#include "@VMODROOT/scheme/unicode_backend.h"

fn C.vile_unicode17_category(cp i32) i32
fn C.vile_unicode17_fold(cp i32, pending &i32) i32
fn C.vile_unicode17_encode(cp i32, dest &u8) i32
fn C.vile_unicode17_decode(source &u8, length i32, scalar &i32) i32

@[inline]
pub fn category(cp rune) int { return int(C.vile_unicode17_category(i32(cp))) }

// Only local fixed buffers cross the C boundary. Returning scalar tuples keeps
// V from promoting a caller's whole cursor/array when passing mut array fields.
@[inline]
pub fn fold(cp rune) (i32, i32, i32, int) {
	mut pending := [3]i32{}
	count := int(C.vile_unicode17_fold(i32(cp), &pending[0]))
	if count < 1 || count > 3 { panic('Unicode17 fold invariant violated') }
	return pending[0], pending[1], pending[2], count
}

@[inline]
pub fn encode(cp rune) (u32, int) {
	mut bytes := [4]u8{}
	width := int(C.vile_unicode17_encode(i32(cp), &bytes[0]))
	return u32(bytes[0]) | (u32(bytes[1]) << 8) | (u32(bytes[2]) << 16) | (u32(bytes[3]) << 24), width
}

pub fn identifier_initial(cp rune) bool {
	if cp <= 127 { return false }
	if cp in [rune(0x200c), rune(0x200d)] { return true }
	return category(cp) in [1, 2, 3, 4, 5, 6, 10, 11, 12, 13, 18, 19, 20, 21, 22, 29]
}

pub fn identifier_subsequent(cp rune) bool {
	return identifier_initial(cp) || category(cp) in [7, 8, 9]
}

pub fn whitespace(cp rune) bool {
	return cp == 0x85 || category(cp) in [23, 24, 25]
}

pub fn intraline_space(cp rune) bool { return cp == 9 || category(cp) == 23 }

// Packed logical byte order matches encode: byte0 is in bits0..7. A negative
// count means malformed/incomplete; framing and replacement policy stay outside.
@[inline]
pub fn decode(bytes u32, length int) (rune, int) {
	if length < 1 || length > 4 { return rune(0), -1 }
	mut local := [u8(bytes), u8(bytes >> 8), u8(bytes >> 16), u8(bytes >> 24)]!
	mut scalar := i32(0)
	count := int(C.vile_unicode17_decode(&local[0], i32(length), &scalar))
	return rune(scalar), count
}
