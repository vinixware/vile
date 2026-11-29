module scheme

import arena

// Semantic design oracles only; not compiled or run by the review agent.
fn report97_same_identifier(mut vm VM, left Value, right Value) bool {
	predicate := vm.lookup('free-identifier=?') or { panic(err.msg()) }
	result := vm.call(predicate, [left, right]) or { panic(err.msg()) }
	return result.as_boolean() or { panic(err.msg()) }
}

fn report97_call_sum(mut vm VM, procedure Value) i64 {
	return (vm.call(procedure, [integer(20), integer(22)]) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) }
}

fn test_report97_lookup_and_old_closures_preserve_pristine_standard_values() {
	mut vm := new()
	report := vm.report_environment(5) or { panic(err.msg()) }
	original := vm.lookup_in(report, '+') or { panic(err.msg()) }
	closure := vm.eval_in('(lambda (a b) (+ a b))', report) or { panic(err.msg()) }
	introduced := vm.eval_in('(let-syntax ((add (syntax-rules () ((_ a b) (+ a b)))))
	 (lambda (a b) (add a b)))', report) or { panic(err.msg()) }
	vm.eval('(set! + (lambda xs 99))') or { panic(err.msg()) }
	assert report97_call_sum(mut vm, original) == 42
	assert report97_call_sum(mut vm, closure) == 42
	assert report97_call_sum(mut vm, introduced) == 42
	assert report97_call_sum(mut vm, vm.lookup('+') or { panic(err.msg()) }) == 99
	assert report97_call_sum(mut vm, vm.lookup_in(report, '+') or { panic(err.msg()) }) == 42
	for source in ['(set! + (lambda xs 0))', '(define + (lambda xs 0))'] {
		if _ := vm.eval_in(source, report) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
	assert vm.active.len == 0
}

fn test_report97_materialization_preserves_frozen_and_imported_location_identity() {
	mut vm := new()
	report := vm.report_environment(5) or { panic(err.msg()) }
	before := vm.eval_in('(syntax +)', report) or { panic(err.msg()) }
	closure := vm.eval_in('(let-syntax ((sum (syntax-rules () ((_ a b) (+ a b)))))
	 (lambda (a b) (sum a b)))', report) or { panic(err.msg()) }
	into := vm.new_environment() or { panic(err.msg()) }
	vm.import_bindings(into, report, {
		'+': 'add'
	}) or { panic(err.msg()) }
	vm.import_bindings(into, report, {
		'+': 'other-add'
	}) or { panic(err.msg()) }
	after := vm.eval_in('(syntax +)', report) or { panic(err.msg()) }
	alias := vm.eval_in('(syntax add)', into) or { panic(err.msg()) }
	other := vm.eval_in('(syntax other-add)', into) or { panic(err.msg()) }
	assert report97_same_identifier(mut vm, before, after)
	assert report97_same_identifier(mut vm, before, alias)
	assert report97_same_identifier(mut vm, alias, other)
	vm.eval('(set! + (lambda xs 99))') or { panic(err.msg()) }
	assert report97_call_sum(mut vm, closure) == 42
	assert report97_call_sum(mut vm, vm.lookup_in(into, 'add') or { panic(err.msg()) }) == 42
	if _ := vm.define_in(into, 'add', integer(0)) {
		assert false
	} else {
		assert err.msg().contains('import')
	}
}

fn test_report97_one_plan_with_folded_source_aliases_materializes_one_shared_location() {
	mut vm := new()
	report := vm.report_environment(5) or { panic(err.msg()) }
	into := vm.new_environment() or { panic(err.msg()) }
	// The two raw source keys normalize to the same report binding. Both
	// planned entries may initially carry its old negative representation.
	mapping := {
		'length': 'count'
		'LENGTH': 'size'
	}
	vm.import_bindings(into, report, mapping) or { panic(err.msg()) }
	vm.import_bindings(into, report, mapping) or { panic(err.msg()) }
	count := vm.eval_in('(syntax count)', into) or { panic(err.msg()) }
	size := vm.eval_in('(syntax size)', into) or { panic(err.msg()) }
	original := vm.eval_in('(syntax length)', report) or { panic(err.msg()) }
	assert report97_same_identifier(mut vm, count, size)
	assert report97_same_identifier(mut vm, count, original)
	assert (vm.eval_in("(count '(a b c))", into) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 3
}

fn test_report97_repeated_standard_library_imports_keep_cached_export_identity() {
	mut vm := new()
	into := vm.new_environment() or { panic(err.msg()) }
	for _ in 0 .. 2 {
		vm.eval_in('(import (only (scheme base) + length))', into) or { panic(err.msg()) }
		vm.eval_in('(import (rename (only (scheme base) +) (+ add)))', into) or { panic(err.msg()) }
	}
	original := vm.eval_in('(syntax +)', into) or { panic(err.msg()) }
	alias := vm.eval_in('(syntax add)', into) or { panic(err.msg()) }
	assert report97_same_identifier(mut vm, original, alias)
	assert (vm.eval_in('(+ 20 22)', into) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	vm.eval('(set! + (lambda xs 99))') or { panic(err.msg()) }
	assert (vm.eval_in('(add 20 22)', into) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
}

fn test_report97_uncached_foreign_queries_preserve_standard_identifier_identity() {
	mut vm := new()
	vm.eval('0') or { panic(err.msg()) }
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	defer {
		temporary.pop()
		temporary.free()
	}
	first := vm.report_environment(5) or { panic(err.msg()) }
	second := vm.report_environment(5) or { panic(err.msg()) }
	left := vm.eval_in('(syntax +)', first) or { panic(err.msg()) }
	right := vm.eval_in('(syntax +)', second) or { panic(err.msg()) }
	// Environment handle eq? need not be stable; selected identifier-location
	// equality was stable for repeated queries to this VM before the redesign.
	assert report97_same_identifier(mut vm, left, right)
	assert !temporary.owns(vm.globals.data)
	if vm.evaluation.report.tag == .environment {
		assert !temporary.owns(vm.evaluation.report.pointer())
	}
}
