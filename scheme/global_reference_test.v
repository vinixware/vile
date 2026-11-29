module scheme

import reader

fn test_generated_forward_globals_resolve_through_nested_definition_macros() {
	mut vm := new()
	assert vm.eval('(define-syntax make-record
	 (syntax-rules () ((_ type make pred field)
	  (define-record-type type (make x) pred (x field)))))
	 (define-syntax export-reader
	 (syntax-rules () ((_ exported)
	  (begin (define (exported) (field (make 42)))
	   (make-record type make pred field)))))
	 (export-reader get) (get)') or { panic(err) }.whole() == 42
	assert write(vm.eval('(define hidden 99)
	 (define-syntax private-state
	 (syntax-rules () ((_ getter setter)
	  (begin (define (getter) hidden) (define (setter v) (set! hidden v)) (define hidden 42)))))
	 (private-state get-hidden set-hidden!)
	 (set-hidden! 43) (list hidden (get-hidden))') or { panic(err) }) or { panic(err) } == '(99 43)'
}

fn test_free_global_reference_caches_invalidate_when_a_private_binding_is_created() {
	mut vm := new()
	assert write(vm.eval('(define first-result #f)
	 (define-syntax replace-private-plus
	 (syntax-rules () ((_ exported)
	  (begin (define (exported) (+ 20 22)) (set! first-result (exported))
	   (define + *) (list first-result (exported))))))
	 (replace-private-plus compute)') or { panic(err) }) or { panic(err) } == '(42 440)'
	function := vm.lookup('compute') or { panic(err) }.procedure_pointer().function
	for instruction in function.instructions {
		assert instruction.op != .global_reference
	}
	for constant in function.constants {
		assert constant.tag != .global_reference
	}
	assert vm.eval('(compute)') or { panic(err) }.whole() == 440
	assert vm.eval('(+ 20 22)') or { panic(err) }.whole() == 42
}

fn test_free_macro_globals_keep_mutable_definition_site_locations_and_assignments() {
	mut vm := new()
	vm.eval('(define counter 1)
	 (define-syntax read-counter (syntax-rules () ((_) counter)))
	 (define-syntax write-counter (syntax-rules () ((_ v) (set! counter v))))
	 (define (reader) (read-counter)) (define (writer v) (write-counter v))') or { panic(err) }
	assert vm.eval('(reader)') or { panic(err) }.whole() == 1
	vm.eval('(writer 42)') or { panic(err) }
	assert vm.eval('(reader)') or { panic(err) }.whole() == 42
	assert write(vm.eval('(let ((counter 99)) (writer 43) (list counter (reader)))') or { panic(err) }) or { panic(err) } == '(99 43)'
	assert write(vm.eval('(list counter (reader))') or { panic(err) }) or { panic(err) } == '(43 43)'
	vm.eval('(define unrelated 0) (set! counter 44)') or { panic(err) }
	assert vm.eval('(reader)') or { panic(err) }.whole() == 44
}

fn test_compiled_functions_and_staged_drivers_release_the_borrowed_global_name_table() {
	mut vm := new()
	vm.eval('(define-syntax marker (syntax-rules () ((_) 42)))') or { panic(err) }
	code := vm.new_code(reader.read_all('') or { panic(err) }, vm.next_context(), unsafe { nil }, '')
	assert !isnil(code.known_globals)
	function := compile_program(code, [])
	assert isnil(function.code.known_globals)
	assert isnil(function.code.compiler_vm)
	vm.eval('(define saved #f) (call/cc (lambda (k) (set! saved k) 0)) 42') or { panic(err) }
	continuation := vm.lookup('saved') or { panic(err) }.procedure_pointer().continuation
	assert isnil(continuation.function.code.known_globals)
	assert isnil(continuation.function.code.compiler_vm)
	assert isnil(continuation.function.code.syntax_base)
	for frame in continuation.frames {
		if !isnil(frame.function.code) {
			assert isnil(frame.function.code.known_globals)
			assert isnil(frame.function.code.compiler_vm)
			assert isnil(frame.function.code.syntax_base)
		}
	}
}
