module scheme

import arena
import encoding.hex
import os

struct CrdEvent {
	scalar rune
	raw    int
	failed bool
}

struct CrdTrace {
mut:
	events   []CrdEvent
	header   int = -1
	frontier int
	failed   bool
}

fn crd_check(condition bool, message string) {
	if !condition { panic(message) }
}

fn crd_point(base Value, offset int) CustomRawPoint {
	return custom_raw_point(base, offset) or { panic(err.msg()) }
}

fn crd_trace(bytes []u8, codec CodecKind, eol EolStyle, mode ErrorHandlingMode, cuts []int, base Value, stop_error bool) CrdTrace {
	mut cursor := TranscoderDecoder{ eol: eol, mode: mode, decoder: CodecDecoder{ codec: codec } }
	mut track := CustomRawBoundaryDecoder{}
	mut trace := CrdTrace{}
	zero := crd_point(base, 0)
	mut start := 0
	for part, end in cuts {
		crd_check(end >= start && end <= bytes.len, 'invalid raw test cuts')
		track.begin(crd_point(base, start), cursor.decoder.count) or { panic(err.msg()) }
		mut input := codec_input(bytes[start..end], part == cuts.len - 1)
		mut stopped := false
		for _ in 0 .. bytes.len * 4 + 16 {
			mut step := CodecStep{}
			if value := track.next(mut cursor, mut input) {
				step = value
			} else {
				crd_check(err.msg().contains('decoding'), err.msg())
				trace.failed = true
				trace.events << CrdEvent{ failed: true, raw: int(track.scalar_end.delta(zero)) }
				if stop_error { return trace }
				continue
			}
			if track.header_pending {
				header := track.take_header()
				crd_check(trace.header == -1, 'header observed more than once')
				trace.header = int(header.delta(zero))
				crd_check(!track.header_end.valid && isnil(track.header_end.origin.pointer())
					&& isnil(track.header_end.initial), 'taken header retains roots')
			}
			crd_check(track.trail.len == cursor.decoder.count + 1, 'obsolete codec provenance retained')
			if step.kind == .need_input {
				crd_check(part < cuts.len - 1 && input.position == input.length, 'invalid need-input boundary')
				stopped = true
				break
			}
			if step.kind == .finished {
				crd_check(part == cuts.len - 1, 'premature decoder EOF')
				trace.frontier = int(track.frontier().delta(zero))
				stopped = true
				break
			}
			crd_check(step.kind == .scalar, 'unhandled tracked step')
			point := track.scalar_end
			crd_check(point.delta(zero) >= 0 && point.delta(zero) <= bytes.len, 'raw endpoint outside source')
			trace.events << CrdEvent{ scalar: step.scalar, raw: int(point.delta(zero)) }
			if !cursor.pending_cr { crd_check(!track.cr_end.valid, 'retired CR retains an origin') }
			if !cursor.has_queued {
				crd_check(!track.queued_end.valid, 'retired queued scalar retains an origin')
			}
		}
		crd_check(stopped, 'raw decoder did not stop')
		start = end
	}
	crd_check(start == bytes.len && trace.frontier == bytes.len, 'incorrect EOF raw frontier')
	return trace
}

fn crd_scalar(ch rune, raw int) CrdEvent { return CrdEvent{ scalar: ch, raw: raw } }

fn test_custom_raw_decoder_independent_golden_outputs_at_every_split() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/transcoder_decode.tsv') or { panic(err.msg()) }
	mut vm := new()
	base := vm.eval('(expt 2 100)') or { panic(err.msg()) }
	mut fixtures := 0
	mut splits := 0
	for line in fixture.split_into_lines() {
		if line == '' || line[0] == `;` { continue }
		fields := line.split('\t')
		crd_check(fields.len == 5, line)
		codec := unsafe { CodecKind(fields[0].int()) }
		eol := unsafe { EolStyle(fields[1].int()) }
		mode := unsafe { ErrorHandlingMode(fields[2].int()) }
		bytes := hex.decode(fields[3]) or { panic(err.msg()) }
		for split in 0 .. bytes.len + 1 {
			trace := crd_trace(bytes, codec, eol, mode, [split, bytes.len], base, true)
			crd_check(trace.failed == (fields[4] == 'error'), 'split ${split}: ${line}')
			if !trace.failed {
				mut text := ''
				for event in trace.events { text += event.scalar.str() }
				crd_check(hex.encode(text.bytes()) == fields[4], 'split ${split}: ${line}')
			}
			splits++
		}
		fixtures++
	}
	crd_check(fixtures > 2000 && splits > 20000, 'golden coverage unexpectedly small')
}

struct CrdOracle {
	hex    string
	codec  CodecKind         = .utf8
	mode   ErrorHandlingMode = .replace
	eol    EolStyle          = .lf
	header int               = -1
	events []CrdEvent
}

fn test_custom_raw_decoder_independent_physical_endpoints_at_every_split_and_byte_refill() {
	oracles := [
		CrdOracle{ hex: '0d4243', events: [crd_scalar(`\n`, 1), crd_scalar(`B`, 2), crd_scalar(`C`, 3)] },
		CrdOracle{
			hex:    '0d0a4243'
			events: [crd_scalar(`\n`, 2), crd_scalar(`B`, 3), crd_scalar(`C`, 4)]
		},
		CrdOracle{
			hex:    '0dc2854243'
			events: [crd_scalar(`\n`, 3), crd_scalar(`B`, 4), crd_scalar(`C`, 5)]
		},
		CrdOracle{
			hex:    '0dff4243'
			mode:   .ignore
			events: [crd_scalar(`\n`, 1), crd_scalar(`B`, 3), crd_scalar(`C`, 4)]
		},
		CrdOracle{
			hex:    '0dff0a4243'
			mode:   .ignore
			events: [crd_scalar(`\n`, 3), crd_scalar(`B`, 4), crd_scalar(`C`, 5)]
		},
		CrdOracle{
			hex:    '0dff4243'
			mode:   .raise
			events: [CrdEvent{ failed: true, raw: 2 }, crd_scalar(`\n`, 2), crd_scalar(`B`, 3),
				crd_scalar(`C`, 4)]
		},
		CrdOracle{
			hex:    'd80000420043'
			codec:  .utf16
			events: [crd_scalar(0xfffd, 2), crd_scalar(`B`, 4), crd_scalar(`C`, 6)]
		},
		CrdOracle{ hex: 'd80012', codec: .utf16, events: [crd_scalar(0xfffd, 2), crd_scalar(0xfffd, 3)] },
		CrdOracle{
			hex:    'd83dde000042'
			codec:  .utf16
			events: [crd_scalar(0x1f600, 4), crd_scalar(`B`, 6)]
		},
		CrdOracle{
			hex:    'feff00410042'
			codec:  .utf16
			header: 2
			events: [crd_scalar(`A`, 4), crd_scalar(`B`, 6)]
		},
		CrdOracle{
			hex:    'fffe41004200'
			codec:  .utf16
			header: 2
			events: [crd_scalar(`A`, 4), crd_scalar(`B`, 6)]
		},
		CrdOracle{
			hex:    'efbbbf4142'
			events: [crd_scalar(0xfeff, 3), crd_scalar(`A`, 4), crd_scalar(`B`, 5)]
		},
		CrdOracle{ hex: 'ffff', mode: .ignore, events: []CrdEvent{} },
		CrdOracle{ hex: 'feff', codec: .utf16, header: 2, events: []CrdEvent{} },
	]
	mut vm := new()
	base := vm.eval('(expt 2 100)') or { panic(err.msg()) }
	for oracle in oracles {
		bytes := hex.decode(oracle.hex) or { panic(err.msg()) }
		mut cuts := []int{}
		for end in 1 .. bytes.len + 1 { cuts << end }
		for split in -1 .. bytes.len + 1 {
			trace := crd_trace(bytes, oracle.codec, oracle.eol, oracle.mode,
				if split == -1 { cuts } else { [split, bytes.len] }, base, false)
			crd_check(trace.events == oracle.events && trace.header == oracle.header,
				'${oracle.hex}, split ${split}: ${trace}')
		}
	}
}

fn test_custom_raw_decoder_noncontiguous_surrogate_carry_keeps_older_unit_endpoint() {
	mut cursor := TranscoderDecoder{ mode: .replace, decoder: CodecDecoder{ codec: .utf16 } }
	mut track := CustomRawBoundaryDecoder{}
	track.begin(crd_point(integer(100), 0), 0) or { panic(err.msg()) }
	mut first := codec_input([u8(0xd8), 0], false)
	step := track.next(mut cursor, mut first) or { panic(err.msg()) }
	crd_check(step.kind == .need_input && cursor.decoder.count == 2, 'high surrogate carry')
	track.begin(crd_point(integer(1000), 0), cursor.decoder.count) or { panic(err.msg()) }
	mut second := codec_input([u8(0), 66], true)
	replacement := track.next(mut cursor, mut second) or { panic(err.msg()) }
	crd_check(replacement.scalar == 0xfffd, 'missing replacement')
	crd_check((track.scalar_end.absolute() or { panic(err.msg()) }).whole() == 102, 'prefetched word relabeled older malformed unit')
	queued := track.next(mut cursor, mut second) or { panic(err.msg()) }
	crd_check(queued.scalar == `B` && (track.scalar_end.absolute() or { panic(err.msg()) }).whole() == 1002, 'new publication word endpoint')
}

fn test_custom_raw_decoder_error_after_backwards_publication_commits_stream_order() {
	mut cursor := TranscoderDecoder{ eol: .lf, mode: .raise, decoder: CodecDecoder{ codec: .utf8 } }
	mut track := CustomRawBoundaryDecoder{}
	track.begin(crd_point(integer(100), 0), 0) or { panic(err.msg()) }
	mut first := codec_input([u8(13)], false)
	step := track.next(mut cursor, mut first) or { panic(err.msg()) }
	crd_check(step.kind == .need_input && cursor.pending_cr, 'missing CR carry')
	track.begin(crd_point(integer(10), 0), 0) or { panic(err.msg()) }
	mut second := codec_input([u8(255), 66], true)
	if _ := track.next(mut cursor, mut second) { panic('expected decoding error') }
	crd_check((track.scalar_end.absolute() or { panic(err.msg()) }).whole() == 11, 'error endpoint')
	line := track.next(mut cursor, mut second) or { panic(err.msg()) }
	crd_check(line.scalar == `\n` && (track.scalar_end.absolute() or { panic(err.msg()) }).whole() == 11, 'CR undid committed backwards-coordinate error')
	letter := track.next(mut cursor, mut second) or { panic(err.msg()) }
	crd_check(letter.scalar == `B` && (track.scalar_end.absolute() or { panic(err.msg()) }).whole() == 12, 'queued scalar endpoint')
}

fn test_custom_raw_decoder_mutable_input_can_be_retried_after_checkpoint_rollback() {
	mut cursor := TranscoderDecoder{ mode: .raise, decoder: CodecDecoder{ codec: .utf8 } }
	mut track := CustomRawBoundaryDecoder{}
	track.begin(crd_point(integer(100), 0), 0) or { panic(err.msg()) }
	mut bytes := [u8(65), 255, 66]
	mut input := codec_input(bytes, true)
	first := track.next(mut cursor, mut input) or { panic(err.msg()) }
	crd_check(first.scalar == `A`, 'first scalar')
	saved_cursor := cursor
	saved_track := track
	saved_offset := input.position
	if _ := track.next(mut cursor, mut input) { panic('expected decoding error') }
	cursor = saved_cursor
	track = saved_track
	input.position = saved_offset
	bytes[1] = 67
	corrected := track.next(mut cursor, mut input) or { panic(err.msg()) }
	crd_check(corrected.scalar == `C` && (track.scalar_end.absolute() or { panic(err.msg()) }).whole() == 102, 'retry did not observe repaired input')
}

fn test_custom_raw_decoder_scalar_steps_and_checkpoints_have_no_per_scalar_arena_growth() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	base := vm.eval('(expt 2 100)') or { panic(err.msg()) }
	mut cursor := TranscoderDecoder{ mode: .raise, decoder: CodecDecoder{ codec: .utf8 } }
	mut track := CustomRawBoundaryDecoder{}
	track.begin(crd_point(base, 0), 0) or { panic(err.msg()) }
	bytes := []u8{len: 10001, init: 65}
	mut input := codec_input(bytes, true)
	track.next(mut cursor, mut input) or { panic(err.msg()) }
	before := region.used()
	for offset in 1 .. 10001 {
		checkpoint := track
		step := track.next(mut cursor, mut input) or { panic(err.msg()) }
		crd_check(step.scalar == `A` && checkpoint.scalar_end.offset == offset
			&& track.scalar_end.offset == offset + 1, 'tracked scalar/checkpoint')
	}
	crd_check(region.used() == before, 'per-scalar decoder/point/checkpoint allocation')
}
