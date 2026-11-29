module scheme

import arena

fn temporary_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err) }
}

fn test_generate_temporaries_accepts_raw_wrapped_and_mixed_list_spines() {
	mut vm := new()
	assert temporary_text(mut vm, "(list (length (generate-temporaries '()))
  (length (generate-temporaries (list 1 'anything + #f)))
  (length (generate-temporaries (syntax (a b c)))))") == '(0 4 3)'
	wrapped := vm.eval('(syntax (a b c))') or { panic(err) }
	mixed := cons(integer(99), wrapped)
	result := syntax_native_temporaries(mut vm, [mixed]) or { panic(err) }
	assert result.list_length() or { panic(err) } == 4
	assert temporary_text(mut vm, "(for-all identifier? (generate-temporaries '(a b c)))") == '#t'
}

fn test_generate_temporaries_identifiers_are_unique_across_calls_and_source_identifiers() {
	mut vm := new()
	first := syntax_native_temporaries(mut vm, [cons(nil_value(), nil_value())]) or { panic(err) }
	gc_collect()
	second := syntax_native_temporaries(mut vm, [cons(nil_value(), cons(nil_value(), nil_value()))]) or { panic(err) }
	a := first.pair_pointer().car
	b := second.pair_pointer().car
	c := second.pair_pointer().cdr.pair_pointer().car
	source := vm.eval('(syntax t)') or { panic(err) }
	for pair in [[a, b], [a, c], [b, c], [a, source], [b, source]] {
		assert !(bound_syntax_identifier_equal(pair[0], pair[1]) or { panic(err) })
		assert !(free_syntax_identifier_equal(pair[0], pair[1]) or { panic(err) })
	}
	mut other := new()
	foreign := syntax_native_temporaries(mut other, [cons(nil_value(), nil_value())]) or { panic(err) }
	assert !(bound_syntax_identifier_equal(a, foreign.pair_pointer().car) or { panic(err) })
	assert !(free_syntax_identifier_equal(a, foreign.pair_pointer().car) or { panic(err) })
}

fn test_generate_temporaries_supports_hygienic_parallel_bindings_in_real_transformers() {
	mut vm := new()
	assert temporary_text(mut vm, "
 (define-syntax parallel
  (lambda (stx)
   (syntax-case stx ()
    ((_ ((name init) ...) body ...)
     (syntax-case (generate-temporaries (syntax (name ...))) ()
      ((tmp ...) (syntax (let ((tmp init) ...) (let ((name tmp) ...) body ...)))))))))
 (define steps '())
 (let ((t 999) (x 10))
  (parallel ((x (begin (set! steps (cons 1 steps)) (+ x 1)))
             (y (begin (set! steps (cons 2 steps)) x)))
   (list x y t (reverse steps))))") == '(11 10 999 (1 2))'
	assert temporary_text(mut vm, '(parallel () 42)') == '42'
}

fn test_generate_temporaries_validates_arity_shape_cycles_and_recovers() {
	for source in ['(generate-temporaries)', '(generate-temporaries (list) (list))',
		'(generate-temporaries 42)', '(generate-temporaries (syntax x))',
		"(generate-temporaries '(1 . 2))", '(generate-temporaries (syntax (1 . 2)))',
		"(generate-temporaries '#1=(1 . #1#))", '(generate-temporaries (syntax #1=(1 . #1#)))'] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, source
		}
		assert vm.active.len == 0
		assert temporary_text(mut vm, '(+ 20 22)') == '42'
	}
}

fn test_generate_temporaries_share_pristine_r7rs_library_exports_and_vile_frontend() {
	mut vm := new()
	assert temporary_text(mut vm, '(import (prefix (vile syntax-case) v:) (prefix (rnrs syntax-case) r:))
  (eq? v:generate-temporaries r:generate-temporaries)') == '#t'
	assert (vm.eval_alt('length(v:generate-temporaries(syntax((a, b))))') or { panic(err) }).as_integer() or { panic(err) } == 2
}

fn test_generate_temporaries_spine_count_is_allocation_free() {
	mut vm := new()
	wrapped := vm.eval('(syntax (a b c d))') or { panic(err) }
	mut raw := nil_value()
	for _ in 0 .. 10000 { raw = cons(integer(1), raw) }
	mixed := cons(boolean(true), wrapped)
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	before := region.used()
	for _ in 0 .. 10 {
		assert syntax_spine_length(raw) or { panic(err) } == 10000
		assert syntax_spine_length(wrapped) or { panic(err) } == 4
		assert syntax_spine_length(mixed) or { panic(err) } == 5
	}
	assert region.used() == before
	region.pop()
	region.free()
}

fn test_generate_temporaries_results_own_exact_shared_tables_and_outlive_input_storage() {
	mut vm := new()
	mut input_storage := arena.new(chunk_size: 1048576)
	input_storage.push()
	mut input := nil_value()
	for _ in 0 .. 2000 { input = cons(integer(123), input) }
	args := [input]
	input_storage.pop()
	mut output_storage := arena.new(chunk_size: 1048576)
	output_storage.push()
	output := syntax_native_temporaries(mut vm, args) or { panic(err) }
	output_storage.pop()
	input_storage.free()
	gc_collect()
	first := syntax_object_ref(output.pair_pointer().car) or { panic(err) }
	assert output_storage.owns(first.data) && output_storage.owns(first.data.tree)
	assert first.data.tree.nodes.len == 2000 && first.data.tree.nodes.cap == 2000
	assert first.data.tree.identifiers.len == 2000 && first.data.tree.identifiers.cap == 2000
	assert first.data.context.globals.len == 0 && isnil(first.data.context.lexical)
	assert first.data.context.temporaries.identifiers.data == first.data.tree.identifiers.data
	mut cursor := output
	for _ in 0 .. 2000 {
		item := syntax_object_ref(cursor.pair_pointer().car) or { panic(err) }
		assert voidptr(item.data) == voidptr(first.data)
		info := syntax_identifier_info(cursor.pair_pointer().car) or { panic(err) }
		assert output_storage.owns(info.wrap)
		cursor = cursor.pair_pointer().cdr
	}
	assert cursor.tag == .nil
	output_storage.free()
}

fn test_generate_temporaries_exact_context_lookup_retains_no_scratch_or_name_copies() {
	mut vm := new()
	result := syntax_native_temporaries(mut vm, [cons(nil_value(), nil_value())]) or { panic(err) }
	item := result.pair_pointer().car
	object := syntax_object_ref(item) or { panic(err) }
	info := syntax_identifier_info(item) or { panic(err) }
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	before := region.used()
	for _ in 0 .. 1000 {
		binding := object.data.context.binding_with_marks('t', info.wrap)
		assert same_syntax_binding(binding, info.binding)
		assert binding.name.str == info.binding.name.str
	}
	assert region.used() == before
	region.pop()
	region.free()
}
