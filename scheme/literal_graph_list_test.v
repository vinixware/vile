module scheme

import arena

fn test_immutable_cyclic_cdr_chains_are_detected_without_changing_literal_protection() {
	mut vm := new()
	for source in ["'#1=(1 . #1#)", "'(0 . #1=(1 2 3 . #1#))"] {
		value := vm.eval(source) or { panic(err) }
		assert value.read_only && value.datum_graph
		mut region := arena.new()
		region.push()
		before := region.used()
		if _ := value.list_length() {
			assert false
		} else {
			assert err.msg().contains('circular list')
		}
		assert region.used() - before <= 128 // Only bounded error metadata, no traversal storage.
		region.pop()
		region.free()
		if _ := value.list_items() {
			assert false
		} else {
			assert err.msg().contains('circular list')
		}
	}
}

fn test_literal_graph_list_predicates_apply_and_conversions_fail_cleanly() {
	mut vm := new()
	vm.eval("(define cycle '#1=(1 2 . #1#))") or { panic(err) }
	assert !(vm.eval('(list? cycle)') or { panic(err) }).is_true()
	for source in ['(length cycle)', '(apply + cycle)', '(list->vector cycle)', '(reverse cycle)',
		'(list-copy cycle)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('circular list'), err.msg()
		}
		assert vm.active.len == 0
		assert vm.eval('(+ 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	}
}

fn test_finite_iteration_bounds_immutable_cycles_and_all_circular_inputs_are_rejected() {
	mut vm := new()
	for source, expected in {
		"(map + '#1=(1 . #1#) '(10 20 30))":                                                                  '(11 21 31)'
		"(map + '(10 20) '#1=(1 2 3 . #1#))":                                                                 '(11 22)'
		"(define total 0) (for-each (lambda (a b) (set! total (+ total a b))) '#1=(1 . #1#) '(10 20)) total": '32'
	} {
		assert write(vm.eval(source) or { panic(err) }) or { panic(err) } == expected
	}
	for source in ["(map + '#1=(1 . #1#))", "(for-each + '#1=(1 . #1#))"] {
		if _ := vm.eval(source) {
			assert false
		} else {
			assert err.msg().contains('finite list'), err.msg()
		}
	}
}

fn test_cycles_in_cars_do_not_make_a_finite_literal_spine_improper() {
	mut vm := new()
	for source, expected in {
		"(length '#1=(#1#))":       '1'
		"(list? '#1=(#1#))":        '#t'
		"(length '(#1=(x y) #1#))": '2'
		"(length '(1 2 3))":        '3'
		"(list? '(1 2 . 3))":       '#f'
	} {
		assert write(vm.eval(source) or { panic(err) }) or { panic(err) } == expected
	}
	cycle := vm.eval("'#1=(1 . #1#)") or { panic(err) }
	if _ := vm.call(vm.lookup('set-car!') or { panic(err) }, [cycle, integer(2)]) {
		assert false
	} else {
		assert err.msg().contains('literal') || err.msg().contains('immutable')
	}
}
