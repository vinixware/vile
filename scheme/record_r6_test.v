module scheme

fn r6_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn r6_error(mut vm VM, source string) {
	if _ := vm.eval(source) {
		assert false, source
	}
	assert vm.active.len == 0
	assert r6_text(mut vm, '(+ 20 22)') == '42'
}

fn test_r6_procedural_inheritance_offsets_metadata_and_field_snapshots() {
	mut vm := new()
	assert r6_text(mut vm, "(define fields (vector (list 'mutable 'x) (list 'immutable 'x)))
	 (define a (make-record-type-descriptor 'a #f #f #f #f fields))
	 (define b (make-record-type-descriptor 'b a #f #f #f '#((mutable y))))
	 (define c (make-record-type-descriptor 'c b #f #f #f '#((immutable z))))
	 (define make-c (record-constructor (make-record-constructor-descriptor c #f #f)))
	 (define r (make-c 10 20 30 40))
	 (set-car! (vector-ref fields 0) 'immutable) (vector-set! fields 1 (list 'mutable 'q))
	 ((record-mutator a 0) r 11) ((record-mutator b 0) r 31)
	 (list ((record-predicate a) r) ((record-predicate b) r) ((record-predicate c) r)
	  ((record-accessor a 0) r) ((record-accessor a 1) r) ((record-accessor b 0) r) ((record-accessor c 0) r)
	  (record-type-field-names a) (record-type-field-names b) (record-field-mutable? a 0)
	  (record-field-mutable? a 1) (eq? (record-rtd r) c) (eq? (record-type-parent c) b))") == '(#t #t #t 11 20 31 40 #(x x) #(y) #t #f #t #t)'
	value := vm.lookup('r') or { panic(err) }
	fields := value.record_fields() or { panic(err) }
	for index, expected in [i64(11), 20, 31, 40] {
		assert fields[index].whole() == expected
	}
	assert value.record_type() or { panic(err) }.record_field_names() or { panic(err) } == [
		'x',
		'x',
		'y',
		'z',
	]
	for source in ['(record-mutator a 1)', '(record-accessor b 1)', '(record-accessor c -1)',
		'(record-field-mutable? a 1.0)', '(record-accessor a 9223372036854775808)',
		"(vector-set! (record-type-field-names a) 0 'bad)", '(make-c 1 2 3)'] {
		r6_error(mut vm, source)
	}
}

fn test_r6_uid_name_compatibility_effective_opacity_sealing_and_authorized_access() {
	mut vm := new()
	assert r6_text(mut vm, "(define a (make-record-type-descriptor 'first #f 'same #f #f '#((mutable x))))
	 (define b (make-record-type-descriptor 'second #f 'same #f #f '#((mutable x))))
	 (define op (make-record-type-descriptor 'op #f #f #f #t '#()))
	 (define oc (make-record-type-descriptor 'child op 'opaque-child #f #f '#((mutable y))))
	 (define oc2 (make-record-type-descriptor 'other op 'opaque-child #f #t '#((mutable y))))
	 (define r ((record-constructor (make-record-constructor-descriptor oc #f #f)) 42))
	 (define sealed (make-record-type-descriptor 'sealed #f #f #t #f '#()))
	 (list (eq? a b) (record-type-name b) (record-type-generative? a) (record-type-uid b)
	  (record-type-generative? op) (record-type-uid op) (record-type-sealed? sealed)
	  (eq? oc oc2) (record-type-opaque? oc) (record? r) ((record-predicate op) r)
	  ((record-accessor oc 0) r) (record-type-descriptor? a) (record-type-descriptor? r))") == '(#t first #f same #t #f #t #t #t #f #t 42 #t #f)'
	for source in ["(make-record-type-descriptor 'bad #f 'same #t #f '#((mutable x)))",
		"(make-record-type-descriptor 'bad #f 'same #f #f '#((immutable x)))",
		"(make-record-type-descriptor 'bad op 'same #f #f '#((mutable x)))",
		"(make-record-type-descriptor 'bad sealed #f #f #f '#())", '(record-rtd r)'] {
		r6_error(mut vm, source)
	}
}

fn test_r6_constructor_descriptor_domains_default_rules_and_distinct_protocols() {
	mut vm := new()
	assert r6_text(mut vm, "(define a (make-record-type-descriptor 'a #f 'shared #f #f '#((immutable x))))
	 (define a1 (make-record-constructor-descriptor a #f (lambda (p) (lambda (x) (p (+ x 1))))))
	 (define a2 (make-record-constructor-descriptor a #f (lambda (p) (lambda (x) (p (+ x 2))))))
	 (define b (make-record-type-descriptor 'b a #f #f #f '#((immutable y))))
	 (define b0 (make-record-constructor-descriptor b #f #f))
	 (define b1 (make-record-constructor-descriptor b a1 (lambda (n) (lambda (x y) ((n x) y)))))
	 (define r ((record-constructor b1) 10 20))
	 (list (eq? a1 a2) ((record-accessor a 0) ((record-constructor a1) 10))
	  ((record-accessor a 0) ((record-constructor a2) 10)) ((record-accessor a 0) r)
	  ((record-accessor b 0) r))") == '(#f 11 12 11 20)'
	for source in ['(make-record-constructor-descriptor a b0 #f)',
		'(make-record-constructor-descriptor b b0 #f)', '(make-record-constructor-descriptor b a1 #f)',
		'(make-record-constructor-descriptor a #f 1)', '(make-record-constructor-descriptor 1 #f #f)',
		'(record-constructor a)',
		'(record-constructor (make-record-constructor-descriptor a #f (lambda(p) 1)))',
		'(record-constructor (make-record-constructor-descriptor a #f (lambda(p) (values p p))))'] {
		r6_error(mut vm, source)
	}
}

fn test_r6_procedural_malformed_vectors_flags_lists_and_indices_recover() {
	mut vm := new()
	for source in ["(make-record-type-descriptor 1 #f #f #f #f '#())",
		"(make-record-type-descriptor 'a 1 #f #f #f '#())",
		"(make-record-type-descriptor 'a #f 1 #f #f '#())",
		"(make-record-type-descriptor 'a #f #f 1 #f '#())",
		"(make-record-type-descriptor 'a #f #f #f 0 '#())",
		"(make-record-type-descriptor 'a #f #f #f #f '())",
		"(make-record-type-descriptor 'a #f #f #f #f '#((mutable)))",
		"(make-record-type-descriptor 'a #f #f #f #f '#((other x)))",
		"(make-record-type-descriptor 'a #f #f #f #f '#((mutable x extra)))",
		"(make-record-type-descriptor 'a #f #f #f #f '#((immutable 1)))",
		"(let ((x (list 'mutable 'x))) (set-cdr! (cdr x) x) (make-record-type-descriptor 'a #f #f #f #f (vector x)))"] {
		r6_error(mut vm, source)
	}
}
