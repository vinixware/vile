module scheme

import arena

fn test_rule_mismatches_reset_capture_coordinates_before_later_rules() {
	mut vm := new()
	vm.eval('(define-syntax route (syntax-rules (stop)
		((_ ((x ...) stop) y) (quote (wrong x ... y)))
		((_ ((x ...) tail) y) (quote #((#1=#(x y tail) #1#) ...)))))') or { panic(err) }
	for _ in 0 .. 3 {
		for row in ['(route ((1 2) other) 7)', '(route (() other) 9)', '(route ((3) other) 8)'] {
			value := vm.eval(row) or { panic(err) }
			for cell in value.vector_pointer().items {
				one := cell.pair_pointer().car
				two := cell.pair_pointer().cdr.pair_pointer().car
				assert eqv(one, two)
				assert one.vector_pointer().items[2].symbol_name() or { panic(err) } == 'other'
			}
		}
		assert write(vm.eval('(route ((1 2) stop) 7)') or { panic(err) }) or { panic(err) } == '(wrong 1 2 7)'
		gc_collect()
		assert vm.eval('(let ((v (route ((1 2) other) 7)))
			(and (= (vector-length v) 2)
			 (= (vector-ref (car (vector-ref v 0)) 0) 1)
			 (= (vector-ref (car (vector-ref v 1)) 0) 2)
			 (not (eq? (car (vector-ref v 0)) (car (vector-ref v 1))))))') or { panic(err) }.is_true()
	}
}

fn test_capture_cleanup_keeps_results_after_template_error_and_empty_rule_failure() {
	mut vm := new()
	vm.eval('(define-syntax none (syntax-rules ()))
		(define-syntax zipped (syntax-rules ()
		 ((_ (x ...) (y ...)) (quote #((#1=#(x y) #1#) ...)))))
		(define-syntax identity (syntax-rules () ((_ x) x)))
		(define saved (identity (lambda () "retained λ😀")))') or { panic(err) }
	for _ in 0 .. 3 {
		for source in ['(none 1)', '(zipped (1 2) (3))'] {
			if _ := vm.eval(source) {
				assert false
			} else {
				assert err.msg().contains('no matching') || err.msg().contains('lengths do not match'), err.msg()
			}
		}
		gc_collect()
		assert (vm.eval_alt('saved()') or { panic(err) }).text() == 'retained λ😀'
		assert vm.eval('(let ((v (zipped (1 2) (3 4))))
			(and (= (vector-length v) 2)
			 (eq? (car (vector-ref v 0)) (car (cdr (vector-ref v 0))))))') or { panic(err) }.is_true()
		assert vm.eval('(= (vector-length (zipped () ())) 0)') or { panic(err) }.is_true()
	}
}

fn test_capture_reuse_respects_vm_owner_across_borrowed_arena_calls() {
	mut owner := arena.new()
	owner.push()
	mut vm := new()
	vm.eval('(define-syntax keep (syntax-rules (stop)
		 ((_ x ... stop) #f) ((_ x ...) (quote #(#1=#(x ...) #1#)))))') or { panic(err) }
	owner.pop()
	mut temporary := arena.new()
	temporary.push()
	assert vm.eval('(let ((v (keep 7 8)))
		(eq? (vector-ref v 0) (vector-ref v 1)))') or { panic(err) }.is_true()
	temporary.pop()
	temporary.free()
	owner.push()
	assert vm.eval('(let ((v (keep 9)))
		(and (eq? (vector-ref v 0) (vector-ref v 1))
		 (= (vector-ref (vector-ref v 0) 0) 9)))') or { panic(err) }.is_true()
	owner.pop()
	owner.free()
}
