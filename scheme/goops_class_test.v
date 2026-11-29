module scheme

import arena

fn goops_check(ok bool, message string) {
	if !ok { panic(message) }
}

fn goops_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn test_goops_bootstrap_class_identity_and_builtin_lattice() {
	mut vm := new()
	value := goops_eval(mut vm, '(list
	 (eq? (class-of <class>) <class>)
	 (map class-name (list (class-of #f) (class-of (quote ()))
	  (class-of (cons 1 2)) (class-of 7) (class-of 3/4)
	  (class-of 1.5) (class-of 1+2i) (class-of #:x)
	  (class-of (vector 1)) (class-of (bytevector 1))
	  (class-of (lambda (x) x))))
	 (list (is-a? 7 <number>) (is-a? 7 <real>)
	  (is-a? 7 <complex>) (is-a? 7 <object>) (is-a? 7 <top>)
	  (is-a? (cons 1 2) <list>) (is-a? (quote ()) <list>))
	 (list (instance? 7) (instance? <class>)
	  (eq? (class-of <top>) <class>)))')
	actual := write(value) or { panic(err) }
	goops_check(actual == '(#t (<boolean> <null> <pair> <integer> <fraction> <real> <complex> <keyword> <vector> <bytevector> <procedure>) (#t #t #t #f #t #t #t) (#f #t #t))', actual)
}

fn test_goops_bootstrap_precedence_and_r7_import() {
	mut vm := new()
	value := goops_eval(mut vm, '(import (prefix (vile goops) g:))
	 (list (map g:class-name (g:class-precedence-list g:<integer>))
	  (map g:class-name (g:class-direct-supers g:<file-input-port>))
	  (map g:class-name (g:class-precedence-list g:<input-output-port>)))')
	actual := write(value) or { panic(err) }
	goops_check(actual == '((<integer> <real> <complex> <number> <top>) (<file-port> <input-port>) (<input-output-port> <input-port> <output-port> <port> <top>))', actual)
}

fn test_goops_bootstrap_rejects_foreign_classes() {
	mut vm := new()
	mut other := new()
	foreign := other.lookup('<class>') or { panic(err) }
	vm.define('foreign-class', foreign) or { panic(err) }
	for source in ['(class-name foreign-class)', '(class-of foreign-class)', '(is-a? 1 foreign-class)',
		'(class-direct-supers foreign-class)'] {
		if _ := vm.eval(source) { panic('foreign class accepted by ${source}') }
		goops_check(goops_eval(mut vm, '(eq? (class-of <class>) <class>)').as_boolean() or {
			panic(err)
		}, 'VM poisoned by foreign class')
	}
}

fn test_goops_c3_diamond_and_inconsistent_precedence() {
	mut vm := new()
	vm.ensure_goops()
	mut graph := GoopsRuntime{ meta: vm.goops.meta }
	a := graph.add_class(vm.owner, '<test-a>', []&GoopsClass{}) or { panic(err) }
	b := graph.add_class(vm.owner, '<test-b>', [a]) or { panic(err) }
	c := graph.add_class(vm.owner, '<test-c>', [a]) or { panic(err) }
	d := graph.add_class(vm.owner, '<test-d>', [b, c]) or { panic(err) }
	assert d.cpl.len == 4
	assert voidptr(d.cpl[0]) == voidptr(d)
	assert voidptr(d.cpl[1]) == voidptr(b)
	assert voidptr(d.cpl[2]) == voidptr(c)
	assert voidptr(d.cpl[3]) == voidptr(a)
	if _ := graph.add_class(vm.owner, '<duplicate-super>', [a, a]) {
		panic('duplicate direct superclass accepted')
	}
	x := graph.add_class(vm.owner, '<test-x>', []&GoopsClass{}) or { panic(err) }
	y := graph.add_class(vm.owner, '<test-y>', []&GoopsClass{}) or { panic(err) }
	xy := graph.add_class(vm.owner, '<test-xy>', [x, y]) or { panic(err) }
	yx := graph.add_class(vm.owner, '<test-yx>', [y, x]) or { panic(err) }
	before := graph.classes.len
	if _ := graph.add_class(vm.owner, '<inconsistent>', [xy, yx]) {
		panic('inconsistent class precedence accepted')
	}
	assert graph.classes.len == before
	mut other := new()
	other.ensure_goops()
	if _ := graph.add_class(vm.owner, '<foreign-super>', [other.goops.top]) {
		panic('foreign superclass accepted')
	}
}

fn test_goops_builtin_class_queries_do_not_allocate_after_bootstrap() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	mut vm := new()
	args := [integer(7)]
	expected := vm.lookup('<integer>') or { panic(err) }
	before := region.used()
	for _ in 0 .. 1000 {
		actual := goops_class_of_native(mut vm, args) or { panic(err) }
		assert voidptr(actual.goops_class_pointer()) == voidptr(expected.goops_class_pointer())
	}
	assert region.used() == before
	region.pop()
}
