module scheme

fn test_native_private_wind_order_saved_result_and_tail_position() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work n) (let ((answer
 (dynamic-wind (lambda () (set! n (+ n 1)))
               (lambda () (set! n (+ n 2)) n)
               (lambda () (set! n (+ n 4)))))) (+ (* answer 100) n)))
 (define (tail n) (dynamic-wind (lambda () (set! n (+ n 1)))
 (lambda () (set! n (+ n 2)) n) (lambda () (set! n (+ n 4)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(5)])!.whole() == 812
		assert vm.call(vm.lookup('work')!, [integer(17)])!.whole() == 2024
		assert vm.call(vm.lookup('tail')!, [integer(5)])!.whole() == 8
		return unspecified()
	})!
}

fn test_native_private_wind_nested_callbacks_keep_each_stage() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work) (let ((events 0))
 (let ((answer (dynamic-wind
 (lambda () (set! events (+ (* events 10) 1)))
 (lambda () (dynamic-wind
  (lambda () (set! events (+ (* events 10) 2)))
  (lambda () (set! events (+ (* events 10) 3)) 9)
  (lambda () (set! events (+ (* events 10) 4)))))
 (lambda () (set! events (+ (* events 10) 5))))))
 (+ (* answer 100000) events))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, []Value{})!.whole() == 912345
		return unspecified()
	})!
}

fn test_native_private_wind_repeated_callback_definitions_reset_locals() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work n) (let ((sum 0)) (let loop ((i 0))
 (if (= i n) sum (begin
 (dynamic-wind (lambda () (define x 1) (set! sum (+ sum x)))
               (lambda () (define x 2) (set! sum (+ sum x)))
               (lambda () (define x 4) (set! sum (+ sum x))))
 (loop (+ i 1)))))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(7)])!.whole() == 49
		assert vm.call(vm.lookup('work')!, [integer(19)])!.whole() == 133
		return unspecified()
	})!
}

fn test_native_private_wind_body_vector_identity_survives_after_mutation() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work v) (dynamic-wind (lambda () #f) (lambda () v)
 (lambda () (vector-set! v 0 42))))')!
	v := vm.eval('(vector 0)')!
	vm.with_native_execution(fn [v] (mut vm VM) !Value {
		result := vm.call(vm.lookup('work')!, [v])!
		assert result.pointer() == v.pointer() && write(result)! == '#(42)'
		return unspecified()
	})!
}

fn test_native_private_wind_overflow_replay_keeps_each_effect_once() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work v) (dynamic-wind
 (lambda () (vector-set! v 0 (+ (vector-ref v 0) 1)))
 (lambda () (vector-set! v 0 (+ (vector-ref v 0) 2)) (vector-ref v 0))
 (lambda () (vector-set! v 0 (+ (vector-ref v 0) 4)) (+ 9223372036854775807 1))))')!
	v := vm.eval('(vector 0)')!
	vm.with_native_execution(fn [v] (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [v])!.whole() == 3
		assert write(v)! == '#(7)'
		return unspecified()
	})!
}

fn test_native_private_wind_after_failure_replays_before_raising() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work v) (dynamic-wind
 (lambda () (vector-set! v 0 (+ (vector-ref v 0) 1)))
 (lambda () (vector-set! v 0 (+ (vector-ref v 0) 2)) 42)
 (lambda () (vector-set! v 0 (+ (vector-ref v 0) 4)) (vector-ref v 9))))')!
	v := vm.eval('(vector 0)')!
	vm.with_native_execution(fn [v] (mut vm VM) !Value {
		_ := vm.call(vm.lookup('work')!, [v]) or {
			assert err.msg().contains('index')
			assert write(v)! == '#(7)'
			return unspecified()
		}
		return error('expected invalid vector index in after callback')
	})!
}

fn test_native_private_wind_alias_and_rebinding_keep_user_callable() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define bridge dynamic-wind)
 (define (work n) (bridge (lambda () (set! n (+ n 1)))
 (lambda () n) (lambda () (set! n (+ n 10)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(5)])!.whole() == 6
		vm.eval('(set! bridge (lambda (before body after) 99))')!
		assert vm.call(vm.lookup('work')!, [integer(5)])!.whole() == 99
		return unspecified()
	})!
}

fn test_native_private_wind_fresh_capture_providers_remain_independent() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (make state) (lambda ()
 (let ((answer (dynamic-wind (lambda () (set! state (+ state 1)))
 (lambda () (set! state (+ state 2)) state)
 (lambda () (set! state (+ state 4)))))) (+ (* answer 100) state))))
 (define a (make 1)) (define b (make 10))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('a')!, []Value{})!.whole() == 408
		gc_collect()
		assert vm.call(vm.lookup('b')!, []Value{})!.whole() == 1317
		assert vm.call(vm.lookup('a')!, []Value{})!.whole() == 1115
		return unspecified()
	})!
}

fn test_native_private_wind_multiple_values_keep_full_vm_protocol() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (many) (call-with-values
 (lambda () (dynamic-wind (lambda () (values)) (lambda () (values 2 3)) (lambda () (values 4 5))))
 (lambda (a b) (+ (* a 10) b))))
 (define (ignored) (dynamic-wind (lambda () (values)) (lambda () 42) (lambda () (values 1 2))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('many')!, []Value{})!.whole() == 23
		assert vm.call(vm.lookup('ignored')!, []Value{})!.whole() == 42
		return unspecified()
	})!
}

fn test_native_private_wind_noncallable_after_is_checked_before_any_effect() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work v) (dynamic-wind
 (lambda () (vector-set! v 0 1)) (lambda () 42) 17))')!
	v := vm.eval('(vector 0)')!
	vm.with_native_execution(fn [v] (mut vm VM) !Value {
		_ := vm.call(vm.lookup('work')!, [v]) or {
			assert err.msg().contains('three procedures')
			assert write(v)! == '#(0)'
			return unspecified()
		}
		return error('expected dynamic-wind procedure validation')
	})!
}

fn test_native_private_wind_continuation_replays_after_native_scope_cleanup() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define saved #f) (define events 0)
 (define (work) (dynamic-wind (lambda () (set! events (+ events 1)))
 (lambda () (call/cc (lambda (k) (set! saved k) 10)))
 (lambda () (set! events (+ events 100)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, []Value{})!.whole() == 10
		assert vm.lookup('events')!.whole() == 101
		return unspecified()
	})!
	gc_collect()
	assert vm.call(vm.lookup('saved')!, [integer(20)])!.whole() == 20
	assert vm.lookup('events')!.whole() == 202
	gc_collect()
	assert vm.call(vm.lookup('saved')!, [integer(30)])!.whole() == 30
	assert vm.lookup('events')!.whole() == 303
}

fn test_native_private_wind_vile_frontend_shares_parent_mutation() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval_alt('work := fn(n) { state := n\n answer := dynamic-wind(fn() { state = state + 1 }, fn() { state = state + 2\n state }, fn() { state = state + 4 })\n answer * 100 + state }')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(3)])!.whole() == 610
		return unspecified()
	})!
}

fn test_native_private_wind_outer_private_recursion_cannot_skip_after() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work n) (let ((sum 0))
 (let ((answer (let loop ((i n)) (if (= i 0) sum
 (dynamic-wind (lambda () (set! sum (+ sum 1)))
               (lambda () (loop (- i 1)))
               (lambda () (set! sum (+ sum 10))))))))
 (+ (* answer 1000) sum))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(4)])!.whole() == 4044
		assert vm.call(vm.lookup('work')!, [integer(9)])!.whole() == 9099
		return unspecified()
	})!
}

fn test_native_private_wind_after_arity_failure_keeps_prior_effects() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work v) (dynamic-wind
 (lambda () (vector-set! v 0 (+ (vector-ref v 0) 1)))
 (lambda () (vector-set! v 0 (+ (vector-ref v 0) 2)) 42)
 (lambda (unexpected) unexpected)))')!
	v := vm.eval('(vector 0)')!
	vm.with_native_execution(fn [v] (mut vm VM) !Value {
		_ := vm.call(vm.lookup('work')!, [v]) or {
			assert err.msg().contains('argument')
			assert write(v)! == '#(3)'
			return unspecified()
		}
		return error('expected after callback arity failure')
	})!
}

fn test_native_private_wind_observed_operator_is_never_an_inert_marker() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (observe) (let ((x 1)) dynamic-wind))
 (define (truth) (let ((x 1)) (if dynamic-wind 42 0)))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('observe')!, []Value{})!.pointer() == vm.lookup('dynamic-wind')!.pointer()
		assert vm.call(vm.lookup('truth')!, []Value{})!.whole() == 42
		return unspecified()
	})!
}
