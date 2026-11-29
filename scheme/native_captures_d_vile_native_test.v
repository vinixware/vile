module scheme

fn test_native_captured_counter_loop_stages_and_commits_in_one_entry() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define cells (let ((n 0))
 (list (lambda()(set! n (+ n 1)) n) (lambda()n))))
 (define counter (car cells)) (define peek (cadr cells))
 (define (run f n) (let loop ((i 0)(sum 0))
  (if (= i n) sum (loop (+ i 1) (+ sum (f))))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('run')!,[vm.lookup('counter')!,integer(4096)])!.whole() == 8390656
		hits,deopts := vm.native_execution_stats()
		assert hits == 1 && deopts == 0
		return unspecified()
	})!
	assert vm.call(vm.lookup('peek')!,[])!.whole() == 4096
}

fn test_native_capture_reads_share_writes_across_closures_and_lexical_depths() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define cells (let ((n 0))
 (list (lambda(d)(set! n (+ n d)) n)
       (let ((unused 0)) (lambda()n)))))
 (define inc (car cells)) (define read (cadr cells))
 (define (work f g d)(f d) (+ (g) (g)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[vm.lookup('inc')!,vm.lookup('read')!,integer(5)])!.whole() == 10
		assert vm.call(vm.lookup('work')!,[vm.lookup('inc')!,vm.lookup('read')!,integer(7)])!.whole() == 24
		hits,deopts := vm.native_execution_stats()
		assert hits == 2 && deopts == 0
		return unspecified()
	})!
	assert vm.call(vm.lookup('read')!,[])!.whole() == 12
}

fn test_native_capture_alias_guards_follow_same_code_provider_environment_changes() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (make n)(list (lambda(d)(set! n (+ n d)) n) (lambda()n)))
 (define a (make 1)) (define b (make 100))
 (define (work f g)(f 1)(g)) (define (other f g)(f 1)(g))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		a,b := vm.lookup('a')!,vm.lookup('b')!
		ai,ar := a.pair_pointer().car,a.pair_pointer().cdr.pair_pointer().car
		bi,br := b.pair_pointer().car,b.pair_pointer().cdr.pair_pointer().car
		work,other := vm.lookup('work')!,vm.lookup('other')!
		assert vm.call(work,[ai,ar])!.whole() == 2
		assert vm.call(work,[ai,br])!.whole() == 100
		assert vm.call(work,[bi,br])!.whole() == 101
		assert vm.call(work,[bi,ar])!.whole() == 3
		assert vm.call(other,[ai,br])!.whole() == 102
		assert vm.call(other,[ai,ar])!.whole() == 5
		return unspecified()
	})!
}

fn test_native_capture_alias_guards_distinguish_two_writers_from_one_shared_cell() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (make n)(lambda(d)(set! n (+ n d)) n))
 (define a (make 1)) (define b (make 100))
 (define (work f g)(+ (f 1) (g 10))) (define (other f g)(+ (f 1) (g 10)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		a,b := vm.lookup('a')!,vm.lookup('b')!
		assert vm.call(vm.lookup('work')!,[a,b])!.whole() == 112
		assert vm.call(vm.lookup('work')!,[a,a])!.whole() == 16
		assert vm.call(vm.lookup('other')!,[a,a])!.whole() == 38
		assert vm.call(vm.lookup('other')!,[a,b])!.whole() == 145
		return unspecified()
	})!
}

fn test_native_capture_scalar_types_and_external_updates_remain_live() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define cells (let ((n 0)) (list (lambda(x)(set! n x) n) (lambda()n))))
 (define put (car cells)) (define peek (cadr cells)) (define (forward x)(put x))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		for x in [integer(7),real(0.5),boolean(false),nil_value(),unspecified()] {
			actual := vm.call(vm.lookup('forward')!,[x])!
			assert actual.tag == x.tag && write(actual)! == write(x)!
			assert write(vm.call(vm.lookup('peek')!,[])!)! == write(x)!
		}
		hits,deopts := vm.native_execution_stats()
		assert hits == 10 && deopts == 0
		return unspecified()
	})!
	vm.call(vm.lookup('put')!,[integer(41)])!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('peek')!,[])!.whole() == 41
		return unspecified()
	})!
}

fn test_native_capture_and_vector_effects_replay_once_after_errors_and_overflow() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define cells (let ((n 0))
 (list (lambda(v)(set! n (+ n 1))(vector-set! v 0 (+ (vector-ref v 0) 1))(car (quote ())))
       (lambda(v)(set! n (+ n 1))(vector-set! v 0 (+ (vector-ref v 0) 1))(+ 9223372036854775807 1))
       (lambda()n))))
 (define bad (car cells)) (define overflow (cadr cells)) (define peek (caddr cells))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([integer(0)])
		if _ := vm.call(vm.lookup('bad')!,[v]) { return error('invalid pair read succeeded') }
		assert v.vector_pointer().items[0].whole() == 1
		assert vm.call(vm.lookup('overflow')!,[v])!.tag == .big_integer
		assert v.vector_pointer().items[0].whole() == 2
		_,deopts := vm.native_execution_stats()
		assert deopts >= 2
		return unspecified()
	})!
	assert vm.call(vm.lookup('peek')!,[])!.whole() == 2
}

fn test_native_capture_rejects_unsupported_publication_before_any_commit() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (callback x)(+ x 1))
 (define cells (let ((n 0)(m 0))
  (list (lambda(v f)(set! n (+ n 1))(vector-set! v 0 (+ 1 (vector-ref v 0)))(set! m f)n)
        (lambda()n) (lambda()m))))
 (define work (car cells)) (define peek (cadr cells)) (define stored (caddr cells))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([integer(0)])
		callback := vm.lookup('callback')!
		assert vm.call(vm.lookup('work')!,[v,callback])!.whole() == 1
		assert v.vector_pointer().items[0].whole() == 1
		_,deopts := vm.native_execution_stats()
		assert deopts >= 1
		return unspecified()
	})!
	assert vm.call(vm.lookup('peek')!,[])!.whole() == 1
	assert vm.call(vm.lookup('stored')!,[])!.pointer() == vm.lookup('callback')!.pointer()
}

fn test_native_capture_private_pair_store_replays_with_real_vm_locations() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define cells (let ((n 0)(m 0))
 (list (lambda(v)(set! n (+ n 1))(vector-set! v 0 (+ 1 (vector-ref v 0)))
         (set! m (cons 7 (quote ()))) (car m)) (lambda()n) (lambda()m))))
 (define work (car cells)) (define peek (cadr cells)) (define stored (caddr cells))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([integer(0)])
		assert vm.call(vm.lookup('work')!,[v])!.whole() == 7
		assert v.vector_pointer().items[0].whole() == 1
		_,deopts := vm.native_execution_stats()
		assert deopts >= 1
		return unspecified()
	})!
	assert vm.call(vm.lookup('peek')!,[])!.whole() == 1
	assert write(vm.call(vm.lookup('stored')!,[])!)! == '(7)'
}

fn test_native_capture_procedure_replacement_never_uses_a_stale_code_id() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (make bias)(lambda(x)(+ x bias)))
 (define a (make 1)) (define b (make 41)) (define c (lambda(x)(* x 10)))
 (define work (let ((f a)) (lambda(next x)(set! f next)(f x))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[vm.lookup('b')!,integer(1)])!.whole() == 42
		assert vm.call(vm.lookup('work')!,[vm.lookup('c')!,integer(1)])!.whole() == 10
		assert vm.call(vm.lookup('work')!,[vm.lookup('a')!,integer(1)])!.whole() == 2
		return unspecified()
	})!
}

fn test_native_capture_mutation_keeps_continuation_reentry_effects() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define saved #f)
 (define cells (let ((n 0)) (list
  (lambda()(set! n (+ n 1))(call/cc (lambda(k)(set! saved k)n))) (lambda()n))))
 (define work (car cells)) (define peek (cadr cells))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[])!.whole() == 1
		assert vm.call(vm.lookup('saved')!,[integer(5)])!.whole() == 5
		assert vm.call(vm.lookup('saved')!,[integer(9)])!.whole() == 9
		return unspecified()
	})!
	assert vm.call(vm.lookup('peek')!,[])!.whole() == 1
}

fn test_native_capture_mutation_works_in_vile_syntax_and_clears_borrowed_cells() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval_alt('make := fn(n) { fn(d) { n = n + d\n n } }\ncounter := make(0)\nforward := fn(d) { counter(d) }')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('forward')!,[integer(7)])!.whole() == 7
		assert vm.call(vm.lookup('forward')!,[integer(9)])!.whole() == 16
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		assert scope.hits == 2 && scope.deopts == 0 && isnil(scope.capture_plan)
		for cell in scope.capture_cells { assert isnil(cell.env) }
		return unspecified()
	})!
}

fn test_native_capture_mutation_preserves_vile_implicit_callback_and_scope_results() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define v (vector 0)) (define (callback)(vector-set! v 0 (+ 1 (vector-ref v 0))) 42)')!
	vm.eval_alt('cells := let((n(0),), list(fn(f) { n = n + 1\n f }, fn() { n + 0 }))\nwork := car(cells)\npeek := cadr(cells)\nscoped := fn(f) { 1 + let((unused(0),), { f }) }')!
	assert vm.call(vm.lookup('scoped')!,[vm.lookup('callback')!])!.whole() == 43
	vm.eval('(vector-set! v 0 0)')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		callback := vm.lookup('callback')!
		assert vm.call(vm.lookup('work')!,[callback])!.whole() == 42
		assert vm.call(vm.lookup('scoped')!,[callback])!.whole() == 43
		hits,deopts := vm.native_execution_stats()
		assert hits == 2 && deopts == 0
		return unspecified()
	})!
	assert vm.call(vm.lookup('peek')!,[])!.whole() == 1
	assert vm.lookup('v')!.vector_pointer().items[0].whole() == 2
}

fn test_native_capture_mutation_keeps_vile_implicit_tail_loops_bounded() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval_alt('work := fn(n) { let(loop, (), { n = n - 1\n if n == 0 { 42 } else { loop } }) }')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[integer(4096)])!.whole() == 42
		hits,deopts := vm.native_execution_stats()
		assert hits == 1 && deopts == 0
		return unspecified()
	})!
}

fn test_native_tiny_captured_mutator_roots_keep_the_vm_path() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define cells (let ((n 0)) (list (lambda()(set! n (+ n 1))) (lambda()n))))
 (define tick (car cells)) (define peek (cadr cells))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		for _ in 0 .. 100 { vm.call(vm.lookup('tick')!,[])! }
		hits,deopts := vm.native_execution_stats()
		assert hits == 0 && deopts == 0
		return unspecified()
	})!
	assert vm.call(vm.lookup('peek')!,[])!.whole() == 100
}
