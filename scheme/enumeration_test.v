module scheme

fn enumeration_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_enumeration_r6rs_examples_and_universe_canonical_order() {
	mut vm := new()
	assert enumeration_text(mut vm, "(let* ((e (make-enumeration '(red green blue red))) (i (enum-set-indexer e))) (list (i 'red) (i 'green) (i 'blue) (i 'yellow) (i 42) (enum-set->list e)))") == '(0 1 2 #f #f (red green blue))'
	assert enumeration_text(mut vm, "(define e (make-enumeration '(red green blue))) (define c (enum-set-constructor e)) (enum-set->list (c '(blue red red)))") == '(red blue)'
	assert enumeration_text(mut vm, "(list (enum-set-member? 'blue (c '(red blue))) (enum-set-member? 'green (c '(red blue))) (enum-set-subset? (c '(red blue)) e) (enum-set-subset? (c '(red blue)) (c '(blue red))) (enum-set-subset? (c '(red blue)) (c '(red))) (enum-set=? (c '(red blue)) (c '(blue red))))") == '(#t #f #t #t #f #t)'
	assert enumeration_text(mut vm, "(list (enum-set->list (enum-set-union (c '(blue)) (c '(red)))) (enum-set->list (enum-set-intersection (c '(red green)) (c '(red blue)))) (enum-set->list (enum-set-difference (c '(red green)) (c '(red blue)))) (enum-set->list (enum-set-complement (c '(red)))))") == '((red blue) (red) (green) (green blue))'
	assert enumeration_text(mut vm, "(enum-set->list (enum-set-projection (make-enumeration '(red green blue black)) (make-enumeration '(red black white))))") == '(red black)'
	assert enumeration_text(mut vm, "(enum-set->list (make-enumeration '()))") == '()'
	assert enumeration_text(mut vm, "(enum-set->list (enum-set-complement (make-enumeration '())))") == '()'
}

fn test_define_enumeration_global_and_local_syntax() {
	mut vm := new()
	assert enumeration_text(mut vm, '(define-enumeration color (black white purple maroon) color-set) (color black)') == 'black'
	assert enumeration_text(mut vm, '(enum-set->list (color-set))') == '()'
	assert enumeration_text(mut vm, '(enum-set->list (color-set maroon white white))') == '(white maroon)'
	assert enumeration_text(mut vm, '(let ((black 99)) (color black))') == 'black'
	assert enumeration_text(mut vm, '(let () (define-enumeration fruit (apple pear) fruits) (enum-set->list (fruits pear)))') == '(pear)'
	assert enumeration_text(mut vm, '(let () (define (get) (fruits pear)) (define-enumeration fruit (apple pear) fruits) (enum-set->list (get)))') == '(pear)'
	assert enumeration_text(mut vm, '(let ((define-enumeration +)) (define-enumeration 20 22))') == '42'
}

fn enumeration_error(mut vm VM, source string) {
	if value := vm.eval(source) {
		assert false, '${source}: returned ${value.kind()}'
	} else {
		assert err is EvalError
		assert err.msg().len > 0
	}
	assert vm.active.len == 0
}

fn test_enumeration_cross_type_universe_inclusion_equality_and_projection() {
	mut vm := new()
	enumeration_text(mut vm, "(define a (make-enumeration '(red blue))) (define b (make-enumeration '(blue red))) (define big (make-enumeration '(white blue red))) (define small (make-enumeration '(red))) (define ca (enum-set-constructor a)) (define cb (enum-set-constructor b)) (define cz (enum-set-constructor big)) (define cs (enum-set-constructor small))")
	assert enumeration_text(mut vm, "(list (enum-set=? a b) (enum-set=? (ca '(red)) (cb '(red))) (enum-set-subset? a big) (enum-set-subset? big a) (enum-set=? (ca '()) (cb '())) (enum-set=? (ca '()) (cs '())) (enum-set-subset? (ca '()) (cs '())) (enum-set-subset? (cs '()) (ca '())))") == '(#t #t #t #f #t #f #f #t)'
	assert enumeration_text(mut vm, "(enum-set->list (enum-set-projection a (cz '())))") == '(blue red)'
	assert enumeration_text(mut vm, "(enum-set->list (enum-set-projection (ca '(blue)) small))") == '()'
	assert enumeration_text(mut vm, "(enum-set=? (enum-set-universe (enum-set-projection (ca '(blue)) small)) small)") == '#t'
	for operation in ['enum-set-union', 'enum-set-intersection', 'enum-set-difference'] {
		enumeration_error(mut vm, '(${operation} a b)')
		enumeration_error(mut vm, "(${operation} (ca '()) (cb '()))")
	}
	assert enumeration_text(mut vm, '(enum-set-union (enum-set-projection a b) b)') == '#<enum-set>'
}

fn test_enumeration_inputs_validate_arity_symbols_lists_cycles_and_opaque_type() {
	mut vm := new()
	enumeration_text(mut vm, "(define e (make-enumeration '(a b))) (define c (enum-set-constructor e)) (define i (enum-set-indexer e)) (define cycle (list 'a)) (set-cdr! cycle cycle)")
	for source in ['(make-enumeration)', "(make-enumeration '(a) '(b))", '(make-enumeration 1)',
		"(make-enumeration '(a . b))", "(make-enumeration '(a 1))", '(make-enumeration cycle)',
		'(c)', "(c '(a) '(b))", "(c '(a . b))", "(c '(a 1))", "(c '(z))", '(c cycle)', '(i)',
		"(i 'a 'b)", '(enum-set-member? 1 e)', "(enum-set-member? 'a 1)", '(set-car! e 1)',
		'(vector-set! e 0 1)', '(bytevector-u8-set! e 0 1)'] {
		enumeration_error(mut vm, source)
	}
	for name in ['enum-set-universe', 'enum-set-indexer', 'enum-set-constructor', 'enum-set->list',
		'enum-set-complement'] {
		for args in ['', '1', 'e e'] { enumeration_error(mut vm, '(${name} ${args})') }
	}
	for name in ['enum-set-subset?', 'enum-set=?', 'enum-set-union', 'enum-set-intersection',
		'enum-set-difference', 'enum-set-projection'] {
		for args in ['', 'e', '1 e', 'e 1', 'e e e'] {
			enumeration_error(mut vm, '(${name} ${args})')
		}
	}
	assert enumeration_text(mut vm, '(list (pair? e) (vector? e) (procedure? e) (symbol? e) (i #f))') == '(#f #f #f #f #f)'
	assert enumeration_text(mut vm, "(define xs (enum-set->list e)) (set-car! xs 'z) (enum-set->list e)") == '(a b)'
}

fn test_enumeration_definition_malformed_syntax_is_rejected_without_runtime_evaluation() {
	for source in ['(define-enumeration)', '(define-enumeration e)', '(define-enumeration e (a))',
		'(define-enumeration e (a) c extra)', '(define-enumeration 1 (a) c)',
		'(define-enumeration e (a) 1)', '(define-enumeration e a c)', '(define-enumeration e (a . b) c)',
		'(define-enumeration e (1) c)', '(define-enumeration e (a) e)',
		'(if #t (define-enumeration e (a) c) 0)', '(list (define-enumeration e (a) c))',
		'(let () (define-enumeration e (a) c) (define c +))',
		'(let () (define e 1) (define-enumeration e (a) c))',
		'(let () (define-enumeration e (a) c) (define-enumeration f (b) c))',
		'(let () (define-enumeration e (a) c) (define define-enumeration +))'] {
		mut vm := new()
		enumeration_error(mut vm, source)
	}
	mut vm := new()
	enumeration_text(mut vm, '(define-enumeration color (red blue) colors)')
	for source in ['(color green)', '(color)', '(color red blue)', '(color 1)', '(colors green)',
		'(colors (car 1))', '(colors . red)', 'color', 'colors', '(set! colors +)'] {
		enumeration_error(mut vm, source)
	}
}
