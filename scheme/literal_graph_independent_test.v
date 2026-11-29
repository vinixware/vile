module scheme

// Independent semantic coverage for literal-graph consumers. Authored by the
// read-only audit; deliberately not compiled or run in that audit window.
fn independent_literal_cycle_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_distinct_literal_pair_cycles_compare_by_unfolded_structure() {
	mut vm := new()
	for source, expected in {
		"(equal? '#1=(1 . #1#) '#2=(1 . #2#))":     '#t'
		"(equal? '#1=(1 . #1#) '#2=(1 1 . #2#))":   '#t'
		"(equal? '#1=(#1#) '#2=(#2#))":             '#t'
		"(equal? '#1=(1 2 . #1#) '#2=(1 3 . #2#))": '#f'
		"(equal? '#1=(1 . #1#) '(1 1))":            '#f'
		"(equal? '(#1=(a b) #1#) '((a b) (a b)))":  '#t'
	} {
		assert independent_literal_cycle_text(mut vm, source) == expected, source
	}
}

fn test_literal_graph_equality_handles_vectors_and_mixed_mutability_symmetrically() {
	mut vm := new()
	vm.eval("(define literal-p '#1=(1 . #1#))
	 (define mutable-p (list 1 1)) (set-cdr! (cdr mutable-p) mutable-p)
	 (define literal-v '#2=#(#2#))
	 (define mutable-v (vector #f)) (vector-set! mutable-v 0 mutable-v)") or { panic(err) }
	for source, expected in {
		'(equal? literal-p mutable-p)':       '#t'
		'(equal? mutable-p literal-p)':       '#t'
		'(equal? literal-v mutable-v)':       '#t'
		'(equal? mutable-v literal-v)':       '#t'
		"(equal? '#1=#(#1#) '#2=#(#2#))":     '#t'
		"(equal? '#1=(#(#1#)) '#2=(#(#2#)))": '#t'
		"(equal? '#1=#(1 #1#) '#2=#(2 #2#))": '#f'
		"(equal? '#1=#(#1#) '#2=#(#2# #2#))": '#f'
	} {
		assert independent_literal_cycle_text(mut vm, source) == expected, source
	}
}

fn test_literal_circular_membership_preserves_early_matches_and_rejects_missing_keys() {
	mut vm := new()
	vm.eval("(define cycle '#1=(a b . #1#))
	 (define associations '#2=((a . 1) (b . 2) . #2#))") or { panic(err) }
	for search in ['memq', 'memv', 'member'] {
		assert independent_literal_cycle_text(mut vm, "(eq? (${search} 'a cycle) cycle)") == '#t'
		assert independent_literal_cycle_text(mut vm, "(eq? (${search} 'b cycle) (cdr cycle))") == '#t'
		if _ := vm.eval("(${search} 'missing cycle)") {
			assert false, search
		} else {
			assert err.msg().contains('circular list'), err.msg()
		}
		assert vm.active.len == 0
		assert independent_literal_cycle_text(mut vm, '(+ 20 22)') == '42'
	}
	for search in ['assq', 'assv', 'assoc'] {
		assert independent_literal_cycle_text(mut vm, "(eq? (${search} 'a associations) (car associations))") == '#t'
		assert independent_literal_cycle_text(mut vm, "(eq? (${search} 'b associations) (cadr associations))") == '#t'
		if _ := vm.eval("(${search} 'missing associations)") {
			assert false, search
		} else {
			assert err.msg().contains('circular list'), err.msg()
		}
		assert vm.active.len == 0
		assert independent_literal_cycle_text(mut vm, '(+ 20 22)') == '42'
	}
	// An object cycle in a car does not make the search spine circular.
	assert independent_literal_cycle_text(mut vm, "(memq 'missing '#1=(#1#))") == '#f'
}

fn test_member_and_assoc_compare_distinct_cyclic_literal_elements() {
	mut vm := new()
	assert independent_literal_cycle_text(mut vm,
		"(define needle '#1=(1 . #1#)) (define haystack (list '#2=(1 1 . #2#)))
		 (eq? (member needle haystack) haystack)") == '#t'
	assert independent_literal_cycle_text(mut vm, '(remove needle haystack)') == '()'
	assert independent_literal_cycle_text(mut vm, '(length haystack)') == '1'
	assert independent_literal_cycle_text(mut vm,
		"(define entry (cons '#3=#(#3#) 42))
		 (eq? (assoc '#4=#(#4#) (list entry)) entry)") == '#t'
}

fn test_equal_hashtable_keys_accept_distinct_coinductively_equal_literal_graphs() {
	mut vm := new()
	assert independent_literal_cycle_text(mut vm,
		"(define one '#1=(1 . #1#)) (define two '#2=(1 1 . #2#))
		 (define table (make-hashtable equal-hash equal?))
		 (hashtable-set! table one 42)
		 (list (= (equal-hash one) (equal-hash two))
		       (hashtable-ref table two #f))") == '(#t 42)'
	assert independent_literal_cycle_text(mut vm,
		"(hashtable-set! table '#3=#(#3#) 7)
		 (hashtable-ref table '#4=#(#4#) #f)") == '7'
}
