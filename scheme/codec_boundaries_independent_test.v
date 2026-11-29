module scheme

import encoding.hex

// Authored independently against immutable85, without compiling or execution.
struct CbrReviewEvent {
	kind       CodecStepKind
	scalar     rune
	raw        int
	carry      int
	failed     bool
	pending_cr bool
	queued     rune
}

fn cbr_review_bytes(text string) []u8 {
	return hex.decode(text) or { panic(err.msg()) }
}

fn cbr_review_scalar(ch rune, raw int) CbrReviewEvent {
	return CbrReviewEvent{ kind: .scalar, scalar: ch, raw: raw }
}

fn cbr_review_bad(mode ErrorHandlingMode, raw int, carry int, pending_cr bool) CbrReviewEvent {
	return CbrReviewEvent{
		kind:       if mode == .replace { CodecStepKind.scalar } else { CodecStepKind.malformed }
		scalar:     if mode == .replace { rune(0xfffd) } else { rune(0) }
		raw:        raw
		carry:      carry
		failed:     mode == .raise
		pending_cr: pending_cr
	}
}

fn cbr_review_step(mut cursor TranscoderDecoder, mut input CodecInput, normalized bool) !CodecStep {
	if normalized { return cursor.next(mut input) }
	return cursor.next_decoded(mut input)
}

// Cut positions are absolute and may include an empty first/final chunk.
// Failed steps are observed and resumed on the same cursor, not restarted.
fn cbr_review_trace(bytes []u8, codec CodecKind, mode ErrorHandlingMode, cuts []int, normalized bool) []CbrReviewEvent {
	mut cursor := TranscoderDecoder{ eol: .lf, mode: mode, decoder: CodecDecoder{ codec: codec } }
	mut result := []CbrReviewEvent{}
	mut base := 0
	mut finished := false
	for part, end in cuts {
		assert end >= base && end <= bytes.len
		mut input := codec_input(bytes[base..end], part == cuts.len - 1)
		mut stopped := false
		for _ in 0 .. bytes.len * 4 + 16 {
			mut step := CodecStep{}
			if value := cbr_review_step(mut cursor, mut input, normalized) {
				step = value
			} else {
				assert err.msg().contains('decoding'), err.msg()
				result << CbrReviewEvent{
					kind:       .malformed
					raw:        base + input.position
					carry:      cursor.decoder.count
					failed:     true
					pending_cr: cursor.pending_cr
					queued:     if cursor.has_queued { cursor.queued } else { rune(0) }
				}
				continue
			}
			if step.kind == .need_input {
				assert !input.final && input.position == input.length
				assert cursor.decoder.count <= 4
				stopped = true
				break
			}
			if step.kind == .finished {
				assert input.final
				finished = true
				stopped = true
				break
			}
			result << CbrReviewEvent{
				kind:       step.kind
				scalar:     step.scalar
				raw:        base + input.position
				carry:      cursor.decoder.count
				pending_cr: cursor.pending_cr
				queued:     if cursor.has_queued { cursor.queued } else { rune(0) }
			}
		}
		assert stopped
		base = end
	}
	assert finished && base == bytes.len
	return result
}

fn cbr_review_byte_cuts(length int) []int {
	mut cuts := []int{}
	for end in 1 .. length + 1 { cuts << end }
	if cuts.len == 0 { cuts << 0 }
	return cuts
}

fn cbr_review_all_cuts(bytes []u8, codec CodecKind, mode ErrorHandlingMode, normalized bool, expected []CbrReviewEvent) {
	for split in 0 .. bytes.len + 1 {
		assert cbr_review_trace(bytes, codec, mode, [split, bytes.len], normalized) == expected, 'split=${split},codec=${codec},mode=${mode}'
	}
	assert cbr_review_trace(bytes, codec, mode, cbr_review_byte_cuts(bytes.len), normalized) == expected
}

fn test_cbr_review_raw_helper_exposes_ignored_gap_without_normalizing_or_flushing_cr() {
	mut cursor := TranscoderDecoder{ eol: .lf, mode: .ignore, decoder: CodecDecoder{ codec: .utf8 } }
	mut input := codec_input(cbr_review_bytes('0dff42'), true)
	first := cursor.next_decoded(mut input) or { panic(err.msg()) }
	assert first.kind == .scalar && first.scalar == `\r` && input.position == 1
	assert !cursor.pending_cr
	_, produced := cursor.normalize_scalar(first.scalar)
	assert !produced && cursor.pending_cr
	bad := cursor.next_decoded(mut input) or { panic(err.msg()) }
	assert bad.kind == .malformed && input.position == 2
	assert cursor.pending_cr && !cursor.has_queued
	next := cursor.next_decoded(mut input) or { panic(err.msg()) }
	assert next.scalar == `B` && input.position == 3 && cursor.pending_cr
	lf, emitted := cursor.normalize_scalar(next.scalar)
	assert emitted && lf == `\n` && !cursor.pending_cr
	assert cursor.has_queued && cursor.queued == `B`
	assert (cursor.next(mut input) or { panic(err.msg()) }).scalar == `B`
	assert input.position == 3
}

fn test_cbr_review_utf8_raw_scalar_and_error_boundaries_are_invariant_at_every_byte_cut() {
	bytes := cbr_review_bytes('41e282acff42')
	for mode in [ErrorHandlingMode.ignore, .replace, .raise] {
		cbr_review_all_cuts(bytes, .utf8, mode, false, [cbr_review_scalar(`A`, 1),
			cbr_review_scalar(0x20ac, 4), cbr_review_bad(mode, 5, 0, false), cbr_review_scalar(`B`, 6)])
	}
}

fn test_cbr_review_utf8_noncontinuation_remains_unconsumed_after_malformed_prefix() {
	for mode in [ErrorHandlingMode.ignore, .replace, .raise] {
		cbr_review_all_cuts(cbr_review_bytes('e28242'), .utf8, mode, false,
			[cbr_review_bad(mode, 2, 0, false), cbr_review_scalar(`B`, 3)])
	}
}

fn test_cbr_review_utf8_truncated_prefix_finishes_one_error_piece_at_all_cuts() {
	for mode in [ErrorHandlingMode.ignore, .replace, .raise] {
		cbr_review_all_cuts(cbr_review_bytes('e282'), .utf8, mode, false,
			[cbr_review_bad(mode, 2, 0, false)])
	}
}

fn test_cbr_review_utf16_bad_high_surrogate_prefetches_valid_word_without_committing_its_unit() {
	for encoded in ['feffd80000410042', 'fffe00d841004200'] {
		for mode in [ErrorHandlingMode.ignore, .replace, .raise] {
			// Physical6 minus retained2 locates the malformed high-unit end4.
			// A then emits at physical6 with zero extra caller bytes consumed.
			cbr_review_all_cuts(cbr_review_bytes(encoded), .utf16, mode, false,
				[cbr_review_bad(mode, 6, 2, false), cbr_review_scalar(`A`, 6),
					cbr_review_scalar(`B`, 8)])
		}
	}
}

fn test_cbr_review_utf16_high_surrogate_plus_odd_tail_remains_two_error_pieces() {
	for encoded in ['d80000', 'fffe00d800'] {
		prefix := if encoded.starts_with('fffe') { 2 } else { 0 }
		for mode in [ErrorHandlingMode.ignore, .replace, .raise] {
			cbr_review_all_cuts(cbr_review_bytes(encoded), .utf16, mode, false,
				[cbr_review_bad(mode, prefix + 3, 1, false),
					cbr_review_bad(mode, prefix + 3, 0, false)])
		}
	}
}

fn test_cbr_review_utf16_bom_and_surrogate_raw_endpoints_survive_all_splits_and_byte_chunks() {
	for encoded in ['feff0041d83dde000042', 'fffe41003dd800de4200'] {
		cbr_review_all_cuts(cbr_review_bytes(encoded), .utf16, .raise, false,
			[cbr_review_scalar(`A`, 4), cbr_review_scalar(0x1f600, 8), cbr_review_scalar(`B`, 10)])
	}
	for encoded in ['feff', 'fffe'] {
		cbr_review_all_cuts(cbr_review_bytes(encoded), .utf16, .raise, false, [])
	}
}

fn test_cbr_review_utf16_only_initial_bom_is_hidden_and_no_bom_defaults_big_endian() {
	for encoded in ['fefffeff0041', 'fffefffe4100'] {
		cbr_review_all_cuts(cbr_review_bytes(encoded), .utf16, .raise, false,
			[cbr_review_scalar(0xfeff, 4), cbr_review_scalar(`A`, 6)])
	}
	cbr_review_all_cuts(cbr_review_bytes('0041feff0042'), .utf16, .raise, false,
		[cbr_review_scalar(`A`, 2), cbr_review_scalar(0xfeff, 4), cbr_review_scalar(`B`, 6)])
}

fn test_cbr_review_normalizer_none_and_every_enabled_eol_keep_raw_decode_separate() {
	for ch in [rune(`\r`), `\n`, 0x85, 0x2028, `Z`] {
		mut no_eol := TranscoderDecoder{ eol: .none }
		out, produced := no_eol.normalize_scalar(ch)
		assert produced && out == ch && !no_eol.pending_cr && !no_eol.has_queued
		for eol in [EolStyle.lf, .cr, .crlf, .nel, .crnel, .ls] {
			mut cursor := TranscoderDecoder{ eol: eol }
			scalar, emitted := cursor.normalize_scalar(ch)
			if ch == `\r` {
				assert !emitted && cursor.pending_cr && !cursor.has_queued
			} else {
				assert emitted && !cursor.pending_cr && !cursor.has_queued
				assert scalar == if ch == `Z` { rune(`Z`) } else { rune(`\n`) }
			}
		}
	}
}

fn test_cbr_review_pending_cr_queues_only_non_lf_nel_successor_and_replays_without_raw_read() {
	for ch in [rune(`\n`), 0x85, 0x2028, `\r`, `λ`, 0] {
		mut cursor := TranscoderDecoder{ eol: .lf, mode: .raise }
		_, first := cursor.normalize_scalar(`\r`)
		assert !first && cursor.pending_cr
		out, produced := cursor.normalize_scalar(ch)
		assert produced && out == `\n` && !cursor.pending_cr
		assert cursor.has_queued == (ch != `\n` && ch != 0x85)
		mut empty := CodecInput{ final: true }
		if cursor.has_queued {
			assert cursor.queued == ch
			expected := if ch == `λ` || ch == 0 { ch } else { rune(`\n`) }
			assert (cursor.next(mut empty) or { panic(err.msg()) }).scalar == expected
			assert empty.position == 0 && !cursor.has_queued && !cursor.pending_cr
		}
		assert (cursor.next(mut empty) or { panic(err.msg()) }).kind == .finished
	}
}

fn test_cbr_review_full_next_cr_ignore_gap_and_non_lf_queue_show_physical_lookahead() {
	cbr_review_all_cuts(cbr_review_bytes('0dffcebb42'), .utf8, .ignore, true,
		[CbrReviewEvent{ kind: .scalar, scalar: `\n`, raw: 4, queued: `λ` },
			cbr_review_scalar(`λ`, 4), cbr_review_scalar(`B`, 5)])
}

fn test_cbr_review_full_next_cr_gap_lf_and_nel_modes_preserve_error_and_queue_order() {
	for encoded in ['0dff0a42', '0dffc28542'] {
		end := if encoded == '0dff0a42' { 3 } else { 4 }
		bytes := cbr_review_bytes(encoded)
		cbr_review_all_cuts(bytes, .utf8, .ignore, true,
			[cbr_review_scalar(`\n`, end), cbr_review_scalar(`B`, end + 1)])
		cbr_review_all_cuts(bytes, .utf8, .replace, true,
			[CbrReviewEvent{ kind: .scalar, scalar: `\n`, raw: 2, queued: 0xfffd },
				cbr_review_scalar(0xfffd, 2), cbr_review_scalar(`\n`, end),
				cbr_review_scalar(`B`, end + 1)])
		cbr_review_all_cuts(bytes, .utf8, .raise, true,
			[cbr_review_bad(.raise, 2, 0, true), cbr_review_scalar(`\n`, end),
				cbr_review_scalar(`B`, end + 1)])
	}
}

fn test_cbr_review_queued_cr_chains_preserve_three_newlines_and_unicode_lookahead() {
	cbr_review_all_cuts(cbr_review_bytes('0d0d0a0dcebb42'), .utf8, .raise, true,
		[CbrReviewEvent{ kind: .scalar, scalar: `\n`, raw: 2, queued: `\r` },
			cbr_review_scalar(`\n`, 3),
			CbrReviewEvent{ kind: .scalar, scalar: `\n`, raw: 6, queued: `λ` },
			cbr_review_scalar(`λ`, 6), cbr_review_scalar(`B`, 7)])
}

fn test_cbr_review_pending_cr_survives_ignored_bad_byte_and_split_utf8_nel_until_complete() {
	mut cursor := TranscoderDecoder{ eol: .lf, mode: .ignore, decoder: CodecDecoder{ codec: .utf8 } }
	mut first := codec_input(cbr_review_bytes('0dff'), false)
	assert (cursor.next(mut first) or { panic(err.msg()) }).kind == .need_input
	assert first.position == 2 && cursor.pending_cr && !cursor.has_queued
	mut second := codec_input([u8(0xc2)], false)
	assert (cursor.next(mut second) or { panic(err.msg()) }).kind == .need_input
	assert second.position == 1 && cursor.pending_cr && cursor.decoder.count == 1
	mut last := codec_input([u8(0x85), `B`], true)
	assert (cursor.next(mut last) or { panic(err.msg()) }).scalar == `\n`
	assert last.position == 1 && !cursor.pending_cr && !cursor.has_queued
	assert (cursor.next(mut last) or { panic(err.msg()) }).scalar == `B`
	assert last.position == 2
}

fn test_cbr_review_utf16_codec_retained_word_and_normalizer_queue_are_independent() {
	bytes := cbr_review_bytes('000dd8000041000a')
	cbr_review_all_cuts(bytes, .utf16, .ignore, true,
		[CbrReviewEvent{ kind: .scalar, scalar: `\n`, raw: 6, queued: `A` }, cbr_review_scalar(`A`, 6),
			cbr_review_scalar(`\n`, 8)])
	cbr_review_all_cuts(bytes, .utf16, .replace, true,
		[
			CbrReviewEvent{ kind: .scalar, scalar: `\n`, raw: 6, carry: 2, queued: 0xfffd },
			CbrReviewEvent{ kind: .scalar, scalar: 0xfffd, raw: 6, carry: 2 },
			cbr_review_scalar(`A`, 6),
			cbr_review_scalar(`\n`, 8),
		])
	cbr_review_all_cuts(bytes, .utf16, .raise, true,
		[cbr_review_bad(.raise, 6, 2, true),
			CbrReviewEvent{ kind: .scalar, scalar: `\n`, raw: 6, queued: `A` },
			cbr_review_scalar(`A`, 6), cbr_review_scalar(`\n`, 8)])
}

fn test_cbr_review_raw_finished_does_not_flush_cr_but_full_next_does_once() {
	mut cursor := TranscoderDecoder{ eol: .lf, mode: .raise }
	_, produced := cursor.normalize_scalar(`\r`)
	assert !produced && cursor.pending_cr
	mut empty := CodecInput{ final: true }
	assert (cursor.next_decoded(mut empty) or { panic(err.msg()) }).kind == .finished
	assert cursor.pending_cr
	assert (cursor.next(mut empty) or { panic(err.msg()) }).scalar == `\n`
	assert !cursor.pending_cr && !cursor.has_queued && empty.position == 0
	assert (cursor.next(mut empty) or { panic(err.msg()) }).kind == .finished
}
