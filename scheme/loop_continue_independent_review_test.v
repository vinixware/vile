module scheme

import arena
import reader

fn continue_review_vm() &VM {
	return new_with_options(Options{ max_steps: 3000000, max_frames: 48 }) or { panic(err.msg()) }
}

fn continue_review_eval(mut vm VM, source string) string {
	result := vm.eval(source) or { panic('${source}: ${err.msg()}') }
	assert vm.active.len == 0
	return write(result) or { panic(err.msg()) }
}

fn test_continue_review_active_native_reentry_replays_private_scopes_and_parameter_exit() {
	mut vm := continue_review_vm()
	mut after := [0]
	vm.register('bounce', fn [mut after] (mut vm VM, _args []Value) !Value {
		vm.call(vm.lookup('saved')!, [integer(42)])!
		after[0]++
		return integer(-1)
	}) or { panic(err.msg()) }
	assert continue_review_eval(mut vm, '(define saved #f) (define total 0) (define got 0)
	 (define p (make-parameter 1))
	 (list 10 (do ((i 0 (+ i 1))) ((= i 3) total)
	   (let () (let () (parameterize ((p 20))
	     (let ((x (if (= i 1) (call/cc (lambda (k) (set! saved k) 0)) 1)))
	       (if (= x 0) (bounce))
	       (if (= i 1) (set! got (+ x (p))))
	       (set! total (+ total i)) (continue)))))
	   missing) 30 got (p))') == '(10 3 30 62 1)'
	assert after[0] == 0
	for n in 43 .. 46 {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(n)]) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == '(10 ${(n - 41) * 3} 30 ${n + 20} 1)'
		assert vm.active.len == 0
		assert after[0] == 0
		assert continue_review_eval(mut vm, '(p)') == '1'
	}
}

fn test_continue_review_closures_case_clauses_and_promises_escape_every_scope_ancestor() {
	for factory, consumer in {
		'(lambda () x)':           '(saved)'
		'(case-lambda (() x))':    '(saved)'
		'(delay x)':               '(force saved)'
		'(delay-force (delay x))': '(force saved)'
		'(delay (lambda () x))':   '((force saved))'
	} {
		mut vm := continue_review_vm()
		assert continue_review_eval(mut vm, '(define saved #f)
		 (define (overwrite x) (let () (define y x) y))
		 (define (f x) (let () (let () (set! saved ${factory}))) (overwrite 99))
		 (f 42) ${consumer}') == '42', factory
		gc_collect()
		assert continue_review_eval(mut vm, '(overwrite 123) ${consumer}') == '42', factory
	}
}

fn test_continue_review_escaped_mutators_and_delayed_reads_share_preserved_ancestor_locations() {
	mut vm := continue_review_vm()
	assert continue_review_eval(mut vm, '(define (make x)
	 (let () (define y x)
	   (let () (list (lambda (n) (set! y (+ y n)) y)
	                 (case-lambda (() y)) (delay y) (delay-force (delay y))))))
	 (define a (make 40)) (define b (make 100))
	 (list ((list-ref a 0) 2) ((list-ref a 1)) (force (list-ref a 2))
	       ((list-ref a 0) 3) ((list-ref a 1)) (force (list-ref a 2))
	       (force (list-ref a 3)) ((list-ref b 1)))') == '(42 42 42 45 45 42 45 100)'
	gc_collect()
	assert continue_review_eval(mut vm, '((list-ref a 0) 1) (list ((list-ref a 1)) ((list-ref b 1)))') == '(46 100)'
}

fn test_continue_review_tail_scope_cannot_overwrite_same_width_lexical_parent() {
	mut vm := continue_review_vm()
	assert continue_review_eval(mut vm, '(define (f x)
	 (let () (define y (+ x 1))
	   (let () (define z (+ y 1)) (list x y z))))
	 (list (f 20) (f 0) (f 99))') == '((20 21 22) (0 1 2) (99 100 101))'
	assert continue_review_eval(mut vm, '(define (g x)
	 (return (let () (define y (+ x 1)) (values x y))) missing)
	 (call-with-values (lambda () (g 20)) list)') == '(20 21)'
}

fn test_continue_review_recycled_private_scope_cache_is_acyclic_and_cleared() {
	source := '(do ((i 0 (+ i 1))) ((= i 100) 42)
	 (let () (define x i) (let () (define y x) (continue))))'
	code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) } }
	mut vm := continue_review_vm()
	mut machine := Machine{ function: compile_program(code, code.doc.forms) }
	assert machine.run(mut vm) or { panic(err.msg()) }.whole() == 42
	mut seen := map[voidptr]bool{}
	for width, head in machine.spares {
		mut cursor := EnvironmentRef{head}
		for !isnil(cursor.value) {
			address := voidptr(cursor.value)
			assert address !in seen
			seen[address] = true
			assert !cursor.value.escaped
			assert cursor.value.slots.len == width
			for value in cursor.value.slots {
				assert value.tag == .unspecified
			}
			cursor = EnvironmentRef{cursor.value.parent}
		}
	}
	assert seen.len == machine.cached && seen.len >= 2
}

fn test_continue_review_step_restart_discards_partial_arguments_and_preserves_escaped_old_iteration() {
	mut vm := continue_review_vm()
	assert continue_review_eval(mut vm, '(define old #f) (define passes 0) (define trace (list))
	 (define p (make-parameter 1))
	 (do ((i 0 (begin (set! trace (cons (list i j (p)) trace))
	                  (if (not old) (set! old (let () (delay (list i j))))) (+ i 1)))
	      (j 10 (begin (set! passes (+ passes 1))
	                   (if (= passes 1) (parameterize ((p 99)) (let () (continue)))) (+ j i))))
	     ((= i 2) (list j passes (reverse trace) (force old) (p))) #f)') == '(11 3 ((0 10 1) (0 10 1) (1 10 1)) (0 10) 1)'
	gc_collect()
	assert continue_review_eval(mut vm, '(force old)') == '(0 10)'
}

fn test_continue_review_scope_call_return_bridge_retains_seven_slot_parent_and_multiple_values() {
	mut vm := continue_review_vm()
	source := '(define saved #f)
	 (define (f x)
	   (let () (return (let ()
	     (define a 0) (define b 1) (define c 2) (define d 3)
	     (define e 4) (define f 5) (define g 6)
	     (call/cc (lambda (k) (set! saved k) (values x (+ x 1)))))) missing)
	   missing)
	 (list 10 (call-with-values (lambda () (f 42)) list) 30)'
	first := vm.eval(source) or { panic(err.msg()) }
	assert write(first) or { panic(err.msg()) } == '(10 (42 43) 30)'
	old := vm.lookup('saved') or { panic(err.msg()) }
	assert continue_review_eval(mut vm, '(call-with-values (lambda () (f 99)) list)') == '(99 100)'
	for i, arguments in [[]Value{}, [integer(7)], [integer(20), integer(22), integer(24)]] {
		gc_collect()
		result := vm.call(old, arguments) or { panic(err.msg()) }
		assert write(result) or { panic(err.msg()) } == ['(10 () 30)', '(10 (7) 30)',
			'(10 (20 22 24) 30)'][i]
		assert vm.active.len == 0
	}
	assert write(first) or { panic(err.msg()) } == '(10 (42 43) 30)'
	code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) } }
	program := compile_program(code, code.doc.forms)
	mut pending := [program]
	mut return_calls := 0
	mut scope_calls := 0
	for pending.len > 0 {
		function := pending.pop()
		for instruction in function.instructions {
			if instruction.op == .return_call { return_calls++ }
			if instruction.op == .scope_call { scope_calls++ }
		}
		for child in function.children { pending << child }
	}
	assert return_calls > 0 && scope_calls > 0
}

fn test_continue_review_scope_return_bridge_tail_recursion_stays_bounded() {
	mut vm := new_with_options(Options{ max_steps: 2000000, max_frames: 4 }) or { panic(err.msg()) }
	assert continue_review_eval(mut vm, '(define (sum n acc)
	 (let () (return (let () (if (= n 0) acc (sum (- n 1) (+ acc n))))) missing)
	 missing)
	 (list 10 (sum 10000 0) 30)') == '(10 50005000 30)'
}

fn test_continue_review_printed_for_effect_steps_survive_foreign_macro_capture_and_shadowing() {
	vile := 'for(i:=0,i<n,{steps=steps+1\ni=i+1}){if i == 1 {continue}\nseen=cons(i,seen)}'
	doc := reader.read_alt(vile) or { panic(err.msg()) }
	expanded := doc.arena.write(doc.forms[0]) or { panic(err.msg()) }
	mut vm := continue_review_vm()
	assert continue_review_eval(mut vm, '(define-library (audit printed-for)
	 (export run) (import (scheme base) (only (vile base) continue))
	 (begin (define-syntax run (syntax-rules () ((_ n steps seen) ${expanded})))))
	 (import (prefix (audit printed-for) api:))
	 (define steps 0) (define seen (list))
	 (let ((i 99) (continue +)) (api:run 3 steps seen)
	   (list steps (reverse seen) i))') == '(3 (0 2) 99)'
}

fn test_continue_review_empty_identifier_and_renamed_keyword_effects_preserve_packet_drops() {
	for alias in ['||', r'|\x0;next|', '|CoNtInUe|'] {
		mut vm := continue_review_vm()
		assert continue_review_eval(mut vm, '#!no-fold-case
		 (import (rename (only (vile base) continue) (continue ${alias})))
		 (do ((i 0 (+ i 1)) (() (values 20 22)) (() (values)))
		     ((= i 3) i) (let () (${alias})) missing)') == '3', alias
	}
	mut vm := continue_review_vm()
	assert continue_review_eval(mut vm, '(do ((|| 0 (+ || 1)) (() (values))) ((= || 3) ||)
	 (let () (let () (continue))) missing)') == '3'
}

fn test_continue_review_zero_slot_capture_and_landing_metadata_target_step_callee_load() {
	source := '(define i 0)
	 (do ((() (set! i (+ i 1)))) ((= i 3) i)
	   (let () (let () (let () (continue)))) missing)'
	mut vm := continue_review_vm()
	assert continue_review_eval(mut vm, source) == '3'
	code := &Code{ doc: reader.read_all(source) or { panic(err.msg()) } }
	program := compile_program(code, code.doc.forms)
	mut pending := [program]
	mut loops := 0
	mut deep := false
	for pending.len > 0 {
		function := pending.pop()
		last := function.instructions.last()
		if last.op == .ret && last.b > 0 {
			loops++
			assert function.params == 0 && function.slot_count == 0 && function.capture_depth > 0
			assert function.instructions[last.a].op == .local
			assert function.instructions[last.b].op == .drop
			assert function.instructions[last.b + 1].op == .jump
			assert function.instructions[last.b + 1].a == last.a
			assert function.instructions[last.b - 1].op == .tail_call
		}
		for instruction in function.instructions {
			if instruction.op == .loop_continue { deep = instruction.a > 1 }
			if instruction.op == .scope_function {
				assert function.children[instruction.a].params == 0
				assert !function.children[instruction.a].rest
			}
		}
		for child in function.children { pending << child }
	}
	assert loops == 1 && deep
}

fn test_continue_review_private_scope_calls_obey_frame_and_step_budgets() {
	mut framed := new_with_options(Options{ max_steps: 1000, max_frames: 1 }) or { panic(err.msg()) }
	if _ := framed.eval('(list 10 (let () (let () 42) 99) 30)') {
		assert false
	} else {
		assert err.msg().contains('continuation frame limit exceeded'), err.msg()
	}
	assert framed.active.len == 0
	assert continue_review_eval(mut framed, '(+ 20 22)') == '42'
	mut bounded := new_with_options(Options{ max_steps: 1000, max_frames: 5 }) or { panic(err.msg()) }
	if _ := bounded.eval('(do () (#f) (let () (let () (continue))) missing)') {
		assert false
	} else {
		assert err.msg().contains('evaluation step limit exceeded'), err.msg()
	}
	assert bounded.active.len == 0
	assert continue_review_eval(mut bounded, '(+ 20 22)') == '42'
	mut looping := new_with_options(Options{ max_steps: 2000000, max_frames: 5 }) or { panic(err.msg()) }
	assert continue_review_eval(mut looping, '(do ((i 0 (+ i 1))) ((= i 10000) 42)
	 (let () (let () (continue))) missing)') == '42'
}

fn test_continue_review_warmed_keyword_compilation_allocates_no_temporary_membership_array() {
	mut code := &Code{ doc: reader.read_all('continue') or { panic(err.msg()) } }
	wrapper := &Function{ code: code, slot_count: 1 }
	mut outer := &Scope{ function: wrapper, return_boundary: .loop }
	mut iteration := &Function{ code: code, instructions: []Instruction{cap: 2} }
	inner := &Scope{ function: iteration, parent: outer }
	mut builder := Builder{ code: code, function: iteration, scope: inner }
	id := code.doc.forms[0]
	builder.expression(id, false)
	assert iteration.instructions.len == 1 && iteration.instructions[0].op == .loop_continue
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	for _ in 0 .. 1001 {
		unsafe { iteration.instructions.len = 0 }
		builder.expression(id, false)
		assert iteration.instructions.len == 1 && iteration.instructions[0].op == .loop_continue
	}
	assert region.used() == before, 'continue keyword compilation allocated ${region.used() - before} bytes'
}
