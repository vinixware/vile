module scheme

import reader

fn optimized_text(source string) string {
	mut vm := new_with_options(Options{ max_steps: 10000000 }) or { panic(err) }
	return write(vm.eval(source) or { panic(err) }) or { panic(err) }
}

fn test_tail_activation_reuse_preserves_escaped_iteration_bindings() {
	for source, expected in {
		"(define saved '()) (define (loop n) (if (= n 0) (list ((car saved)) ((car (cdr saved))) ((car (cdr (cdr saved))))) (begin (set! saved (cons (lambda () n) saved)) (loop (- n 1))))) (loop 3)": '(1 2 3)'
		'(define saved #f) (define (loop n) (if (= n 0) (saved) (begin (if (= n 2) (set! saved (lambda () n))) (loop (- n 1))))) (loop 100)':                                                           '2'
		'(define (a n x) (if (= n 0) x (b (- n 1) (+ x 1)))) (define (b left total) (if (= left 0) total (a (- left 1) (+ total 1)))) (a 10000 0)':                                                     '10000'
		'(define saved #f) (define (f x) (define (g) x) (set! saved g) (h (+ x 1))) (define (h y) (+ y (saved))) (f 20)':                                                                               '41'
	} {
		assert optimized_text(source) == expected, source
	}
}

fn test_returned_closures_and_pending_callers_survive_activation_caching() {
	for source, expected in {
		'(define (g n) (lambda () n)) (define (f n) (let ((a (g n)) (b (g (+ n 1)))) (list (a) (b) n))) (f 20)': '(20 21 20)'
		'(define (f x) (if (= x 0) 1 (+ x (f (- x 1)) x))) (f 100)':                                             '10101'
		'(define (f a . xs) (if (= a 0) xs (apply f (- a 1) (list a)))) (f 100 999)':                            '(1)'
		'(define (f x) (define y (+ x 1)) (if (= x 0) y (f (- x 1)))) (f 100)':                                  '1'
	} {
		assert optimized_text(source) == expected, source
	}
}

fn test_activation_reuse_is_exclusive_and_internal_slots_are_reset() {
	mut vm := new()
	vm.eval('(define (f x) (define y 42) (+ x y))') or { panic(err) }
	proc := vm.lookup('f') or { panic(err) }.procedure_pointer()
	original := &Environment{ slots: [integer(1), integer(99)] }
	mut machine := Machine{ env: original }
	mut reused := machine.activation(proc, true)
	assert voidptr(reused) == voidptr(original)
	assert reused.slots[1].tag == .uninitialized
	reused.escaped = true
	fresh := machine.activation(proc, true)
	assert voidptr(fresh) != voidptr(original)
	machine.spares[fresh.slots.len] = fresh
	machine.cached = 1
	available := machine.activation(proc, false)
	assert voidptr(available) == voidptr(fresh)
	assert isnil(machine.spares[fresh.slots.len])
	assert machine.cached == 0
}

fn test_cached_global_indices_survive_growth_rebinding_and_initial_misses() {
	mut vm := new()
	vm.eval('(define x 41) (define (f) (+ x 1)) (define (later) late-value)') or { panic(err) }
	function := vm.lookup('f') or { panic(err) }
	assert vm.call(function, []) or { panic(err) }.as_integer() or { panic(err) } == 42
	for i in 0 .. 1000 { vm.define('extra${i}', integer(i64(i))) or { panic(err) } }
	vm.define('x', integer(99)) or { panic(err) }
	gc_collect()
	assert vm.call(function, []) or { panic(err) }.as_integer() or { panic(err) } == 100
	vm.eval('(set! x 20)') or { panic(err) }
	assert vm.call(function, []) or { panic(err) }.as_integer() or { panic(err) } == 21
	if _ := vm.eval('(later)') {
		assert false
	}
	vm.define('late-value', integer(42)) or { panic(err) }
	assert vm.eval('(later)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert optimized_text('(define (replace) (set! + *) 2) (list (+ 1 (replace)) (+ 2 3))') == '(3 6)'
}

fn test_binary_integer_dispatch_preserves_types_arity_and_exactness() {
	for source, expected in {
		'(+ 20 22)':                                '42'
		'(- 20 22)':                                '-2'
		'(* -6 7)':                                 '-42'
		'(/ 5 2)':                                  '5/2'
		'(= 42 42)':                                '#t'
		'(< 1 2)':                                  '#t'
		'(> 2 1)':                                  '#t'
		'(<= 2 2)':                                 '#t'
		'(>= 2 2)':                                 '#t'
		'(+ 1/2 1/3)':                              '5/6'
		'(+ 1 2 3)':                                '6'
		'(+ 1.5 2)':                                '3.5'
		'(let ((plus +)) (set! + *) (plus 20 22))': '42'
	} {
		assert optimized_text(source) == expected, source
	}
	for source in ['(+ #f 2)', '(/ 1 0)', '(< 1)', '(cons 1)'] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
	}
}

fn test_activation_cache_is_bounded_acyclic_and_contains_no_old_values() {
	source := '(define (f n) (if (= n 0) 42 (+ 0 (f (- n 1))))) (f 100)'
	code := &Code{ doc: reader.read_all(source) or { panic(err) } }
	function := compile_program(code, code.doc.forms)
	mut vm := new()
	mut machine := Machine{ function: function }
	assert machine.run(mut vm) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert machine.cached == 32
	mut seen := map[voidptr]bool{}
	for slot_count, head in machine.spares {
		mut cursor := EnvironmentRef{ value: head }
		for !isnil(cursor.value) {
			address := voidptr(cursor.value)
			assert address !in seen
			seen[address] = true
			assert !cursor.value.escaped
			assert cursor.value.slots.len == slot_count
			for value in cursor.value.slots {
				assert value.tag == .unspecified
			}
			cursor = EnvironmentRef{ value: cursor.value.parent }
		}
	}
	assert seen.len == machine.cached
}
