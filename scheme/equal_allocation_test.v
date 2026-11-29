module scheme

import arena

fn equal_allocation_reference(a Value, b Value) bool {
	mut cursor := ComparisonCursor{}
	defer { cursor.release() }
	return cursor.compare(a, b, false).equal
}

fn test_leaf_pair_equality_matches_independent_graph_walk_for_all_leaf_domains() {
	mut vm := new()
	values := [integer(0), integer(1), boolean(false), boolean(true), nil_value(),
		unspecified(), string_value('λ'), string_value('λ'), string_value('other'),
		bytevector([u8(0), 255]), bytevector([u8(0), 255]), bytevector([u8(1)]),
		vm.eval('-0.0')!, vm.eval('+nan.0')!, vm.eval("'symbol")!,
		vm.eval('#\\λ')!, vm.eval('1/3')!, vector([integer(1)])]
	for i, a in values {
		for j, b in values {
			left := cons(a, values[(i + j) % values.len])
			right := cons(b, values[(3 * i + j) % values.len])
			assert equal(left, right) == equal_allocation_reference(left, right), '${i}/${j}'
			assert equal(left, left), 'identity must win even with NaN leaves'
		}
	}
}

fn test_equality_keeps_cycles_sharing_mutation_and_readonly_graphs() {
	mut vm := new()
	vm.eval('(define a(cons 1 (quote ())))(set-cdr! a a)
 (define b(cons 1 (quote ())))(set-cdr! b b)
 (define left(vector a a))(define right(vector b b))')!
	assert equal(vm.lookup('left')!, vm.lookup('right')!)
	vm.eval('(set-car! b 2)')!
	assert !equal(vm.lookup('left')!, vm.lookup('right')!)
	vm.eval('(set-car! b 1)')!
	gc_collect()
	assert equal(vm.lookup('left')!, vm.lookup('right')!)
	x := vm.eval("'#0=(3 . #0#)")!
	y := vm.eval("'#0=(3 . #0#)")!
	assert x.read_only && x.datum_graph && y.read_only && y.datum_graph
	assert equal(x, y)
	assert equal(x, y) == equal_allocation_reference(x, y)
	vm.eval('(define long-a(make-list 2000 7))(define long-b(make-list 2000 7))')!
	assert equal(vm.lookup('long-a')!, vm.lookup('long-b')!)
}

fn test_association_and_membership_preserve_leaf_contents_aliases_and_both_frontends() {
	mut vm := new()
	assert vm.eval('(define key(cons "abc" #u8(1 2)))
 (define entries(list(cons key 42)))
 (cdr(assoc(cons(string-copy "abc")(bytevector 1 2)) entries))')!.whole() == 42
	assert vm.eval_alt('cdr(assoc(cons("abc", bytevector(1,2)), entries))')!.whole() == 42
	vm.eval('(set-car! key "changed")')!
	assert !vm.eval('(assoc(cons "abc" #u8(1 2)) entries)')!.is_true()
	assert vm.eval('(cdr(assoc(cons "changed" #u8(1 2)) entries))')!.whole() == 42
	assert vm.eval('(pair?(member(cons #f (quote ()))
  (list(cons #t (quote ()))(cons #f (quote ())))))')!.is_true()
}

fn test_repeated_leaf_pair_equality_needs_no_additional_arena_storage() {
	mut region := arena.new()
	region.push()
	defer { region.pop(); region.free() }
	left := cons(string_value('region λ'), bytevector([u8(0), 42]))
	right := cons(string_value('region λ'), bytevector([u8(0), 42]))
	before := region.used()
	mut matched := true
	for _ in 0 .. 2000 {
		if !equal(left, right) { matched = false; break }
	}
	after := region.used()
	assert matched
	assert after == before
}

fn test_extended_pair_equality_keeps_callback_mutation_and_multishot_resume() {
	mut vm := new()
	assert vm.eval('(define-class <leaf-item> ())
 (define a(make <leaf-item>))(define b(make <leaf-item>))
 (define left(cons a 0))(define right(cons b 42))(define saved #f)(define calls 0)
 (define-method(equal? (x <leaf-item>)(y <leaf-item>))
  (set! calls(+ calls 1))
  (call/cc(lambda(k)(set! saved k)(set-cdr! left 42) #t)))
 (equal? left right)')!.is_true()
	vm.eval('(set-cdr! left 11)')!
	gc_collect()
	assert !vm.call(vm.lookup('saved')!, [boolean(true)])!.is_true()
	vm.eval('(set-cdr! left 42)')!
	gc_collect()
	assert vm.call(vm.lookup('saved')!, [boolean(true)])!.is_true()
	assert vm.lookup('calls')!.whole() == 1
}
