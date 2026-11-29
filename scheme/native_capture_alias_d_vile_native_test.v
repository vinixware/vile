module scheme

fn test_native_readonly_capture_aliases_can_change_while_another_cell_is_written() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (make bias)(lambda()bias))
 (define a (make 7)) (define b (make 19))
 (define cells (let ((n 0)) (list (lambda()(set! n (+ n 1)) n) (lambda()n))))
 (define tick (car cells)) (define peek (cadr cells))
 (define (work f g w)(w)(+ (f) (g)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		a,b,w := vm.lookup('a')!,vm.lookup('b')!,vm.lookup('tick')!
		root := vm.lookup('work')!
		assert vm.call(root,[a,a,w])!.whole() == 14
		assert vm.call(root,[a,b,w])!.whole() == 26
		assert vm.call(root,[b,a,w])!.whole() == 26
		hits,deopts := vm.native_execution_stats()
		assert hits == 3 && deopts == 0
		return unspecified()
	})!
	assert vm.call(vm.lookup('peek')!,[])!.whole() == 3
}

fn test_native_readonly_vector_bindings_keep_distinct_payloads_after_alias_changes() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define va (vector 0)) (define vb (vector 100))
 (define (make v)(lambda(d)(vector-set! v 0 (+ (vector-ref v 0) d))(vector-ref v 0)))
 (define a (make va)) (define b (make vb))
 (define tick (let ((n 0))(lambda()(set! n (+ n 1)) n)))
 (define (work f g w)(w)(+ (f 1) (g 10)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		a,b,w := vm.lookup('a')!,vm.lookup('b')!,vm.lookup('tick')!
		root := vm.lookup('work')!
		assert vm.call(root,[a,a,w])!.whole() == 12
		assert vm.call(root,[a,b,w])!.whole() == 122
		hits,deopts := vm.native_execution_stats()
		assert hits == 2 && deopts == 0
		return unspecified()
	})!
	assert vm.lookup('va')!.vector_pointer().items[0].whole() == 12
	assert vm.lookup('vb')!.vector_pointer().items[0].whole() == 110
}
