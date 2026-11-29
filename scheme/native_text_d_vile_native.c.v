module scheme

// The VM's existing reader owns UTF-8 decoding, full-width index checks and
// revision-aware cursor reuse. This callback allocates no Scheme value and
// cannot call user code. Its borrowed handles die with the native invocation.
@[direct_array_access]
fn native_text_io(operation i64, args &C.VileNativeValue, argc i64, out &C.VileNativeValue) {
	unsafe { *out = C.VileNativeValue{k: 6} }
	if operation !in [i64(6), i64(7)] || argc != (if operation == 6 { 1 } else { 2 }) { return }
	packet := unsafe { args[0] }
	if packet.k !in [i64(12), i64(13)] { return }
	text := native_host_value(packet)
	index := if operation == 7 { native_host_value(unsafe { args[1] }) } else { unspecified() }
	result := read_primitive(if operation == 6 { Primitive.string_length } else { Primitive.string_ref }, text, index, int(argc))
	if result.tag == .unspecified { return }
	scalar := native_scalar(result)
	if scalar.k == 0 { return }
	unsafe { *out = C.VileNativeValue{x: scalar.x, k: scalar.k} }
}
