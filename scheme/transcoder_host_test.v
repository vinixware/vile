module scheme

import arena

fn test_codec_and_transcoder_handles_survive_owning_region_reset_without_export_copies() {
	mut region := arena.new()
	region.push()
	codec := codec_value(.utf16)
	transcoder := transcoder_value(.utf16, .crnel, .raise)
	mut vm := new()
	constructed := vm.eval('(make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode ignore))') or { panic(err.msg()) }
	region.pop()
	region.reset()
	assert codec.as_codec() or { panic(err.msg()) } == .utf16
	kind, eol, mode := transcoder.as_transcoder() or { panic(err.msg()) }
	assert kind == .utf16 && eol == .crnel && mode == .raise
	a, b, c := constructed.as_transcoder() or { panic(err.msg()) }
	assert a == .utf8 && b == .none && c == .ignore
	region.free()
	assert constructed.whole() == transcoder_value(.utf8, .none, .ignore).whole()
}

fn test_transcoded_results_export_from_nested_regions_and_do_not_alias_inputs() {
	mut outer := arena.new()
	mut inner := arena.new()
	outer.push()
	mut vm := new()
	input := literal_value(string_value('Aλ😀\n'.repeat(300)))
	transcoder := transcoder_value(.utf16, .crlf, .replace)
	inner.push()
	bytes := vm.call(vm.lookup('string->bytevector') or { panic(err.msg()) }, [input, transcoder]) or { panic(err.msg()) }
	text := vm.call(vm.lookup('bytevector->string') or { panic(err.msg()) }, [bytes, transcoder]) or { panic(err.msg()) }
	assert !bytes.read_only && !text.read_only
	assert inner.owns(bytes.pointer()) && inner.owns(bytes.bytevector_pointer().bytes.data)
	assert inner.owns(text.pointer()) && inner.owns(text.text().str)
	bytes.bytevector_pointer().bytes[1] = 66
	assert input.text() == 'Aλ😀\n'.repeat(300) && text.text() == input.text()
	inner.pop()
	owned_bytes := bytes.bytevector_items() or { panic(err.msg()) }
	owned_text := text.as_string() or { panic(err.msg()) }
	inner.free()
	assert owned_bytes.len == 3600 && owned_text == input.text()
	outer.pop()
	final_bytes := owned_bytes.clone()
	final_text := owned_text.clone()
	outer.free()
	assert final_bytes.len == 3600 && final_bytes[1] == 66
	assert final_text == 'Aλ😀\n'.repeat(300)
	unsafe {
		final_bytes.free()
		final_text.free()
	}
}

fn test_decoder_retains_owned_prefix_and_no_borrowed_refill_storage() {
	mut decoder := CodecDecoder{ codec: .utf8 }
	mut region := arena.new()
	region.push()
	mut input := codec_input([u8(0xe2), 0x82], false)
	assert decoder.next(mut input).kind == .need_input
	region.pop()
	region.free()
	mut next := codec_input([u8(0xac), 65], true)
	assert decoder.next(mut next).scalar == 0x20ac
	assert decoder.next(mut next).scalar == 65
	assert decoder.next(mut next).kind == .finished
}

fn test_transcoders_preserve_existing_strict_utf8_and_computational_utf16_policy() {
	mut vm := new()
	if _ := vm.eval('(utf8->string (bytevector 226 130))') {
		assert false
	}
	assert vm.eval('(bytevector->string (bytevector 226 130) (make-transcoder (utf-8-codec) (eol-style none)))') or { panic(err.msg()) }.text() == '�'
	assert vm.eval("(utf16->string (bytevector 216 0 0) 'big)") or { panic(err.msg()) }.text() == '�'
	assert vm.eval('(bytevector->string (bytevector 216 0 0) (make-transcoder (utf-16-codec) (eol-style none)))') or { panic(err.msg()) }.text() == '��'
	vm.define('malformed', string_value([u8(0xff), 0xe2, 0x82, 65].bytestr())) or { panic(err.msg()) }
	assert vm.eval('(bytevector->string (string->bytevector malformed (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))) (make-transcoder (utf-8-codec) (eol-style none)))') or { panic(err.msg()) }.text() == '���A'
}
