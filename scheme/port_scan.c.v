module scheme

#include "@VMODROOT/scheme/port_scan.h"

fn C.vile_scheme_port_quote(const_source &u8, length i64) i64
fn C.vile_scheme_port_word_end(const_source &u8, length i64) i64

@[inline]
fn input_quote(buffer []u8, start int) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			// The caller holds the input port busy. C borrows exactly the live
			// suffix, never reads a partial vector block, and retains no pointer.
			return start + int(unsafe { C.vile_scheme_port_quote(&u8(buffer.data) + start, i64(buffer.len - start)) })
		}
	}
	mut i := start
	for i < buffer.len && buffer[i] != `"` { i++ }
	return i
}

@[inline]
fn input_word_end(buffer []u8, start int) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			// Complete blocks stay within this validated suffix. NUL and UTF-8
			// bytes are ordinary non-delimiters; the reader validates their use.
			return start + int(unsafe { C.vile_scheme_port_word_end(&u8(buffer.data) + start, i64(buffer.len - start)) })
		}
	}
	mut i := start
	for i < buffer.len && !input_delimiter(buffer[i]) { i++ }
	return i
}

fn C.vile_scheme_port_event_end(source &u8, length i64) i64
fn C.vile_scheme_port_quote_end(source &u8, length i64, delimiter u8) i64

@[inline]
fn input_event_end(buffer []u8, start int) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			return start + int(unsafe { C.vile_scheme_port_event_end(&u8(buffer.data) + start, i64(buffer.len - start)) })
		}
	}
	mut i := start
	for i < buffer.len && !input_delimiter(buffer[i]) && buffer[i] !in [`#`, `|`, 92] && buffer[i] < 128 {
		i++
	}
	return i
}

@[inline]
fn input_quote_end(buffer []u8, start int, delimiter u8) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			return start + int(unsafe { C.vile_scheme_port_quote_end(&u8(buffer.data) + start, i64(buffer.len - start), delimiter) })
		}
	}
	mut i := start
	for i < buffer.len && buffer[i] != delimiter { i++ }
	return i
}
