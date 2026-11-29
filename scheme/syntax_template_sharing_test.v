module scheme

import arena

fn test_syntax_rules_preserves_shared_vectors_pairs_and_list_suffixes() {
	mut vm := new()
	assert vm.eval('(define-syntax shared (syntax-rules ()
	 ((_ x) (quote #(#1=#(x) #1# #2=(a . #3=(b c)) #3# #2#)))))
	 (define v (shared 7))
	 (and (eq? (vector-ref v 0) (vector-ref v 1))
	      (eq? (cdr (vector-ref v 2)) (vector-ref v 3))
	      (eq? (vector-ref v 2) (vector-ref v 4)))')!.is_true()
}

fn test_syntax_rules_shared_template_graph_keeps_only_its_distinct_vectors() {
	mut vm := new()
	mut body := '1'
	for label in 1 .. 13 { body = '#(#${label}=${body} #${label}#)' }
	assert vm.eval('(define-syntax graph (syntax-rules () ((_) (quote ${body}))))
	 (define seen (make-eq-hashtable))
	 (define (visit v)
	  (if (and (vector? v) (not (hashtable-contains? seen v)))
	   (begin (hashtable-set! seen v #t)
	    (+ 1 (visit (vector-ref v 0)) (visit (vector-ref v 1)))) 0))
	 (visit (graph))')!.whole() == 12
}

fn test_ordinary_syntax_rules_templates_have_no_sharing_sidecar() {
	mut vm := new()
	vm.eval('(define-syntax plain (syntax-rules () ((_ x) (list x (quote a)))))')!
	transformer := vm.syntax.entries['plain'].transformer
	assert isnil(transformer.rules[0].template.sharing)
	assert write(vm.eval('(plain 7)')!)! == '(7 a)'
}

fn test_shared_capture_dependent_templates_keep_each_repetition_coordinate_distinct() {
	mut vm := new()
	v := vm.eval('(define-syntax rows (syntax-rules ()
	 ((_ x ...) (quote #((#1=#(x) #1#) ...))))) (rows 1 2)')!
	rows := v.vector_pointer().items
	first := rows[0].pair_pointer()
	second := rows[1].pair_pointer()
	assert eqv(first.car, first.cdr.pair_pointer().car)
	assert eqv(second.car, second.cdr.pair_pointer().car)
	assert !eqv(first.car, second.car)
	assert first.car.vector_pointer().items[0].whole() == 1
	assert second.car.vector_pointer().items[0].whole() == 2
}

fn test_shared_nested_templates_keep_full_coordinates_and_reuse_constant_compounds() {
	mut vm := new()
	v := vm.eval('(define-syntax rows (syntax-rules ()
	 ((_ ((x ...) ...)) (quote #(#((#1=#(x) #1# #2=#(constant) #2#) ...) ...)))))
	 (rows ((1 2) (3)))')!
	mut previous := unspecified()
	mut constant := unspecified()
	mut expected := 1
	for row in v.vector_pointer().items {
		for cell in row.vector_pointer().items {
			items := proper_list_values(cell)!
			assert eqv(items[0], items[1])
			assert eqv(items[2], items[3])
			assert !eqv(items[0], previous)
			assert items[0].vector_pointer().items[0].whole() == expected
			if constant.tag != .unspecified { assert eqv(constant, items[2]) }
			previous = items[0]
			constant = items[2]
			expected++
		}
	}
	assert expected == 4
}

fn test_shared_list_suffixes_survive_zero_width_repetition_and_invocation_isolation() {
	mut vm := new()
	vm.eval('(define-syntax tails (syntax-rules ()
	 ((_ x ...) (quote #(#1=(x ... . #2=(tail)) #2# #1#)))))')!
	for input in ['(tails)', '(tails 1 2)'] {
		v := vm.eval(input)!.vector_pointer().items
		assert eqv(v[0], v[2])
		mut tail := v[0]
		if input != '(tails)' { tail = tail.pair_pointer().cdr.pair_pointer().cdr }
		assert eqv(tail, v[1])
	}
	first := vm.eval('(tails 1)')!
	second := vm.eval('(tails 1)')!
	assert !eqv(first, second)
	assert !eqv(first.vector_pointer().items[0], second.vector_pointer().items[0])
}

fn test_shared_syntax_case_templates_preserve_capture_dependent_pairs_vectors_and_suffixes() {
	mut vm := new()
	assert vm.eval('(define-syntax shared-case (lambda (stx)
	 (syntax-case stx () ((_ x)
	  (syntax (quote #(#1=#(x) #1# #2=(a . #3=(x)) #3# #2#)))))))
	 (define v (shared-case 7))
	 (and (eq? (vector-ref v 0) (vector-ref v 1))
	      (eq? (cdr (vector-ref v 2)) (vector-ref v 3))
	      (eq? (vector-ref v 2) (vector-ref v 4)))')!.is_true()
}

fn test_shared_syntax_case_templates_separate_repetition_coordinates() {
	mut vm := new()
	v := vm.eval('(define-syntax case-rows (lambda (stx)
	 (syntax-case stx () ((_ x ...) (syntax (quote #((#1=#(x) #1#) ...)))))))
	 (case-rows 1 2)')!.vector_pointer().items
	assert eqv(v[0].pair_pointer().car, v[0].pair_pointer().cdr.pair_pointer().car)
	assert eqv(v[1].pair_pointer().car, v[1].pair_pointer().cdr.pair_pointer().car)
	assert !eqv(v[0].pair_pointer().car, v[1].pair_pointer().car)
}

fn test_shared_template_escape_regions_keep_their_own_rendering_contexts() {
	mut vm := new()
	v := vm.eval('(define-syntax escaped (syntax-rules ()
	 ((_ x) (quote #((... #(#1=#(x) #1#)) #(#1# #1#))))))
	 (escaped 7)')!.vector_pointer().items
	for region in v {
		children := region.vector_pointer().items
		assert eqv(children[0], children[1])
		assert children[0].vector_pointer().items[0].whole() == 7
	}
}

fn test_shared_template_mismatch_releases_one_invocation_before_vm_reuse() {
	mut vm := new()
	vm.eval('(define-syntax zipped (syntax-rules ()
	 ((_ (x ...) (y ...)) (quote #((#1=#(x y) #1#) ...)))))')!
	if _ := vm.eval('(zipped (1 2) (3))') {
		panic('inconsistent repetition accepted')
	} else {
		assert err.msg().contains('lengths do not match'), err.msg()
	}
	gc_collect()
	v := vm.eval('(zipped (1 2) (3 4))')!.vector_pointer().items
	for cell in v {
		assert eqv(cell.pair_pointer().car, cell.pair_pointer().cdr.pair_pointer().car)
	}
}

fn test_shared_template_compiled_results_outlive_expansion_scratch_and_collection() {
	mut vm := new()
	vm.eval('(define-syntax keep (syntax-rules () ((_ x) (quote #(#1=#(x) #1#)))))
	 (define retained (keep 73))')!
	gc_collect()
	assert vm.eval('(and (eq? (vector-ref retained 0) (vector-ref retained 1))
	 (= (vector-ref (vector-ref retained 0) 0) 73))')!.is_true()
}

fn test_shared_template_metadata_stays_in_its_owner_across_borrowed_arena_calls() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	vm.eval('(define-syntax keep (syntax-rules () ((_ x) (quote #(#1=#(x) #1#)))))')!
	owner.pop()
	mut temporary := arena.new()
	temporary.push()
	assert vm.eval('(let ((v (keep 7))) (eq? (vector-ref v 0) (vector-ref v 1)))')!.is_true()
	temporary.pop()
	temporary.free()
	owner.push()
	assert vm.eval('(let ((v (keep 8))) (eq? (vector-ref v 0) (vector-ref v 1)))')!.is_true()
	owner.pop()
	owner.free()
}
