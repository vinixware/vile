module scheme

// Bytevector storage is fixed for its lifetime. Validate through the VM type,
// and retain only its owner handle in the existing C-stack undo journal.
@[direct_array_access]
fn native_bytevector_io(context voidptr, journal &C.VileNativeVectorJournal, operation i64, args &C.VileNativeValue, argc i64, out &C.VileNativeValue) {
	if argc != (if operation == 3 { 2 } else if operation == 4 { 1 } else { 3 }) { return }
	target := unsafe { args[0] }
	if target.k !in [i64(10), i64(11)] { return }
	content := unsafe { &Bytevector(voidptr(target.x)) }
	if operation == 4 {
		unsafe { *out = C.VileNativeValue{x: content.bytes.len, k: 1} }
		return
	}
	index := unsafe { args[1] }
	if index.k != 1 || index.x < 0 || index.x >= content.bytes.len { return }
	if operation == 3 {
		unsafe { *out = C.VileNativeValue{x: (&u8(content.bytes.data))[index.x], k: 1} }
		return
	}
	if operation != 5 || target.k != 10 { return }
	value := unsafe { args[2] }
	if value.k != 1 || value.x < 0 || value.x > 255 { return }
	mut scope := unsafe { &NativeScope(context) }
	address := unsafe { voidptr(&(&u8(content.bytes.data))[index.x]) }
	if !scope.record_sequence_write(journal, voidptr(content), -index.x - 1, address, 1) { return }
	unsafe {
		(&u8(content.bytes.data))[index.x] = u8(value.x)
		*out = C.VileNativeValue{k: 5}
	}
}
