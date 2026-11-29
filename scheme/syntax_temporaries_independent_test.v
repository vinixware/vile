module scheme

import arena

// Independent source55 semantic/lifetime oracles. Authored, not run here.
fn review_temporaries_vm() &VM {
	return new_with_options(Options{ max_steps: 1000000, max_frames: 32, max_expansions: 128 }) or { panic(err.msg()) }
}

fn review_temporaries_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_independent_temporary_roundtrip_anchor_preserves_bound_and_free_identity() {
	mut vm := review_temporaries_vm()
	assert review_temporaries_text(mut vm, "
 (let* ((names (generate-temporaries '(one two)))
        (a (car names)) (b (cadr names))
        (a-copy (datum->syntax a (syntax->datum a)))
        (b-copy (datum->syntax b (syntax->datum b))))
  (list (bound-identifier=? a a-copy) (free-identifier=? a a-copy)
        (bound-identifier=? b b-copy) (free-identifier=? b b-copy)
        (bound-identifier=? a-copy b-copy) (free-identifier=? a-copy b-copy)
        (free-identifier=? a-copy (syntax t))))") == '(#t #t #t #t #f #f #f)'
}

fn test_independent_temporary_anchor_generated_lambda_parameters_remain_distinct() {
	mut vm := review_temporaries_vm()
	assert review_temporaries_text(mut vm, "
 (define-syntax two-temporaries
  (lambda (stx)
   (let* ((names (generate-temporaries '(one two)))
          (a (car names)) (b (cadr names))
          (a-ref (datum->syntax a 't)) (b-ref (datum->syntax b 't)))
    (list (list (syntax lambda) (list a b)
            (list (syntax list) a-ref b-ref)) 11 22))))
 (let ((t 99)) (two-temporaries))") == '(11 22)'
}

fn test_independent_temporary_anchor_after_binding_keeps_identity_and_location_through_macros() {
	mut vm := review_temporaries_vm()
	assert review_temporaries_text(mut vm, "
 (define-syntax temp-ref
  (lambda (stx)
   (syntax-case stx ()
    ((_ anchor) (datum->syntax (syntax anchor) 't)))))
 (define-syntax same-temp?
  (lambda (stx)
   (syntax-case stx ()
    ((_ anchor)
     (free-identifier=? (syntax anchor) (datum->syntax (syntax anchor) 't))))))
 (define-syntax bind-temp
  (lambda (stx)
   (let ((name (car (generate-temporaries '(one)))))
    (list (syntax let) (list (list name 42))
     (list (syntax list) (list (syntax same-temp?) name)
           (list (syntax temp-ref) name))))))
 (let ((t 99)) (bind-temp))") == '(#t 42)'
}

fn test_independent_temporary_count_ignores_cyclic_elements_but_rejects_mixed_cyclic_spines() {
	mut vm := review_temporaries_vm()
	assert review_temporaries_text(mut vm, "
 (let ((cycle (cons 1 '())))
  (set-cdr! cycle cycle)
  (length (generate-temporaries (list cycle (datum->syntax (syntax anchor) cycle)))))") == '2'
	wrapped_cycle := vm.eval('(datum->syntax (syntax anchor) (quote #1=(x y . #1#)))') or { panic(err.msg()) }
	mixed_cycle := cons(integer(123), cons(boolean(false), wrapped_cycle))
	if _ := syntax_native_temporaries(mut vm, [mixed_cycle]) {
		assert false
	} else {
		assert err.msg().contains('finite proper list'), err.msg()
	}
	wrapped_bad := vm.eval('(syntax (x . 42))') or { panic(err.msg()) }
	if _ := syntax_native_temporaries(mut vm, [cons(nil_value(), wrapped_bad)]) {
		assert false
	} else {
		assert err.msg().contains('proper list'), err.msg()
	}
	assert vm.active.len == 0
	assert review_temporaries_text(mut vm, '(+ 20 22)') == '42'
}

fn test_independent_temporary_foreign_input_owner_is_ignored_and_output_owner_is_local() {
	mut producer := review_temporaries_vm()
	mut consumer := review_temporaries_vm()
	foreign := producer.eval('(syntax (a b c))') or { panic(err.msg()) }
	output := syntax_native_temporaries(mut consumer, [cons(procedure_value(&Procedure{ owner: producer.owner }), foreign)]) or { panic(err.msg()) }
	assert output.list_length() or { panic(err.msg()) } == 4
	mut cursor := output
	for _ in 0 .. 4 {
		item := cursor.pair_pointer().car
		object := syntax_object_ref(item) or { panic(err.msg()) }
		assert voidptr(object.data.owner) == voidptr(consumer.owner)
		assert voidptr(object.data.owner) != voidptr(producer.owner)
		cursor = cursor.pair_pointer().cdr
	}
}

fn test_independent_temporary_anchored_copy_outlives_input_and_conversion_scratch() {
	mut vm := review_temporaries_vm()
	mut input_storage := arena.new(chunk_size: 4096)
	input_storage.push()
	input := cons(integer(1), cons(integer(2), nil_value()))
	args := [input]
	input_storage.pop()
	mut output_storage := arena.new(chunk_size: 1048576)
	output_storage.push()
	output := syntax_native_temporaries(mut vm, args) or { panic(err.msg()) }
	a := output.pair_pointer().car
	b := output.pair_pointer().cdr.pair_pointer().car
	a_copy := datum_to_syntax(a, text_value(.symbol, 't')) or { panic(err.msg()) }
	b_copy := datum_to_syntax(b, text_value(.symbol, 't')) or { panic(err.msg()) }
	output_storage.pop()
	input_storage.free()
	gc_collect()
	assert bound_syntax_identifier_equal(a, a_copy) or { panic(err.msg()) }
	assert free_syntax_identifier_equal(a, a_copy) or { panic(err.msg()) }
	assert free_syntax_identifier_equal(b, b_copy) or { panic(err.msg()) }
	assert !(free_syntax_identifier_equal(a_copy, b_copy) or { panic(err.msg()) })
	for item in [a, b, a_copy, b_copy] {
		object := syntax_object_ref(item) or { panic(err.msg()) }
		info := syntax_identifier_info(item) or { panic(err.msg()) }
		assert output_storage.owns(object.data)
		assert output_storage.owns(info.wrap)
		assert output_storage.owns(info.binding.name.str)
	}
	output_storage.free()
}
