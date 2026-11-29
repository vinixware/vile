module scheme

import encoding.hex
import os

fn test_resumable_decoder_every_split_matches_independent_whole_codec_fixtures() {
	fixture := os.read_file(@VMODROOT + '/scheme/testdata/transcoder_decode.tsv') or { panic(err.msg()) }
	mut count, mut splits := 0, 0
	for line in fixture.split_into_lines() {
		if line == '' || line[0] == `;` { continue }
		fields := line.split('\t')
		assert fields.len == 5, line
		codec := unsafe { CodecKind(fields[0].int()) }
		eol := unsafe { EolStyle(fields[1].int()) }
		mode := unsafe { ErrorHandlingMode(fields[2].int()) }
		bytes := hex.decode(fields[3]) or { panic(err.msg()) }
		expected := if fields[4] == 'error' {
			[]u8{}
		} else {
			hex.decode(fields[4]) or { panic(err.msg()) }
		}
		for split in 0 .. bytes.len + 1 {
			mut decoder := TranscoderDecoder{ eol: eol, mode: mode, decoder: CodecDecoder{ codec: codec } }
			mut output := [2048]u8{}
			mut length := 0
			mut failed := false
			for part in 0 .. 2 {
				if failed { break }
				chunk := if part == 0 { bytes[..split] } else { bytes[split..] }
				mut input := codec_input(chunk, part == 1)
				for {
					step := decoder.next(mut input) or {
						failed = true
						break
					}
					if step.kind == .need_input {
						assert part == 0
						break
					}
					if step.kind == .finished {
						assert part == 1
						break
					}
					assert step.kind == .scalar
					assert length + 4 <= output.len, line
					length += unsafe { utf32_decode_to_buffer(u32(step.scalar), mut &output[length]) }
				}
			}
			assert failed == (fields[4] == 'error'), 'split${split}: ${line}'
			if !failed {
				assert length == expected.len, 'split${split}: ${line}'
				for i in 0 .. length {
					assert output[i] == expected[i], 'split${split},byte${i}: ${line}'
				}
			}
			splits++
		}
		count++
	}
	assert count > 2000 && splits > 20000
}

fn test_decoder_needs_more_without_premature_errors_and_consumes_invalid_data_before_raise() {
	mut utf8_decoder := CodecDecoder{ codec: .utf8 }
	mut prefix := codec_input([u8(0xe2), 0x82], false)
	assert utf8_decoder.next(mut prefix).kind == .need_input
	assert utf8_decoder.count == 2 && prefix.position == 2
	mut suffix := codec_input([u8(0xac)], true)
	assert utf8_decoder.next(mut suffix).scalar == 0x20ac
	assert utf8_decoder.next(mut suffix).kind == .finished
	mut decoder := TranscoderDecoder{ eol: .lf, mode: .raise, decoder: CodecDecoder{ codec: .utf8 } }
	mut bad := codec_input([u8(13), 0xff, 10], true)
	if _ := decoder.next(mut bad) {
		assert false
	}
	assert bad.position == 2 && decoder.pending_cr
	assert decoder.next(mut bad) or { panic(err.msg()) }.scalar == 10
	assert decoder.next(mut bad) or { panic(err.msg()) }.kind == .finished
	mut utf16_decoder := TranscoderDecoder{ eol: .none, mode: .raise, decoder: CodecDecoder{ codec: .utf16 } }
	mut units := codec_input([u8(0xd8), 0x00, 0x00, 0x41], true)
	if _ := utf16_decoder.next(mut units) {
		assert false
	}
	assert units.position == 4 && utf16_decoder.decoder.count == 2
	assert utf16_decoder.next(mut units) or { panic(err.msg()) }.scalar == 65
	assert utf16_decoder.next(mut units) or { panic(err.msg()) }.kind == .finished
}
