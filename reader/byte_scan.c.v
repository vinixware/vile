module reader

#include "@VMODROOT/reader/byte_scan.h"

fn C.vile_first_upper(const_source &u8, length i64) i64
fn C.vile_find_backslash(const_source &u8, length i64) i64
fn C.vile_fold_ascii(destination &u8, length i64)
fn C.vile_decode_string(destination &u8, const_source &u8, length i64, first i64) i64

@[inline]
fn first_upper(source string, start int, end int) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			// The immutable arena validated this span. C borrows it during this
			// call, loads only complete blocks, and returns a bounded offset.
			return start + int(unsafe { C.vile_first_upper(source.str + start, i64(end - start)) })
		}
	}
	for i := start; i < end; i++ {
		if source[i] >= `A` && source[i] <= `Z` { return i }
	}
	return end
}

@[inline]
fn next_backslash(source string, start int, end int) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			// memchr borrows exactly this validated range, including NUL bytes.
			return start + int(unsafe { C.vile_find_backslash(source.str + start, i64(end - start)) })
		}
	}
	mut i := start
	for i < end && source[i] != `\\` { i++ }
	return i
}

// Make exactly one owned copy, then fold only its new payload. Source substrings
// copy in V, including full-length ranges; this result has no published aliases.
fn folded_source(source string, start int, end int, first int) string {
	result := copy_source_range(source, start, end)
	$if gcc || clang {
		$if !vile_scalar ? {
			unsafe { C.vile_fold_ascii(result.str + (first - start), i64(end - first)) }
			return result
		}
	}
	for i := first - start; i < result.len; i++ {
		c := result[i]
		if c >= `A` && c <= `Z` { unsafe { result.str[i] = c + 32 } }
	}
	return result
}

// The source is a validated string payload with a known first escape. Its
// encoded length bounds the decoded length; the enclosing quotes ensure count+1
// fits. C initializes exactly the result and its NUL, retaining no pointers.
fn decoded_source(source string, start int, end int, first int) string {
	count := end - start
	data := unsafe { malloc_noscan(count + 1) }
	length := unsafe { C.vile_decode_string(data, source.str + start, i64(count), i64(first - start)) }
	return unsafe { tos(data, int(length)) }
}

// Both std substr and substr_unsafe treat max_i32 as an end sentinel in this
// toolchain. Arena ranges are already validated fullwidth byte offsets; form
// an exact borrowed view and clone once to retain the owning API contract.
@[inline]
fn copy_source_range(source string, start int, end int) string {
	view := unsafe { (&char(source.str + start)).vstring_literal_with_len(end - start) }
	return view.clone()
}
