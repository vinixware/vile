module scheme

import reader
import arena
import context

struct IntegerTailObservation {
	text string
	steps int
	error string
	effects string
}

// Execute unchanged bytecode one instruction at a time as an independent
// reference. In particular, do not infer step costs from the proposed plan.
fn integer_tail_observe(source string, single bool, limit int) !IntegerTailObservation {
	mut vm := new_with_options(Options{max_steps: limit, max_frames: 0})!
	invocation := vm.next_context()
	function := vm.new_source_program(reader.read_all(source)!, invocation, unsafe { nil }, '', false)!
	original := function.instructions.clone()
	mut machine := Machine{function: function, context: invocation, logical_context: invocation}
	entry := vm.enter_program(mut machine)!
	defer { vm.leave_entry(entry) }
	mut message := ''
	mut value := unspecified()
	if single {
		for !machine.finished {
			assert machine.steps < 100000
			ins := machine.function.instructions[machine.ip]
			machine.ip++
			machine.origin = ins.origin
			machine.charge(limit) or { message = machine.located(err).msg(); break }
			machine.execute(mut vm, ins) or { message = machine.located(err).msg(); break }
		}
		if message == '' { value = machine.stack[0] }
	} else {
		value = machine.run(mut vm) or { message = err.msg(); unspecified() }
	}
	assert function.instructions == original
	effect := vm.lookup('effects') or { unspecified() }
	return IntegerTailObservation{
		text: if message == '' { write(value)! } else { '' }
		steps: machine.steps
		error: message
		effects: write(effect)!
	}
}

fn integer_tail_compare(source string, expected string) ! {
	fast := integer_tail_observe(source, false, 0)!
	plain := integer_tail_observe(source, true, 0)!
	assert fast.error == '' && fast.text == expected, source
	assert fast == plain, source
}

fn test_integer_tail_loop_both_branches_and_parallel_updates() {
	for source, expected in {
		'(define (f n a)(if (= n 0) a (f (- n 1)(+ a n))))(f 10 0)': '55'
		'(define (f n a)(if (> n 0) (f (- n 1)(+ a n)) a))(f 10 0)': '55'
		'(define (f n a)(if (<= n 0) a (f (- n 1)(* a n))))(f 6 1)': '720'
		'(let loop ((n 10)(a 0))(if (= n 0) a (loop (- n 1)(+ a n))))': '55'
		'(define (f end)(let loop ((n 0)(a 0))(if (> n end) a (loop (+ n 1)(+ a n)))))(f 10)': '55'
		'(define bound 10)(define(f n a)(if (>= n bound) a (f (+ n 1)(+ a n))))(f 0 0)': '45'
		'(define(f a b)(if (> a 30) (list a b) (f (+ a b)(+ a 1))))(f 1 2)': '(41 26)'
		'(define same =)(define down -)(define combine +)(define(f n a)(if (same n 0) a (f (down n 1)(combine a n))))(f 10 0)': '55'
	} { integer_tail_compare(source, expected)! }
}

fn test_integer_tail_loop_exact_budget_boundaries_and_effect_prefixes() {
	for source in [
		'(define effects 0)(define(f n a)(if (= n 0)(begin(set! effects a)a)(f (- n 1)(+ a n))))(f 3 0)',
		'(define effects 0)(define(f n a)(if (> n 0)(f (- n 1)(+ a n))(begin(set! effects a)(car 1))))(f 3 0)',
		'(define effects 0)(let loop((n 3)(a 9223372036854775806))(if (= n 0)(begin(set! effects a)a)(loop (- n 1)(+ a n))))',
	] {
		for limit in 0 .. 180 {
			fast := integer_tail_observe(source, false, limit)!
			plain := integer_tail_observe(source, true, limit)!
			assert fast == plain, '${limit}: ${source}: ${fast} != ${plain}'
		}
	}
}

fn test_integer_tail_loop_promotes_each_arithmetic_overflow_edge() {
	for source, expected in {
		'(define(f n a)(if (= n 0) a (f (- n 1)(+ a n))))(f 2 9223372036854775806)': '9223372036854775809'
		'(define(f n a)(if (= n 0) a (f (- n 1)(- a n))))(f 2 -9223372036854775807)': '-9223372036854775810'
		'(define(f n a)(if (= n 0) a (f (- n 1)(* a n))))(f 2 9223372036854775807)': '18446744073709551614'
		'(define(f n a)(if (= n 0) a (f (- n 1)(* a -1))))(f 1 -9223372036854775808)': '9223372036854775808'
		'(define(f n a)(if (< n -9223372036854775808) a (f (- n 1)(+ a 1))))(f -9223372036854775808 0)': '1'
		'(define(f n a)(if (> n 9223372036854775807) a (f (+ n 1)(+ a n))))(f 9223372036854775807 0)': '9223372036854775807'
	} { integer_tail_compare(source, expected)! }
}

fn test_integer_tail_loop_live_operator_and_self_rebindings() {
	mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
	vm.eval('(define(f n a)(if (= n 0) a (f (- n 1)(+ a n))))(define original f)')!
	assert vm.eval('(f 10 0)')!.whole() == 55
	vm.eval('(define old-plus +)(set! +(lambda(a b) 7))')!
	assert vm.eval('(f 10 0)')!.whole() == 7
	vm.eval('(set! + old-plus)(set! f(lambda(n a)(vector n a)))')!
	assert write(vm.eval('(original 10 0)')!)! == '#(9 10)'
	vm.eval('(set! f original)(define old-eq =)(set! =(lambda(a b)#t))')!
	assert vm.eval('(f 10 0)')!.whole() == 0
	vm.eval('(set! = old-eq)(define old-minus -)(set! -(lambda(a b)0))')!
	assert vm.eval('(f 10 0)')!.whole() == 10
}

fn test_integer_tail_loop_same_code_different_capture_environment() {
	integer_tail_compare('(define (make n) (lambda (left sum) (if (= left 0) (+ sum n) (target (- left 1)(+ sum left)))))
 (define first(make 100))(define target(make 1000))(first 3 0)', '1006')!
}

fn test_integer_tail_loop_arbitrary_exit_and_continuation_replay() {
	integer_tail_compare('(define effects 0)(call/cc(lambda(out)(let loop((n 10)(a 0))
 (if (= n 0)(begin(set! effects a)(out(vector a)))(loop (- n 1)(+ a n))))))', '#(55)')!
	mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
	vm.eval('(define saved #f)(define result #f)(set! result (let((n(call/cc(lambda(k)(set! saved k)4))))
 (let loop((left n)(sum 0))(if (= left 0) sum (loop (- left 1)(+ sum left))))))')!
	assert vm.lookup('result')!.whole() == 10
	gc_collect()
	vm.eval('(saved 6)')!
	assert vm.lookup('result')!.whole() == 21
	vm.eval('(saved 2)')!
	assert vm.lookup('result')!.whole() == 3
}

fn test_integer_tail_loop_keeps_noninteger_errors_and_escaped_parameters() {
	for source in [
		'(define(f n a)(if (= n 0) a (f (- n 1)(+ a n))))(f 2 #f)',
		'(define(f n a)(if (= n 0) a (f (- n 1)(+ a n))))(f #f 0)',
		'(define(f n a)(if (= n 0) missing (f (- n 1)(+ a n))))(f 2 0)',
		'(let((f 0))(define(loop n a)(if (= n 0) a (f (- n 1)(+ a n))))(loop 2 0))',
	] {
		fast := integer_tail_observe(source, false, 0)!
		plain := integer_tail_observe(source, true, 0)!
		assert fast.error != '' && fast == plain, source
	}
	integer_tail_compare('(define saved (list))(define(f n a)(if (= n 0) (map (lambda(g)(g)) saved)
 (begin(set! saved(cons(lambda()a)saved))(f (- n 1)(+ a n)))))(f 4 0)', '(9 7 4 0)')!
}

fn test_integer_tail_loop_vile_frontend_and_wind_callbacks() {
	mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
	vm.eval_alt('work := fn(left,sum) { if left == 0 { sum } else { work(left - 1, sum + left) } }')!
	assert vm.call(vm.lookup('work')!, [integer(10),integer(0)])!.whole() == 55
	integer_tail_compare('(define effects 0)(dynamic-wind(lambda()(set! effects 1))
 (lambda()(let loop((n 10)(a 0))(if (= n 0)(vector a effects)(loop (- n 1)(+ a n)))))
 (lambda()(set! effects 2)))', '#(55 1)')!
}

fn test_integer_tail_loop_effectful_recurrences_and_extra_locals_use_original_protocol() {
	for source, expected in {
		'(define effects 0)(define(f n a)(if (= n 0) (list a effects) (begin(set! effects (+ effects 1))(f (- n 1)(+ a n)))))(f 5 0)': '(15 5)'
		'(define(f n a)(define next (- n 1))(if (= n 0) a (f next (+ a n))))(f 5 0)': '15'
		'(define(f n a extra)(if (= n 0) a (f (- n 1)(+ a n) extra)))(f 5 0 42)': '15'
		'(define(f n a . rest)(if (= n 0)(cons a rest)(f (- n 1)(+ a n) n)))(f 5 0 42)': '(15 1)'
		'(define(g n a)(if (= n 0) a (f (- n 1)(+ a n))))(define(f n a)(if (= n 0) a (g (- n 1)(+ a n))))(f 5 0)': '15'
	} { integer_tail_compare(source, expected)! }
}

fn test_integer_tail_loop_unresolved_names_and_foreign_primitive_owners_keep_errors() {
	for source in [
		'(define(f n a)(if (= n 0) a (missing (- n 1)(+ a n))))(f 3 0)',
		'(define(f n a)(if (= n 0) a (f (- n 1)(missing a n))))(f 3 0)',
		'(define(f n a)(if (= n 0) a (f (- n 1)(+ a missing))))(f 3 0)',
	] {
		for limit in [0,30,40,50,60,70,80,90,100] {
			fast := integer_tail_observe(source,false,limit)!
			plain := integer_tail_observe(source,true,limit)!
			assert fast.error != '' && fast == plain
		}
	}
	mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
	mut other := new_with_options(Options{max_steps:0,max_frames:0})!
	vm.eval('(define(f n a)(if (= n 0) a (f (- n 1)(+ a n))))')!
	assert vm.eval('(f 5 0)')!.whole() == 15
	vm.define('+',other.lookup('+')!)!
	mut message := ''
	vm.eval('(f 5 0)') or { message=err.msg(); unspecified() }
	assert message.contains('another VM')
}

fn integer_tail_controlled_work(mut vm VM) !Value { return vm.eval('(f 10 0)') }

fn test_integer_tail_loop_host_controls_remain_live_after_warm_call() {
	mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
	vm.eval('(define(f n a)(if (= n 0) a (f (- n 1)(+ a n))))')!
	assert vm.eval('(f 10 0)')!.whole() == 55
	mut background := context.background()
	assert vm.with_context(mut background,integer_tail_controlled_work)!.whole() == 55
	mut canceled, cancel := context.with_cancel(mut background)
	defer { cancel() }
	cancel()
	if _ := vm.with_context(mut canceled,integer_tail_controlled_work) {
		assert false
	} else { assert err is CancellationRequest }
	assert vm.eval('(f 10 0)')!.whole() == 55
}

fn test_integer_tail_loop_bounded_owner_keeps_allocation_and_step_protocol() {
	mut bounded := new_bounded(Options{max_steps:0,max_frames:0}, arena.ChunkLimits{max_live_bytes:32*1024*1024})!
	defer { bounded.close() or { panic(err) } }
	bounded.eval('(define(f n a)(if (= n 0) a (f (- n 1)(+ a n))))')!
	assert bounded.eval('(f 10 0)')!.whole() == 55
	bounded.run(fn (mut vm VM) !Value {
		vm.options = Options{max_steps:30,max_frames:0}
		mut message := ''
		vm.eval('(f 10 0)') or { message=err.msg(); unspecified() }
		assert message.contains('step limit')
		vm.options = Options{max_steps:0,max_frames:0}
		return unspecified()
	})!
	assert bounded.eval('(f 10 0)')!.whole() == 55
}

fn test_integer_tail_loop_hygienic_library_fallback_does_not_freeze_shadowed_bindings() {
	mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
	vm.eval('(define-library (tail guarded) (export sum) (import (scheme base))
 (begin (define(sum n a)(if (= n 0) a (sum (- n 1)(+ a n))))))
 (import (prefix (tail guarded) imported:))')!
	assert vm.eval('(imported:sum 10 0)')!.whole() == 55
	vm.eval('(set! +(lambda(a b)999))(set! =(lambda(a b)#t))')!
	gc_collect()
	assert vm.eval('(imported:sum 10 0)')!.whole() == 55
}

fn test_integer_tail_all_update_pairs_keep_polarities_parallel_results_and_budgets() {
	for source, expected in {
		'(define(f n a)(if (= n 5) a (f (+ n 1)(+ a n))))(f 1 2)': '12'
		'(define(f n a)(if (< n 5) (f (+ n 1)(+ a n)) a))(f 1 2)': '12'
		'(define(f n a)(if (= n 5) a (f (+ n 1)(- a n))))(f 1 2)': '-8'
		'(define(f n a)(if (< n 5) (f (+ n 1)(- a n)) a))(f 1 2)': '-8'
		'(define(f n a)(if (= n 5) a (f (+ n 1)(* a n))))(f 1 2)': '48'
		'(define(f n a)(if (< n 5) (f (+ n 1)(* a n)) a))(f 1 2)': '48'
		'(define(f n a)(if (= n 0) a (f (- n 1)(+ a n))))(f 4 2)': '12'
		'(define(f n a)(if (> n 0) (f (- n 1)(+ a n)) a))(f 4 2)': '12'
		'(define(f n a)(if (= n 0) a (f (- n 1)(- a n))))(f 4 2)': '-8'
		'(define(f n a)(if (> n 0) (f (- n 1)(- a n)) a))(f 4 2)': '-8'
		'(define(f n a)(if (= n 0) a (f (- n 1)(* a n))))(f 4 2)': '48'
		'(define(f n a)(if (> n 0) (f (- n 1)(* a n)) a))(f 4 2)': '48'
		'(define(f n a)(if (= n 16) a (f (* n 2)(+ a n))))(f 1 2)': '17'
		'(define(f n a)(if (< n 16) (f (* n 2)(+ a n)) a))(f 1 2)': '17'
		'(define(f n a)(if (= n 16) a (f (* n 2)(- a n))))(f 1 2)': '-13'
		'(define(f n a)(if (< n 16) (f (* n 2)(- a n)) a))(f 1 2)': '-13'
		'(define(f n a)(if (= n 16) a (f (* n 2)(* a n))))(f 1 2)': '128'
		'(define(f n a)(if (< n 16) (f (* n 2)(* a n)) a))(f 1 2)': '128'
	} { integer_tail_compare(source,expected)! }
	for source, expected in {
		'(define(f n a)(if (> n 9223372036854775807) a (f (* n 2)(+ a 1))))(f 4611686018427387904 0)': '1'
		'(define(f n a)(if (> n 9223372036854775807) a (f (* n 2)(+ a 1))))(f 2305843009213693952 0)': '2'
	} { integer_tail_compare(source,expected)! }
	for source in [
		'(define(f n a)(if (= n 5) a (f (+ n 1)(+ a n))))(f 1 2)',
		'(define(f n a)(if (= n 0) a (f (- n 1)(- a n))))(f 4 2)',
		'(define(f n a)(if (= n 16) a (f (* n 2)(* a n))))(f 1 2)',
	] {
		for limit in [19,38,77,99] {
			fast:=integer_tail_observe(source,false,limit)!
			plain:=integer_tail_observe(source,true,limit)!
			assert fast==plain, '${source}/${limit}'
		}
	}
}
