module scheme

import arena

fn test_late_binding_comparison_allocates_no_memory_after_declarations() {
	mut vm := new()
	before := vm.eval("#'late-name") or { panic(err) }
	vm.define('late-name', integer(42)) or { panic(err) }
	after := vm.eval("#'late-name") or { panic(err) }
	space := vm.new_environment() or { panic(err) }
	ns_before := vm.eval_in("#'late-name", space) or { panic(err) }
	vm.define_in(space, 'late-name', integer(42)) or { panic(err) }
	ns_after := vm.eval_in("#'late-name", space) or { panic(err) }
	vm.eval("(define-syntax private-pair (lambda (stx) (syntax-case stx ()
  ((_ first second) #'(begin (define (first) #'private-name)
    (define private-name 42) (define (second) #'private-name))))))
  (private-pair get-before get-after)") or { panic(err) }
	private_before := vm.eval('(get-before)') or { panic(err) }
	private_after := vm.eval('(get-after)') or { panic(err) }
	mut storage := arena.new(chunk_size: 4096)
	storage.push()
	used := storage.used()
	for _ in 0 .. 1000 {
		assert free_syntax_identifier_equal(before, after) or { panic(err) }
		assert free_syntax_identifier_equal(ns_before, ns_after) or { panic(err) }
		assert free_syntax_identifier_equal(private_before, private_after) or { panic(err) }
	}
	assert storage.used() == used
	storage.pop()
	storage.free()
}
