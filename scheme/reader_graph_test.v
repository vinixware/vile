module scheme

import arena
import reader

fn graph_result_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_eval_quoted_pair_cycles_preserves_shared_identity_and_literal_protection() {
	mut vm := new()
	assert graph_result_text(mut vm, "(define p (cons 'leaf '())) (set-cdr! p p)
  (define shared (cons p p))
  (define out (eval (list 'quote shared) (interaction-environment)))
  (list (eq? (car out) (cdr out)) (eq? (cdr (car out)) (car out)) (eq? out shared))") == '(#t #t #f)'
	if _ := vm.eval("(set-car! (car out) 'changed)") {
		assert false
	}
	assert graph_result_text(mut vm, '(car (car out))') == 'leaf'
	assert vm.active.len == 0
}

fn test_eval_self_car_vector_and_mutual_pair_vector_graphs() {
	mut vm := new()
	assert graph_result_text(mut vm, "(define p (cons #f '())) (set-car! p p)
  (define q (eval (list 'quote p) (interaction-environment))) (eq? q (car q))") == '#t'
	assert graph_result_text(mut vm, '(define v (vector #f)) (vector-set! v 0 v)
  (define w (eval v (interaction-environment))) (eq? w (vector-ref w 0))') == '#t'
	assert graph_result_text(mut vm, "(define a (cons #f '())) (define b (vector a)) (set-car! a b)
  (define c (eval (list 'quote a) (interaction-environment))) (eq? c (vector-ref (car c) 0))") == '#t'
	if _ := vm.eval('(vector-set! w 0 #f)') {
		assert false
	}
	assert vm.active.len == 0
}

fn test_macro_can_capture_a_cyclic_datum_and_quote_it_without_reparsing() {
	mut vm := new()
	assert graph_result_text(mut vm, "(define-syntax literal (syntax-rules () ((_ value) (quote value))))
  (define p (cons 42 '())) (set-cdr! p p)
  (define result (eval (list 'literal p) (interaction-environment)))
  (list (car result) (eq? result (cdr result)))") == '(42 #t)'
}

fn test_executable_cycles_and_cyclic_macro_repetition_fail_without_poisoning_vm() {
	mut vm := new()
	vm.eval("(define p (cons 1 '())) (set-cdr! p p)
  (define op (cons 0 '(1))) (set-car! op op)
  (define-syntax repeated (syntax-rules () ((_ value ...) (list value ...))))") or { panic(err.msg()) }
	for source in ['(eval p (interaction-environment))', '(eval op (interaction-environment))',
		"(eval (cons 'repeated p) (interaction-environment))"] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('circular syntax'), err.msg()
		}
		assert vm.active.len == 0
		assert graph_result_text(mut vm, '(+ 20 22)') == '42'
	}
}

fn test_immutable_graph_printing_terminates_and_simple_print_rejects_cycles() {
	mut vm := new()
	value := vm.eval("(define p (cons 'leaf '())) (set-cdr! p p)
  (eval (list 'quote p) (interaction-environment))") or { panic(err.msg()) }
	assert sizeof(Value) == 16
	assert sizeof(Pair) == 32
	assert write(value) or { panic(err.msg()) } == '#0=(leaf . #0#)'
	assert write_shared(value) or { panic(err.msg()) } == '#0=(leaf . #0#)'
	if _ := write_simple(value) {
		assert false
	} else {
		assert err.msg().contains('circular')
	}
}

fn graph_region_export(region &arena.Arena) string {
	region.push()
	defer { region.pop() }
	mut vm := new()
	value := vm.eval('(define p (cons #f \'())) (define v (vector p "kept" #u8(1 2)))
  (set-car! p v) (eval (list \'quote p) (interaction-environment))') or { panic(err.msg()) }
	assert region.owns(value.pointer())
	vector := value.pair_pointer().car
	assert region.owns(vector.pointer())
	assert region.owns(vector.vector_pointer().items.data)
	assert value.pointer() == vector.vector_pointer().items[0].pointer()
	gc_collect()
	return write_shared(value) or { panic(err.msg()) }
}

fn test_graph_jobs_free_scratch_without_retaining_it_in_exported_arena_values() {
	mut region := arena.new(chunk_size: 1024 * 1024)
	mut capacity := 0
	mut exported := ''
	for index in 0 .. 6 {
		borrowed := graph_region_export(&region)
		if index > 0 { unsafe { exported.free() } }
		exported = borrowed.clone()
		if index > 0 {
			assert region.capacity() == capacity
		}
		capacity = region.capacity()
		region.reset()
		assert exported == r'#0=(#(#0# "kept" #u8(1 2)))', exported
	}
	region.free()
	assert exported == r'#0=(#(#0# "kept" #u8(1 2)))'
	unsafe { exported.free() }
}

fn test_prepared_cached_graph_literals_allocate_no_adapter_or_scratch() {
	mut region := arena.new()
	region.push()
	mut vm := new()
	doc := reader.read_all('#1=(1 . #1#)') or { panic(err.msg()) }
	mut code := vm.new_code(doc, vm.next_context(), unsafe { nil }, '')
	value := code.datum(doc.forms[0]) or { panic(err.msg()) }
	before := region.used()
	for _ in 0 .. 1000 {
		cached := code.datum(doc.forms[0]) or { panic(err.msg()) }
		assert cached.pointer() == value.pointer()
	}
	assert region.used() == before
	region.pop()
	region.free()
}
