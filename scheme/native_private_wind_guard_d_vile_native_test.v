module scheme

import arena
import strings

fn test_native_private_wind_bridge_rejects_near_matching_instruction_shapes() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	bridge := vm.lookup('dynamic-wind')!.procedure_pointer()
	for variant in 0 .. 15 {
		mut instructions := bridge.function.instructions.clone()
		if variant < 10 {
			index := variant / 2
			instructions[index] = Instruction{...instructions[index],
				a: if variant % 2 == 0 { 1 } else { 0 },
				b: if variant % 2 == 1 { 1 } else { 0 }}
		} else if variant == 10 {
			instructions[3] = Instruction{...instructions[3], op: .ret}
		} else if variant == 11 {
			instructions.delete_last()
		}
		function := &Function{code: bridge.function.code, params: if variant == 12 { 2 } else { 3 },
			rest: variant == 13, slot_count: if variant == 14 { 4 } else { 5 }, instructions: instructions}
		candidate := &Procedure{mode: .closure, owner: vm.owner, function: function}
		assert native_control_operator(candidate) == 0
	}
}

fn test_native_private_wind_lexical_shadow_keeps_ordinary_closure_behavior() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work n) (let ((dynamic-wind (lambda (a b c) 99)))
 (dynamic-wind (lambda () (set! n 1)) (lambda () n) (lambda () (set! n 2)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(5)])!.whole() == 99
		return unspecified()
	})!
}

fn test_native_private_wind_replay_preserves_located_after_failure() {
	source := '(define (work v)
 (dynamic-wind
  (lambda () (vector-set! v 0 (+ (vector-ref v 0) 1)))
  (lambda () (vector-set! v 0 (+ (vector-ref v 0) 2)) 42)
  (lambda () (vector-set! v 0 (+ (vector-ref v 0) 4)) (vector-ref v 9))))'
	mut plain := new_with_options(Options{max_steps: 0, max_frames: 0})!
	plain.eval(source)!
	plain_v := plain.eval('(vector 0)')!
	mut expected := ''
	plain.call(plain.lookup('work')!, [plain_v]) or { expected = err.msg(); unspecified() }
	assert expected.contains('index') && write(plain_v)! == '#(7)'
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval(source)!
	v := vm.eval('(vector 0)')!
	vm.with_native_execution(fn [expected, v] (mut vm VM) !Value {
		mut actual := ''
		vm.call(vm.lookup('work')!, [v]) or { actual = err.msg(); unspecified() }
		assert actual == expected && write(v)! == '#(7)'
		return unspecified()
	})!
}

fn test_native_private_wind_before_body_after_captures_replay_after_gc() {
	for stage in 0 .. 3 {
		mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
		vm.eval('(define saved #f) (define events 0)
 (define (checkpoint) (call/cc (lambda (k) (set! saved k) 0)))
 (define (work stage) (dynamic-wind
 (lambda () (set! events (+ events 1)) (if (= stage 0) (checkpoint) 0))
 (lambda () (set! events (+ events 2)) (if (= stage 1) (checkpoint) 0) 42)
 (lambda () (set! events (+ events 4)) (if (= stage 2) (checkpoint) 0))))')!
		vm.with_native_execution(fn [stage] (mut vm VM) !Value {
			assert vm.call(vm.lookup('work')!, [integer(stage)])!.whole() == 42
			assert vm.lookup('events')!.whole() == 7
			return unspecified()
		})!
		gc_collect()
		assert vm.call(vm.lookup('saved')!, [integer(20)])!.whole() == 42
		first_expected := if stage == 0 { 13 } else if stage == 1 { 12 } else { 7 }
		assert vm.lookup('events')!.whole() == first_expected
		gc_collect()
		assert vm.call(vm.lookup('saved')!, [integer(30)])!.whole() == 42
		second_expected := if stage == 0 { 19 } else if stage == 1 { 17 } else { 7 }
		assert vm.lookup('events')!.whole() == second_expected
	}
}

fn test_native_private_wind_step_and_frame_controls_keep_vm_entry() {
	for options in [Options{max_steps: 50, max_frames: 0}, Options{max_steps: 0, max_frames: 1}] {
		mut vm := new_with_options(options)!
		vm.eval('(define (helper x) (+ x 1))
 (define (work n) (let loop ((i n)) (if (= i 0) 42 (begin
 (dynamic-wind (lambda () (+ 2 (helper i))) (lambda () (+ i 1)) (lambda () (+ i 2)))
 (loop (- i 1))))))')!
		vm.with_native_execution(fn (mut vm VM) !Value {
			_ := vm.call(vm.lookup('work')!, [integer(100)]) or {
				assert err.msg().contains('budget') || err.msg().contains('limit')
				hits, _ := vm.native_execution_stats()
				assert hits == 0
				return unspecified()
			}
			return error('expected controlled dynamic-wind limit')
		})!
	}
}

fn test_native_private_wind_borrowed_allocator_never_becomes_plan_owner() {
	mut owner := arena.new()
	owner.push()
	defer { owner.pop(); owner.free() }
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work n) (dynamic-wind (lambda () (set! n (+ n 1)))
 (lambda () (set! n (+ n 2)) n) (lambda () (set! n (+ n 4)))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [integer(5)])!.whole() == 8
		before, _ := vm.native_execution_stats()
		mut borrowed := arena.new()
		borrowed.push()
		assert vm.call(vm.lookup('work')!, [integer(5)])!.whole() == 8
		borrowed.pop()
		borrowed.free()
		after, _ := vm.native_execution_stats()
		assert before == after
		assert vm.call(vm.lookup('work')!, [integer(5)])!.whole() == 8
		return unspecified()
	})!
}

fn test_native_private_wind_journal_overflow_replays_all_stages_once() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work v) (dynamic-wind
 (lambda () (vector-set! v 0 (+ (vector-ref v 0) 1)))
 (lambda () (let loop ((i 1)) (if (< i (vector-length v))
  (begin (vector-set! v i (+ (vector-ref v i) 1)) (loop (+ i 1))))))
 (lambda () (vector-set! v 0 (+ (vector-ref v 0) 10)))))
 (define (check v) (and (= (vector-ref v 0) 11)
  (let loop ((i 1)) (if (= i (vector-length v)) #t
   (and (= (vector-ref v i) 1) (loop (+ i 1)))))))')!
	v := vm.eval('(make-vector 1026 0)')!
	vm.with_native_execution(fn [v] (mut vm VM) !Value {
		vm.call(vm.lookup('work')!, [v])!
		return unspecified()
	})!
	assert vm.call(vm.lookup('check')!, [v])!.is_true()
}

fn test_native_private_wind_callback_width_boundary_keeps_vm_results() {
	for count in [62, 63] {
		mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
		mut source := strings.new_builder(2048)
		source.write_string('(define (work n) (dynamic-wind (lambda () ')
		for i in 0 .. count { source.write_string('(define x${i} n) ') }
		source.write_string('0) (lambda () n) (lambda () #f)))')
		vm.eval(source.str())!
		vm.with_native_execution(fn [count] (mut vm VM) !Value {
			assert vm.call(vm.lookup('work')!, [integer(42)])!.whole() == 42
			// The unchanged baseline checks semantics. The separate admission
			// probes require support, making this candidate-only boundary check
			// mandatory once the exact wind bridge is recognized.
			if native_control_operator(vm.lookup('dynamic-wind')!.procedure_pointer()) < 0 {
				scope := unsafe { &NativeScope(vm.native_execution_scope) }
				root := vm.lookup('work')!.procedure_pointer().function
				assert scope.plans.any(voidptr(it.root) == voidptr(root) && !it.disabled) == (count == 62)
			}
			return unspecified()
		})!
	}
}

fn test_native_private_wind_foreign_bridge_rebinding_cannot_bypass_owner_check() {
	mut other := new_with_options(Options{max_steps: 0, max_frames: 0})!
	foreign := other.lookup('dynamic-wind')!
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define (work v) (dynamic-wind (lambda () (vector-set! v 0 1))
 (lambda () 42) (lambda () (vector-set! v 0 11))))')!
	v := vm.eval('(vector 0)')!
	vm.with_native_execution(fn [foreign, v] (mut vm VM) !Value {
		assert vm.call(vm.lookup('work')!, [v])!.whole() == 42
		vm.replace_global(vm.global_index('dynamic-wind')!, foreign)
		_ := vm.call(vm.lookup('work')!, [v]) or {
			assert err.msg().contains('another VM')
			assert write(v)! == '#(11)'
			return unspecified()
		}
		return error('expected foreign bridge owner rejection')
	})!
}
