module scheme

fn test_library_driver_counts_keep_sequential_positions_wider_than_operands() {
	// The largest library constant operand is representable although its driver
	// instruction positions exceed signed32. Count validation allocates nothing.
	assert library_instruction_count(2147483647, 3, 2) or { panic(err.msg()) } == 6442450943
	assert library_instruction_count(1073741824, 2, 4) or { panic(err.msg()) } == 2147483652
	assert library_instruction_count(0, 3, 2) or { panic(err.msg()) } == 2
	for args in [[int(-1), 3, 2], [int(1), 0, 2], [int(1), 3, -1], [int(9223372036854775807), 3,
		2]] {
		if _ := library_instruction_count(args[0], args[1], args[2]) {
			assert false
		}
	}
}

fn test_library_export_storage_preserves_variable_and_transformer_bindings() {
	mut vm := new()
	value := vm.eval('(define-library (storage test)
  (export payload make-packet get-text)
  (import (vile base))
  (begin
   (define payload #u8(65 66))
   (define-record-type packet (fields bytes))
   (define-syntax get-text
    (syntax-rules () ((_ object)
     (bytevector->string (packet-bytes object)
      (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))))))
  (import (prefix (storage test) s:))
  (s:get-text (s:make-packet s:payload))') or { panic(err.msg()) }
	assert value.as_string() or { panic(err.msg()) } == 'AB'
}
