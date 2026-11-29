module scheme

fn test_native_binding_helpers_keep_parallel_initializers_and_nontail_results() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (work x)
 (+ (let ((a (begin (set! x (+ x 1)) x))
          (b (begin (set! x (* x 2)) x))) (+ (* a 100) b))
    (let* ((a (+ x 1)) (b (+ a x))) (+ a b))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[integer(1)])!.whole() == 218
		assert vm.call(vm.lookup('work')!,[integer(2)])!.whole() == 326
		hits,deopts := vm.native_execution_stats()
		assert hits == 2 && deopts == 0
		return unspecified()
	})!
}

fn test_native_binding_helpers_keep_tail_calls_and_nested_lexical_depths() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (make bias) (lambda(n)
 (let loop ((i n) (sum 0))
  (if (= i 0) sum
   (let ((x (+ i bias)))
    (let ((y (+ x 1))) (loop (- i 1) (+ sum x y))))))))
 (define work (make 3))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[integer(4096)])!.whole() == 16809984
		hits,deopts := vm.native_execution_stats()
		assert hits == 1 && deopts == 0
		return unspecified()
	})!
}

fn test_native_binding_helpers_keep_empty_scopes_and_parent_assignments() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (work x)
 (let () (set! x (+ x 1)) (define y (+ x 2))
  (let ((z (+ y 3))) (set! y (+ z x))) (+ y x)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[integer(10)])!.whole() == 38
		hits,deopts := vm.native_execution_stats()
		assert hits == 1 && deopts == 0
		return unspecified()
	})!
}

fn test_native_binding_helpers_preserve_escaped_locations_and_fresh_closures() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (make x)(let ((n x))(lambda(d)(set! n (+ n d)) n)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		a := vm.call(vm.lookup('make')!,[integer(1)])!
		b := vm.call(vm.lookup('make')!,[integer(10)])!
		assert a.pointer() != b.pointer()
		before,_ := vm.native_execution_stats()
		assert before == 0
		assert vm.call(a,[integer(2)])!.whole() == 3
		assert vm.call(b,[integer(4)])!.whole() == 14
		assert vm.call(a,[integer(5)])!.whole() == 8
		hits,_ := vm.native_execution_stats()
		assert hits == 0
		return unspecified()
	})!
}

fn test_native_binding_helpers_preserve_continuation_reentry() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define saved #f)
 (define (work)(let ((x 10)) (+ x (call/cc (lambda(k)(set! saved k) 0)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[])!.whole() == 10
		assert vm.call(vm.lookup('saved')!,[integer(5)])!.whole() == 15
		assert vm.call(vm.lookup('saved')!,[integer(9)])!.whole() == 19
		return unspecified()
	})!
}

fn test_native_binding_helpers_reset_uninitialized_definitions_before_replay() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define (work v)
 (let loop ((i 0))
  (let ((unused 0))
   (if (= i 0) 0 x)
   (define x 99)
   (vector-set! v 0 (+ 1 (vector-ref v 0)))
   (loop (+ i 1)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		v := vector([integer(0)])
		if _ := vm.call(vm.lookup('work')!,[v]) { return error('uninitialized binding was reused') }
		assert v.vector_pointer().items[0].whole() == 1
		_,deopts := vm.native_execution_stats()
		assert deopts > 0
		return unspecified()
	})!
}

fn test_native_binding_helpers_refresh_inlined_global_guards_and_captures() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define offset 1) (define (helper x)(+ x 2))
 (define cells (let ((bias 3))
  (list (lambda(x)(let ((y (helper x))) (+ y bias offset)))
        (lambda(n)(set! bias n)))))
 (define work (car cells)) (define change (cadr cells))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		result := vm.eval('(list (work 10) (begin (change 20) (work 10))
  (begin (set! offset 30) (work 10))
  (begin (set! helper (lambda(x)(* x 2))) (work 10)))')!
		assert write(result)! == '(16 33 62 70)'
		return unspecified()
	})!
}

fn test_native_binding_helpers_run_actual_wm_callback_chain_in_one_entry() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval($embed_file('../bench/wm/common.scm').to_string())!
	vm.eval('(define (make-run callback)(lambda(s n)
 (let loop ((i 0))
  (if (< i n)
   (begin (wm-invoke callback s (modulo i 64) (modulo i 13)) (loop (+ i 1)))
   (vector-ref s 4)))))
 (define run (make-run (wm-callback 7)))')!
	root := vm.lookup('run')!
	before := vm.call(vm.lookup('wm-new')!,[integer(3)])!
	expected := vm.call(root,[before,integer(4096)])!
	actual := vm.call(vm.lookup('wm-new')!,[integer(3)])!
	vm.with_native_execution(fn [actual,expected] (mut vm VM) !Value {
		assert vm.call(vm.lookup('run')!,[actual,integer(4096)])!.whole() == expected.whole()
		hits,deopts := vm.native_execution_stats()
		assert hits == 1 && deopts == 0
		return unspecified()
	})!
	assert write(actual)! == write(before)!
}

fn test_native_binding_helpers_work_in_vile_frontend() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval_alt('work := fn(x) { y := x + 1\n let((z(y + 2),), { x = x + z })\n x + y }')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!,[integer(10)])!.whole() == 34
		hits,deopts := vm.native_execution_stats()
		assert hits == 1 && deopts == 0
		return unspecified()
	})!
}

fn test_native_binding_helpers_revalidate_hygienic_private_global_references() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.with_native_execution(fn (mut vm VM) !Value {
		result := vm.eval('(define first #f)
 (define-syntax emit-work (syntax-rules () ((_ exported)
  (begin (define (exported x) (let ((y (+ x 1))) (+ y 2)))
   (set! first (exported 20)) (define + *) (list first (exported 20))))))
 (emit-work compute)')!
		assert write(result)! == '(23 40)'
		assert vm.call(vm.lookup('compute')!,[integer(10)])!.whole() == 20
		assert vm.eval('(+ 20 22)')!.whole() == 42
		return unspecified()
	})!
}
