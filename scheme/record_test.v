module scheme

fn record_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn record_error(mut vm VM, source string, message string) {
	if result := vm.eval(source) {
		assert false, '${source}: ${result.kind()}'
	} else {
		assert err.msg().contains(message), '${source}: ${err}'
	}
	assert vm.active.len == 0
}

fn record_field_integers(value Value) []i64 {
	fields := value.record_fields() or { panic(err) }
	mut result := []i64{len: fields.len}
	for i, field in fields { result[i] = field.as_integer() or { panic(err) } }
	return result
}

fn test_records_construct_read_mutate_and_remain_disjoint_from_builtin_types() {
	mut vm := new()
	assert record_eval(mut vm, '(define-record-type <pare> (kons x y) pare? (x kar set-kar!) (y kdr))').tag == .unspecified
	assert write(record_eval(mut vm, '(list (pare? (kons 1 2)) (pare? (cons 1 2)) (kar (kons 1 2)) (kdr (kons 1 2)))')) or { panic(err) } == '(#t #f 1 2)'
	assert record_eval(mut vm, '(define p (kons 1 2)) (set-kar! p 42) (kar p)').whole() == 42
	assert write(record_eval(mut vm, '(list (pair? p) (vector? p) (procedure? p) (number? p) (pare? <pare>) (pare? #f))')) or { panic(err) } == '(#f #f #f #f #f #f)'
	assert write(record_eval(mut vm, 'p')) or { panic(err) } == '#<record <pare>>'
	assert write(record_eval(mut vm, '<pare>')) or { panic(err) } == '#<record-type <pare>>'
	assert record_eval(mut vm, '(set-kar! p 1)').tag == .unspecified
	assert record_field_integers(record_eval(mut vm, '(call-with-values (lambda () (values 20 22)) kons)')) == [
		i64(20),
		22,
	]
	record_error(mut vm, '(vector-ref p 0)', '')
	record_error(mut vm, '(vector-set! p 0 99)', '')
	record_error(mut vm, '(set-car! p 99)', '')
}

fn test_record_constructor_field_order_subsets_and_zero_field_types() {
	mut vm := new()
	record_eval(mut vm, '(define-record-type point (make-point y x) point? (x point-x) (y point-y))')
	assert write(record_eval(mut vm, '(define p (make-point 22 20)) (list (point-x p) (point-y p))')) or { panic(err) } == '(20 22)'
	record_eval(mut vm, '(define-record-type cell (make-cell value) cell? (other cell-other set-cell-other!) (value cell-value))
	 (define c (make-cell 42))')
	assert record_eval(mut vm, '(cell-other c)').tag == .unspecified
	assert record_eval(mut vm, '(cell-value c)').whole() == 42
	assert record_eval(mut vm, '(set-cell-other! c 99) (cell-other c)').whole() == 99
	record_eval(mut vm, '(define-record-type empty (make-empty) empty?) (define a (make-empty)) (define b (make-empty))')
	assert record_eval(mut vm, '(empty? a)').is_true()
	assert !record_eval(mut vm, '(eqv? a b)').is_true()
	assert !record_eval(mut vm, '(equal? a b)').is_true()
	assert record_eval(mut vm, '(equal? a a)').is_true()
	assert record_eval(mut vm, 'a').record_fields() or { panic(err) }.len == 0
	assert record_eval(mut vm, 'empty').record_field_names() or { panic(err) }.len == 0
}

fn test_record_type_identity_is_fresh_on_every_execution_and_redefinition() {
	mut vm := new()
	record_eval(mut vm, '(define (factory)
	 (define-record-type point (make-point x) point? (x point-x set-point-x!))
	 (list point make-point point? point-x set-point-x!))
	 (define first (factory)) (define second (factory))
	 (define a ((cadr first) 1)) (define b ((cadr second) 1))')
	assert write(record_eval(mut vm, '(list (eqv? (car first) (car second)) ((caddr first) a) ((caddr first) b) ((caddr second) b) (equal? a b))')) or { panic(err) } == '(#f #t #f #t #f)'
	record_error(mut vm, '((cadddr first) b)', 'different record type')
	record_error(mut vm, '((car (cddddr first)) b 99)', 'different record type')
	assert record_eval(mut vm, '((cadddr second) b)').whole() == 1
	record_eval(mut vm, '(define-record-type same (make-same) same?) (define old-make make-same)
	 (define old-predicate same?) (define old-type same) (define old (make-same))
	 (define-record-type same (make-same) same?)')
	assert write(record_eval(mut vm, '(list (eqv? old-type same) (old-predicate old) (same? old) (old-predicate (old-make)) (same? (make-same)))')) or { panic(err) } == '(#f #t #f #t #t)'
}

fn test_record_procedures_capture_identity_independently_of_public_bindings() {
	mut vm := new()
	record_eval(mut vm, '(define-record-type point (make-point x) point? (x point-x set-point-x!))
	 (define maker make-point) (define predicate point?) (define getter point-x) (define setter set-point-x!)
	 (set! point 0) (set! make-point #f) (set! point? +) (set! point-x +) (set! set-point-x! +)
	 (define p (maker 1)) (setter p 42)')
	assert record_eval(mut vm, '(predicate p)').is_true()
	assert record_eval(mut vm, '(getter p)').whole() == 42
	assert record_eval(mut vm, '(apply getter (list p))').whole() == 42
	assert record_field_integers(record_eval(mut vm, '(apply maker (list 99))')) == [i64(99)]
	assert write(record_eval(mut vm, 'getter')) or { panic(err) } == '#<procedure point-x>'
}

fn test_record_procedures_validate_arity_type_and_single_values_before_mutation() {
	mut vm := new()
	record_eval(mut vm, '(define-record-type box (make-box x) box? (x box-value set-box-value!)) (define b (make-box 42))')
	for source in ['(make-box)', '(make-box 1 2)', '(box?)', '(box? 1 2)', '(box-value)',
		'(box-value b b)', '(box-value 1)', '(box-value box)', '(set-box-value! b)',
		'(set-box-value! b 1 2)', '(set-box-value! #f 1)', '(set-box-value! b (values 1 2))',
		'(make-box (values 1 2))', '(make-box (values))'] {
		record_error(mut vm, source, '')
		assert record_eval(mut vm, '(box-value b)').whole() == 42
	}
	constant := literal_value(vm.lookup('b') or { panic(err) })
	vm.define('constant', constant) or { panic(err) }
	record_error(mut vm, '(set-box-value! constant 99)', 'constant record')
	assert record_eval(mut vm, '(box-value b)').whole() == 42
}

fn test_records_support_cycles_aliases_and_compound_immutable_fields() {
	mut vm := new()
	record_eval(mut vm, '(define-record-type node (make-node data) node? (data node-data) (next node-next set-node-next!))
	 (define n (make-node (vector 1))) (define alias n) (set-node-next! n n)
	 (vector-set! (node-data n) 0 42)')
	assert record_eval(mut vm, '(eqv? (node-next n) alias)').is_true()
	assert record_eval(mut vm, '(equal? n n)').is_true()
	assert record_eval(mut vm, '(vector-ref (node-data alias) 0)').whole() == 42
	assert write(record_eval(mut vm, 'n')) or { panic(err) } == '#<record node>'
	assert display(record_eval(mut vm, 'n')) or { panic(err) } == '#<record node>'
	assert write(record_eval(mut vm, '(list n n)')) or { panic(err) } == '(#<record node> #<record node>)'
	gc_collect()
	assert record_eval(mut vm, '(eqv? (node-next n) n)').is_true()
}

fn test_record_host_inspection_returns_owned_containers_and_names() {
	mut vm := new()
	value := record_eval(mut vm, '(define-record-type point (make-point x y) point? (x point-x set-point-x!) (y point-y))
	 (make-point 20 22)')
	type_value := value.record_type() or { panic(err) }
	assert eqv(type_value, vm.lookup('point') or { panic(err) })
	assert type_value.kind() == .record_type && value.kind() == .record
	mut fields := value.record_fields() or { panic(err) }
	mut names := type_value.record_field_names() or { panic(err) }
	mut type_name := type_value.record_type_name() or { panic(err) }
	assert names == ['x', 'y'] && type_name == 'point'
	fields[0] = integer(99)
	unsafe {
		fields.free()
		names.free()
		type_name.free()
	}
	gc_collect()
	assert type_value.record_type_name() or { panic(err) } == 'point'
	assert type_value.record_field_names() or { panic(err) } == ['x', 'y']
	assert record_field_integers(value) == [i64(20), 22]
	if _ := integer(1).record_fields() {
		assert false
	}
	if _ := integer(1).record_type() {
		assert false
	}
	if _ := value.record_type_name() {
		assert false
	}
	if _ := value.record_field_names() {
		assert false
	}
}
