module scheme

import arena

fn test_prepared_immediate_transcoder_constructors_accessors_and_hashes_allocate_nothing() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	assert isnil(vm.ports)
	empty := []Value{}
	initial := region.used()
	for _ in 0 .. 1001 {
		_ := transcoder_latin1(mut vm, empty) or { panic(err.msg()) }
		_ := transcoder_utf8(mut vm, empty) or { panic(err.msg()) }
		_ := transcoder_utf16(mut vm, empty) or { panic(err.msg()) }
		_ := transcoder_native(mut vm, empty) or { panic(err.msg()) }
	}
	assert region.used() == initial && isnil(vm.ports)
	symbols := vm.transcoder_symbols()
	prepared := region.used()
	assert vm.transcoder_symbols() == symbols && region.used() == prepared
	for kind in [CodecKind.latin1, .utf8, .utf16] {
		for eol in [EolStyle.lf, .cr, .crlf, .nel, .crnel, .ls, .none] {
			for mode in [ErrorHandlingMode.ignore, .raise, .replace] {
				args := [codec_value(kind), symbols.eol[int(eol)], symbols.mode[int(mode)]]
				value := transcoder_value(kind, eol, mode)
				accessor := [value]
				before := region.used()
				for _ in 0 .. 101 {
					assert eqv(transcoder_make(mut vm, args) or { panic(err.msg()) }, value)
					assert transcoder_codec(mut vm, accessor) or { panic(err.msg()) }.as_codec() or { panic(err.msg()) } == kind
					assert eqv(transcoder_eol(mut vm, accessor) or { panic(err.msg()) }, symbols.eol[int(eol)])
					assert eqv(transcoder_error_mode(mut vm, accessor) or { panic(err.msg()) }, symbols.mode[int(mode)])
					assert identity_key_hash(value) == identity_key_hash(transcoder_value(kind, eol, mode))
				}
				assert region.used() == before
			}
		}
	}
}

fn test_prepared_utf_decoder_encoder_and_eol_cursors_allocate_no_operation_storage() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	source := [u8(65), 0xe2, 0x82, 0xac, 13, 0xc2, 0x85, 0xff, 10]
	text := 'Aλ😀\n\r\n\x85\u2028\u2029'
	before := region.used()
	mut total := 0
	for _ in 0 .. 1001 {
		mut input := codec_input(source, true)
		mut decoder := TranscoderDecoder{ eol: .lf, mode: .replace, decoder: CodecDecoder{ codec: .utf8 } }
		for {
			step := decoder.next(mut input) or { panic(err.msg()) }
			if step.kind == .finished { break }
			total += int(step.scalar)
		}
		mut encoder := TranscoderEncoder{ text: text, codec: .utf16, eol: .crnel, mode: .replace }
		for {
			step := encoder.next() or { panic(err.msg()) }
			if step.kind == .finished { break }
			total += codec_scalar_length(.utf16, step.scalar)
		}
	}
	assert total > 0
	after := region.used()
	assert after == before, 'delta ${after - before}'
}
