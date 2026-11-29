module scheme

import arena
import reader

struct FusionObservation {
	text string
	steps int
	error string
}

fn test_primitive_branch_fusion_preserves_results_and_virtual_steps() {
	for source, expected in {
		'(if (< 1 2) 42 0)': '42'
		'(if (< 2 1) 0 42)': '42'
		'(let ((x 20)) (if (= x 20) (+ x 22) 0))': '42'
		'(if (vector-ref #(#f) 0) 1 42)': '42'
		'(if (vector-ref #(0) 0) 42 1)': '42'
		'(if (quotient 10 3) 42 1)': '42'
		'(define n 0)(if (< 1 0) (set! n 100) (set! n 42)) n': '42'
		'(let loop ((n 30)(a 0)) (if (= n 0) a (loop (- n 1) (+ a n))))': '465'
	} {
		fast := fusion_observe(source, false)!
		original := fusion_observe(source, true)!
		assert fast.error == '' && fast.text == expected, source
		assert fast.text == original.text && fast.steps == original.steps, source
	}
}

fn test_primitive_branch_fusion_keeps_each_budget_boundary_and_error_origin() {
	for source in ['(if (< 1 2) 42 0)', '(if (< 2 1) 0 42)',
		'(define(f a)(if (< a 2) 42 0))(list(f 1)(f 3))',
		'(if (vector-ref #(#f) 0) 1 42)', '(if (vector-ref #(0) 0) 42 1)',
		'(let((a 1))(if (< a x) 1 2)(define x 2))', '(if (< #f 2) 1 2)',
		'(if (vector-ref #(1) 1) 1 2)', '(if (quotient 1 0) 1 2)'] {
		for limit in 0 .. 56 {
			fast := fusion_observe_limit(source, false, limit)!
			original := fusion_observe_limit(source, true, limit)!
			assert fast.text == original.text && fast.error == original.error, '${source}/${limit}'
			assert fast.steps == original.steps, '${source}/${limit}'
		}
	}
}

fn test_primitive_branch_fusion_observes_mutable_values_and_live_bindings() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define v(vector #f))(define old-ref vector-ref)
 (define(test)(if (vector-ref v 0) 1 2))')!
	assert vm.eval('(test)')!.whole() == 2
	vm.eval('(vector-set! v 0 0)')!
	assert vm.eval('(test)')!.whole() == 1
	vm.eval('(set! vector-ref(lambda(v i)#f))')!
	assert vm.eval('(test)')!.whole() == 2
	assert vm.eval('(if (old-ref v 0) 1 2)')!.whole() == 1
}

// The bounded owner disables optimized primitive reads. Observe its machine
// directly so result, located error and virtual charge counts remain comparable.
fn read_observe_bounded(source string, limit int) !FusionObservation {
 mut bounded := new_bounded(Options{}, arena.ChunkLimits{max_live_bytes: 32 * 1024 * 1024})!
 defer { bounded.close() or { panic(err) } }
 observed := bounded.run(fn [source, limit] (mut vm VM) !Value {
  vm.options = Options{...vm.options, max_steps: limit, max_frames: 0}
  context := vm.next_context()
  function := vm.new_source_program(reader.read_all(source)!, context, unsafe { nil }, '', false)!
  mut machine := Machine{function: function, context: context, logical_context: context}
  entry := vm.enter_program(mut machine)!
  defer { vm.leave_entry(entry) }
  mut message := ''
  value := machine.run(mut vm) or { message = err.msg(); unspecified() }
  return vector([integer(machine.steps), string_value(message), string_value(if message == '' { write(value)! } else { '' })])
 })!
 items := observed.vector_pointer().items
 return FusionObservation{steps: int(items[0].whole()), error: items[1].as_string()!, text: items[2].as_string()!}
}

fn test_read_primitive_entry_matches_individual_instructions() {
	for source in [
		"(list (car '(20 22)) (cdr '(20 22)) (null? '()) (pair? '(1)) (not #f))",
		"(list (boolean? #t) (string? \"λ\") (symbol? 'a) (char? #\\λ) (vector? #(1)) (bytevector? #u8(1)))",
		'(list (string-length "aλ😀") (vector-length #(1 2)) (bytevector-length #u8(1 2 3)) (char->integer #\\λ))',
		'(list (string-ref "aλ😀" 0) (string-ref "aλ😀" 2) (string-ref "aλ😀" 1) (bytevector-u8-ref #u8(0 255) 1))',
		"(define(f get x)(get x))(list(f car '(42)) (f cdr '(1 2)) (f string-length \"ab\"))",
		'(define(f get x i)(get x i))(list(f string-ref "λ😀" 1)(f bytevector-u8-ref #u8(42) 0))',
		'(list(car(cons(if #f #t) 1))(cdr(cons 1(if #f #t))))',
	] {
		fast := fusion_observe(source, false)!
		plain := read_observe_bounded(source, 0)!
		assert fast.error == '' && fast.text == plain.text, source
		assert fast.steps == plain.steps, source
	}
}

fn test_read_primitive_entry_keeps_errors_and_each_step_boundary() {
	for source in ['(string-ref "λ" 1)', '(string-ref "λ" -1)', '(string-ref "λ" 4294967296)',
		'(string-ref "λ" 0.0)', '(string-ref #f 0)', '(string-ref "λ")',
		'(bytevector-u8-ref #u8(1) 4294967296)', '(bytevector-u8-ref #u8(1) -1)',
		'(bytevector-u8-ref #u8(1) 0.0)', '(bytevector-u8-ref #f 0)', '(bytevector-u8-ref #u8(1))',
		'(car 1)', '(cdr 1)', '(char->integer 1)', '(vector-length #f)',
		'(string-length #f)', '(bytevector-length #f)', '(not)', '(null? 1 2)',
		'(define(f n)(car x)(define x n))(f 1)',
		'(define(f n)(string-ref "aλ😀" n))(list(f 2)(f 0)(f 1))',
		"(define(f x)(car x))(list 10(f '(42)) 20)"] {
		for limit in 0 .. 48 {
			fast := fusion_observe_limit(source, false, limit)!
			plain := read_observe_bounded(source, limit)!
			assert fast.text == plain.text && fast.error == plain.error, '${source}/${limit}'
			assert fast.steps == plain.steps, '${source}/${limit}'
		}
	}
}

fn test_read_primitive_entry_observes_mutation_aliases_and_rebinding() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define s(string-copy "aλ😀"))(define b(bytevector 1 2))(define p(cons s b))
 (define old-car car)(define old-ref string-ref)(define(f i)(string-ref s i))')!
	assert vm.eval('(f 2)')!.as_character()! == `😀`
	vm.eval('(string-set! s 0 #\\😀)(string-set! s 1 #\\x)(bytevector-u8-set! b 0 255)')!
	assert write(vm.eval('(list(f 0)(f 1)(f 2)(bytevector-u8-ref(cdr p)0))')!)! == '(#\\😀 #\\x #\\😀 255)'
	vm.eval('(set! string-ref(lambda(s i)42))(set! car(lambda(p)99))')!
	assert vm.eval('(f 1)')!.whole() == 42
	assert vm.eval('(car p)')!.whole() == 99
	assert vm.eval('(old-car p)')!.pointer() == vm.lookup('s')!.pointer()
	assert vm.eval('(old-ref s 1)')!.as_character()! == `x`
	gc_collect()
	assert vm.eval('(old-car p)')!.pointer() == vm.lookup('s')!.pointer()
}

fn test_read_primitive_entry_preserves_foreign_owners_and_shared_frontend() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval_alt('work := fn(s,i) { char->integer(string-ref(s,i)) }')!
	assert vm.call(vm.lookup('work')!,[string_value('aλ'),integer(1)])!.whole() == 955
	mut other := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.define('foreign',other.lookup('car')!)!
	mut message := ''
	vm.eval("(foreign '(42))") or { message = err.msg(); unspecified() }
	assert message.contains('another VM')
}

// SingleMachineStep executes the original instruction sequence and cannot
// enter fusion. Compare both its result and its exact virtual step count.
fn fusion_observe(source string, single bool) !FusionObservation {
	return fusion_observe_limit(source, single, 0)
}

fn fusion_observe_limit(source string, single bool, limit int) !FusionObservation {
	return fusion_observe_controls(source, single, limit, 0)
}

fn fusion_observe_controls(source string, single bool, limit int, frames int) !FusionObservation {
	mut vm := new_with_options(Options{max_steps: limit, max_frames: frames})!
	context := vm.next_context()
	function := vm.new_source_program(reader.read_all(source)!, context, unsafe { nil }, '', false)!
	original := function.instructions.clone()
	mut machine := Machine{function: function, context: context, logical_context: context}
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
	return FusionObservation{text: if message == '' { write(value)! } else { '' }, steps: machine.steps, error: message}
}

fn test_cached_closure_entry_matches_original_calls_and_virtual_steps() {
	for source in [
		'(define(f n)n)(list (f 1)(f 2)(f 3))',
		'(define(f)42)(list(f)(f)(f))',
		'(define(f n a)(if (= n 0) a (f (- n 1) (+ a n))))(f 30 0)',
		'(define(a n)(if (= n 0) 42 (b (- n 1) 7)))(define(b n x)(a n))(a 20)',
		'(define(make n)(lambda(x)(+ x n)))(define a(make 10))(define b(make 100))(list(a 1)(b 2)(a 3))',
		'(define(f n)(+ n 1))(list 100 (f 41) 200 (f 0))',
		'(define(f a b c d e f g h)(list a b c d e f g h))(list(f 1 2 3 4 5 6 7 8)(f 8 7 6 5 4 3 2 1))',
		'(define(f n)(if (= n 0) 1 (+ (f (- n 1)) (f (- n 1)))))(f 5)',
		'(define(f n)(call-with-values(lambda()(values n 1))(lambda(a b)(+ a b))))(list(f 20)(f 30))',
		'((lambda args args) 1 2 3)',
	] {
		fast := fusion_observe(source,false)!
		plain := fusion_observe(source,true)!
		assert fast.error == '' && fast.text == plain.text, source
		assert fast.steps == plain.steps, source
	}
}

fn test_cached_closure_entry_preserves_step_and_frame_limit_errors() {
	for source in ['(define(f n)(+ n 1))(list(f 20)(f 21))',
		'(define(f n)(if (= n 0) 42 (+ 1 (f (- n 1)))))(f 4)',
		'(define(f a b)(+ a b))(f 1)',
		'(define(f n)(+ n x)(define x 1))(f 2)'] {
		for steps in [0,1,5,10,20,30,40,60,100] {
			for frames in [0,1,2,3] {
				fast := fusion_observe_controls(source,false,steps,frames)!
				plain := fusion_observe_controls(source,true,steps,frames)!
				assert fast.text == plain.text && fast.error == plain.error, '${source}/${steps}/${frames}'
				assert fast.steps == plain.steps, '${source}/${steps}/${frames}'
			}
		}
	}
}

fn test_cached_closure_entry_keeps_escaped_activations_and_gc_roots() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval('(define saved (list))(define(f n)(if (= n 0) 0
 (begin(set! saved(cons(lambda()n) saved))(f (- n 1)))))(f 8)')!
	gc_collect()
	assert write(vm.eval('(map (lambda(f)(f)) saved)')!)! == '(1 2 3 4 5 6 7 8)'
	vm.eval('(define(make v)(lambda(x)(vector v x)))(define a(make 10))(define b(make 100))')!
	for i in 0 .. 20 {
		value := vm.call(vm.lookup(if i % 2 == 0 { 'a' } else { 'b' })!,[integer(i)])!
		gc_collect()
		assert value.vector_pointer().items[0].whole() == if i % 2 == 0 { 10 } else { 100 }
		assert value.vector_pointer().items[1].whole() == i
	}
}

fn test_cached_closure_entry_reinitializes_internal_definition_slots() {
	for source in ['(define(f n)(define x (+ n 1))(if (= n 0) x (f (- n 1))))(f 10)',
		'(define(f n)(if (= n 1) x 0)(define x n)(if (= n 0) x (f (- n 1))))(f 3)'] {
		fast := fusion_observe(source,false)!
		plain := fusion_observe(source,true)!
		assert fast.text == plain.text && fast.error == plain.error
		assert fast.steps == plain.steps
	}
}

fn test_cached_closure_entry_handles_vile_calls_and_live_rebinding() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	vm.eval_alt('inc := fn(n) { n + 1 }\nwork := fn(n) { inc(n) + inc(n) }')!
	assert vm.call(vm.lookup('work')!,[integer(20)])!.whole() == 42
	vm.eval_alt('inc = fn(n) { n + 10 }')!
	assert vm.call(vm.lookup('work')!,[integer(20)])!.whole() == 60
}

fn test_primitive_fusion_matches_every_limited_instruction_boundary() {
	for source in ['(define(f a b)(+ a b))(list (f 20 22) (f 1 2))',
		'(define v (vector 42))(define(f i)(vector-ref v i))(f 0)',
		'(define(f n)(+ n x)(define x 1))(f 2)', '(quotient 10 0)'] {
		for limit in 1 .. 48 {
			fast := fusion_observe_limit(source, false, limit)!
			plain := fusion_observe_limit(source, true, limit)!
			assert fast.text == plain.text && fast.error == plain.error, '${source}, limit ${limit}'
			assert fast.steps == plain.steps, '${source}, limit ${limit}'
		}
	}
}

fn test_primitive_fusion_avoids_temporary_operand_stack_growth() {
	for limit in [0, 100] {
		mut vm := new_with_options(Options{max_steps: limit, max_frames: 0})!
		vm.eval('(define plus +)')!
		f := vm.eval('(lambda()(plus 20 22))')!
		assert vm.call(f,[])!.whole() == 42
		context := vm.next_context()
		mut machine := Machine{function: f.procedure_pointer().function, context: context, logical_context: context}
		entry := vm.enter_program(mut machine)!
		machine.stack = []Value{cap: 1}
		storage := machine.stack.data
		result := machine.run(mut vm)!
		vm.leave_entry(entry)
		assert result.whole() == 42
		assert machine.stack.cap == 1 && machine.stack.data == storage
	}
}

fn test_primitive_fusion_matches_original_instruction_results_and_steps() {
	for source in [
		'(+ 20 22)',
		'(define x 20)(define y 22)(+ x y)',
		'((lambda(a b)(+ a b)) 20 22)',
		'((lambda(a)(lambda(b)(+ a b))) 20)',
		'(let ((a 20)) ((lambda(b)(+ a b)) 22))',
		'(list 1 (+ 20 22) (* 6 7) (< 1 2) (= 1 2))',
		'(define(f n a)(if (= n 0) a (f (- n 1) (+ a n))))(f 30 0)',
		'(list (quotient -10 3) (remainder -10 3) (modulo 10 -3))',
		'(+ 9223372036854775807 1)',
		'(quotient -9223372036854775808 -1)',
		'(define v (vector 20 22))(list (vector-ref v 0) (vector-ref v 1))',
		'(let ((v (vector 42))) ((lambda(i)(vector-ref v i)) 0))',
	] {
		fast := fusion_observe(source, false)!
		plain := fusion_observe(source, true)!
		assert fast.error == '' && fast.text == plain.text, source
		assert fast.steps == plain.steps, '${source}: ${fast.steps} != ${plain.steps}'
	}
}

fn test_primitive_fusion_preserves_fallback_errors_and_source_locations() {
	for source in [
		'(define(f n)(+ n x)(define x 1))\n(f 2)',
		'(quotient 10 0)', '(remainder 10 0)', '(modulo 10 0)',
		'(vector-ref #(1) -1)', '(vector-ref #(1) 1)',
		'(vector-ref 1 0)', '(vector-ref #(1) 0.0)',
		'(+ 1 #f)', '(define other #f)(other 1 2)',
	] {
		fast := fusion_observe(source, false)!
		plain := fusion_observe(source, true)!
		assert fast.error != '' && fast.error == plain.error, source
		assert fast.steps == plain.steps, source
	}
}

fn test_primitive_fusion_observes_live_globals_and_saved_aliases() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define saved +)(define x 20)(define y 22)(define(f)(+ x y))')!
	assert vm.eval('(f)')!.whole() == 42
	vm.eval('(set! y 30)')!
	assert vm.eval('(f)')!.whole() == 50
	vm.eval('(set! + (lambda(a b)99))')!
	assert vm.eval('(f)')!.whole() == 99
	assert vm.eval('(saved x y)')!.whole() == 50
	assert vm.eval('(let ((saved (lambda(a b)77)))(saved x y))')!.whole() == 77
	vm.eval('(set! + saved)')!
	assert vm.eval('(f)')!.whole() == 50
}

fn test_primitive_fusion_preserves_vector_identity_values_and_tail_returns() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define original vector-ref)(define v (vector 0))(define(f i)(vector-ref v i))')!
	for value in [unspecified(), nil_value(), boolean(false), integer(42), real(1.5),
		string_value('kept λ'), cons(integer(1),nil_value()), vm.lookup('+')!] {
		vm.define('item',value)!
		vm.eval('(vector-set! v 0 item)')!
		gc_collect()
		actual := vm.eval('(list (f 0) (original v 0))')!.pair_pointer().car
		assert actual.tag == value.tag
		assert write(actual)! == write(value)!
		if value.tag in [.pair,.string,.procedure] { assert actual.pointer() == value.pointer() }
	}
	vm.eval('(set! vector-ref (lambda(v i)99))')!
	assert vm.eval('(f 0)')!.whole() == 99
	assert vm.eval('(original v 0)')!.pointer() == vm.lookup('+')!.pointer()
}

fn test_primitive_fusion_keeps_side_effect_order_and_continuation_reentry() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define count 0)(define saved #f)(define(tick n)(set! count (+ count 1)) n)')!
	assert vm.eval('(+ (tick 20) (tick 22))')!.whole() == 42
	assert vm.eval('count')!.whole() == 2
	assert vm.eval('(+ (call/cc (lambda(k)(set! saved k)20)) 22)')!.whole() == 42
	assert vm.call(vm.lookup('saved')!,[integer(30)])!.whole() == 52
	assert vm.eval('count')!.whole() == 2
}

fn test_primitive_fusion_uses_shared_vile_frontend_and_rejects_foreign_owners() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval_alt('work := fn(v,i) { vector-ref(v,i) + i }')!
	assert vm.call(vm.lookup('work')!,[vector([integer(41)]),integer(0)])!.whole() == 41
	mut other := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.define('foreign', other.lookup('+')!)!
	vm.eval('(define(f a b)(foreign a b))')!
	mut message := ''
	vm.eval('(f 20 22)') or { message = err.msg(); unspecified() }
	assert message.contains('another VM')
}

fn test_primitive_fusion_leaves_limited_and_bounded_execution_equivalent() {
	mut plain := new_with_options(Options{max_steps: 0, max_frames: 0})!
	mut bounded := new_bounded(Options{},arena.ChunkLimits{max_live_bytes: 32 * 1024 * 1024})!
	defer { bounded.close() or { panic(err) } }
	for source in ['(+ 20 22)', '(let((a 20))(+ a 22))',
		'(vector-ref #(42) 0)', '(quotient -10 3)', '(+ 9223372036854775807 1)',
		'(define(f n)(if (= n 0) 42 (f (- n 1))))(f 3)'] {
		for budget in 0 .. 40 {
			plain.options = Options{...plain.options,max_steps: budget}
			mut expected_error := ''
			expected := plain.eval(source) or { expected_error = err.msg(); unspecified() }
			mut actual_error := ''
			actual := bounded.run(fn [source,budget] (mut vm VM) !Value {
				vm.options = Options{...vm.options,max_steps: budget}
				return vm.eval(source)
			}) or { actual_error = err.msg(); unspecified() }
			assert actual_error == expected_error
			if expected_error == '' { assert write(actual)! == write(expected)! }
		}
	}
}
