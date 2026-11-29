module scheme

fn test_bytevector_runtime_datum_is_self_evaluating_and_macro_transport_preserves_it() {
	mut vm := new()
	original := bytevector([u8(0), 65, 255])
	value := vm.eval_value(original, vm.interaction_environment() or { panic(err.msg()) }) or { panic(err.msg()) }
	assert value.tag == .bytevector
	assert value.bytevector_items() or { panic(err.msg()) } == [u8(0), 65, 255]
	vm.eval('(define-syntax identity (syntax-rules () ((_ value) value)))') or { panic(err.msg()) }
	expression := list([symbol('identity') or { panic(err.msg()) }, original])
	expanded := vm.eval_value(expression, vm.interaction_environment() or { panic(err.msg()) }) or { panic(err.msg()) }
	assert expanded.tag == .bytevector
	assert expanded.bytevector_items() or { panic(err.msg()) } == [u8(0), 65, 255]
}
