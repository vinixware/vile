module lexer

import encoding.utf8

// SIMD skips only complete, in-bounds blocks. Scalar tails and special bytes
// retain the scanner's byte columns, CRLF handling and exact escape errors.
// ASCII and string checks use fused native kernels with scalar results. The
// comment path uses whole-mask comparisons to avoid per-lane mask copies.
// -d vile_scalar disables these fast paths for comparison and regression tests.
fn source_properties(source string) (bool, bool) {
	mut i := 0
	$if gcc || clang {
		$if !vile_scalar ? {
			for i <= source.len - 16 {
				if block_non_ascii(source, i) { break }
				i += 16
			}
		}
	}
	for i < source.len && source[i] < 0x80 { i++ }
	if i == source.len { return true, true }
	return unsafe { utf8.validate(source.str + i, source.len - i) }, false
}

fn valid_source(source string) bool {
	valid, _ := source_properties(source)
	return valid
}

@[noinline]
fn comment_end(source string, start int) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			return native_comment_ascii_end(source, start)
		}
	}
	mut i := start
	for i < source.len && source[i] !in [`\r`, `\n`] { i++ }
	return i
}

fn string_run_end(source string, start int) int {
	mut i := start
	$if gcc || clang {
		$if !vile_scalar ? {
			for i <= source.len - 16 {
				if block_string_special(source, i) {
					break
				}
				i += 16
			}
		}
	}
	for i < source.len && source[i] !in [`"`, `\\`, `\r`, `\n`] {
		i++
	}
	return i
}

@[inline]
fn identifier_end(source string, start int) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			return native_identifier_end(source, start)
		}
	}
	mut i := start
	for i < source.len && is_subsequent(source[i]) { i++ }
	return i
}

// Unicode-only scanner paths. Ordinary ASCII sources call the original kernels
// above, using the ASCII proof already obtained during UTF8 validation.
@[noinline]
fn comment_end_unicode(source string, start int) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			return native_comment_unicode_end(source, start)
		}
	}
	mut i := start
	for i < source.len {
		if source[i] in [`\r`, `\n`] || unicode_line_start(source, i, true) { return i }
		i++
	}
	return i
}

fn string_run_end_unicode(source string, start int) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			return native_string_unicode_end(source, start)
		}
	}
	mut i := start
	for i < source.len {
		if source[i] in [`"`, `\\`, `\r`, `\n`] || unicode_line_start(source, i, false) { return i }
		i++
	}
	return i
}

fn unicode_line_start(source string, pos int, paragraph bool) bool {
	if source[pos] == 0xc2 { return pos + 1 < source.len && source[pos + 1] == 0x85 }
	return source[pos] == 0xe2 && pos + 2 < source.len && source[pos + 1] == 0x80 && (source[pos + 2] == 0xa8 || (paragraph && source[pos + 2] == 0xa9))
}

// Entered after a validated legacy escape; plain strings retain their original
// run kernel. Only quote/backslash pairs are consumed here, leaving all line
// handling and extended-escape validation to the scanner.
fn string_legacy_run_end(source string, start int) int {
	$if gcc || clang {
		$if !vile_scalar ? {
			return native_string_legacy_end(source, start)
		}
	}
	mut at := start
	for at < source.len {
		c := source[at]
		if c == `\\` {
			if at + 1 >= source.len || source[at + 1] !in [`"`, `\\`] { return at }
			at += 2
		} else {
			if c in [`"`, `\r`, `\n`] { return at }
			at++
		}
	}
	return at
}
