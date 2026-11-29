module scheme

const transcoder_native_descriptors = [
	NativeDescriptor{'latin-1-codec', transcoder_latin1}
	NativeDescriptor{'utf-8-codec', transcoder_utf8}
	NativeDescriptor{'utf-16-codec', transcoder_utf16}
	NativeDescriptor{'native-eol-style', transcoder_native_eol}
	NativeDescriptor{'native-transcoder', transcoder_native}
	NativeDescriptor{'make-transcoder', transcoder_make}
	NativeDescriptor{'transcoder-codec', transcoder_codec}
	NativeDescriptor{'transcoder-eol-style', transcoder_eol}
	NativeDescriptor{'transcoder-error-handling-mode', transcoder_error_mode}
	NativeDescriptor{'bytevector->string', transcoder_to_string}
	NativeDescriptor{'string->bytevector', transcoder_to_bytes}
	NativeDescriptor{'transcoded-port', transcoder_attach}
	NativeDescriptor{'port-transcoder', transcoder_port_options},
]!

fn (mut vm VM) install_transcoder_primitives() {
	for i in 0 .. transcoder_native_descriptors.len {
		entry := &transcoder_native_descriptors[i]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .native, name: entry.name, owner: vm.owner, native: entry.callback }))
	}
}

fn transcoder_latin1(mut _vm VM, args []Value) !Value {
	check_arity('latin-1-codec', args.len, 0, 0)!
	return codec_value(.latin1)
}

fn transcoder_utf8(mut _vm VM, args []Value) !Value {
	check_arity('utf-8-codec', args.len, 0, 0)!
	return codec_value(.utf8)
}

fn transcoder_utf16(mut _vm VM, args []Value) !Value {
	check_arity('utf-16-codec', args.len, 0, 0)!
	return codec_value(.utf16)
}

fn transcoder_native_eol(mut vm VM, args []Value) !Value {
	check_arity('native-eol-style', args.len, 0, 0)!
	return vm.transcoder_symbols().eol[int(native_eol())]
}

fn transcoder_native(mut _vm VM, args []Value) !Value {
	check_arity('native-transcoder', args.len, 0, 0)!
	return transcoder_value(.utf8, native_eol(), .replace)
}

@[direct_array_access]
fn transcoder_make(mut _vm VM, args []Value) !Value {
	check_arity('make-transcoder', args.len, 1, 3)!
	codec := args[0].as_codec()!
	eol := if args.len > 1 { parse_eol(args[1])! } else { native_eol() }
	mode := if args.len > 2 { parse_error_mode(args[2])! } else { ErrorHandlingMode.replace }
	return transcoder_value(codec, eol, mode)
}

@[direct_array_access]
fn transcoder_codec(mut _vm VM, args []Value) !Value {
	check_arity('transcoder-codec', args.len, 1, 1)!
	codec, _, _ := args[0].as_transcoder()!
	return codec_value(codec)
}

@[direct_array_access]
fn transcoder_eol(mut vm VM, args []Value) !Value {
	check_arity('transcoder-eol-style', args.len, 1, 1)!
	_, eol, _ := args[0].as_transcoder()!
	return vm.transcoder_symbols().eol[int(eol)]
}

@[direct_array_access]
fn transcoder_error_mode(mut vm VM, args []Value) !Value {
	check_arity('transcoder-error-handling-mode', args.len, 1, 1)!
	_, _, mode := args[0].as_transcoder()!
	return vm.transcoder_symbols().mode[int(mode)]
}

@[direct_array_access]
fn transcoder_to_string(mut _vm VM, args []Value) !Value {
	check_arity('bytevector->string', args.len, 2, 2)!
	codec, eol, mode := args[1].as_transcoder()!
	data := bytevector_data(args[0])!
	return transcode_bytes(data.bytes, codec, eol, mode)
}

@[direct_array_access]
fn transcoder_to_bytes(mut _vm VM, args []Value) !Value {
	check_arity('string->bytevector', args.len, 2, 2)!
	codec, eol, mode := args[1].as_transcoder()!
	text := string_data(args[0])!
	return transcode_text(text, codec, eol, mode)
}
