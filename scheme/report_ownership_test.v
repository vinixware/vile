module scheme

import arena

fn test_report_queries_in_released_regions_keep_root_storage_and_pristine_values() {
	mut vm := new()
	vm.eval('(set! + (lambda xs 99))') or { panic(err.msg()) }
	before := vm.globals.len
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		answer := vm.eval("(eval '(+ 20 22) (scheme-report-environment 5))") or { panic(err.msg()) }
		assert answer.whole() == 42
		region.pop()
		region.free()
		assert vm.globals.len == before
		assert (vm.eval('(+ 20 22)') or { panic(err.msg()) }).whole() == 99
	}
	assert (vm.eval("(eval '(+ 20 22) (scheme-report-environment 5))") or { panic(err.msg()) }).whole() == 42
}

fn test_report_lookup_closures_and_imports_keep_original_values_after_root_redefinition() {
	mut vm := new()
	report := vm.report_environment(5) or { panic(err.msg()) }
	closure := vm.eval_in('(lambda (x) (+ x 2))', report) or { panic(err.msg()) }
	vm.eval('(set! + (lambda xs 99))') or { panic(err.msg()) }
	plus := vm.lookup_in(report, '+') or { panic(err.msg()) }
	assert (vm.call(plus, [integer(20), integer(22)]) or { panic(err.msg()) }).whole() == 42
	assert (vm.call(closure, [integer(40)]) or { panic(err.msg()) }).whole() == 42
	a := vm.new_environment() or { panic(err.msg()) }
	b := vm.new_environment() or { panic(err.msg()) }
	for _ in 0 .. 3 {
		vm.import_bindings(a, report, {
			'+': 'sum'
		}) or { panic(err.msg()) }
		vm.import_bindings(b, report, {
			'+': 'sum'
		}) or { panic(err.msg()) }
	}
	assert (vm.eval_in('(sum 20 22)', a) or { panic(err.msg()) }).whole() == 42
	assert (vm.eval_in('(sum 20 22)', b) or { panic(err.msg()) }).whole() == 42
	if _ := vm.eval_in('(set! sum 0)', a) {
		assert false
	}
	assert (vm.eval('(+ 20 22)') or { panic(err.msg()) }).whole() == 99
}

fn test_report_identifiers_share_locations_across_uncached_wrappers_and_imports() {
	mut vm := new()
	mut region := arena.new()
	region.push()
	a := vm.report_environment(5) or { panic(err.msg()) }
	b := vm.report_environment(5) or { panic(err.msg()) }
	id_a := vm.eval_in('(syntax +)', a) or { panic(err.msg()) }
	id_b := vm.eval_in('(syntax +)', b) or { panic(err.msg()) }
	assert free_syntax_identifier_equal(id_a, id_b) or { panic(err.msg()) }
	assert !(free_syntax_identifier_equal(id_a, vm.eval('(syntax +)') or { panic(err.msg()) }) or { panic(err.msg()) })
	// Import effects and all wrappers in this case belong to the same region.
	target := vm.new_environment() or { panic(err.msg()) }
	vm.import_bindings(target, a, {
		'+': 'sum'
	}) or { panic(err.msg()) }
	vm.import_bindings(target, b, {
		'+': 'sum'
	}) or { panic(err.msg()) }
	imported := vm.eval_in('(syntax sum)', target) or { panic(err.msg()) }
	assert free_syntax_identifier_equal(id_a, imported) or { panic(err.msg()) }
	assert free_syntax_identifier_equal(id_b, imported) or { panic(err.msg()) }
	region.pop()
	// The explicit import modified the VM, so retain its region through VM use.
	assert (vm.eval_in('(sum 20 22)', target) or { panic(err.msg()) }).whole() == 42
	region.free()
}

fn test_report_identifier_returned_by_macro_loads_pristine_fallback() {
	mut vm := new()
	report := vm.report_environment(5) or { panic(err.msg()) }
	id := vm.eval_in('(syntax +)', report) or { panic(err.msg()) }
	vm.define('pristine-plus', id) or { panic(err.msg()) }
	vm.eval('(set! + (lambda xs 99)) (define-syntax select-plus (lambda (stx) pristine-plus))') or { panic(err.msg()) }
	assert (vm.eval('((select-plus) 20 22)') or { panic(err.msg()) }).whole() == 42
}

fn test_repeated_standard_library_imports_share_materialized_pristine_locations() {
	mut vm := new()
	vm.eval('(import (scheme base)) (import (scheme base))') or { panic(err.msg()) }
	assert (vm.eval('(+ 20 22)') or { panic(err.msg()) }).whole() == 42
	assert (vm.eval("(eval '(+ 20 22) (environment '(scheme base)))") or { panic(err.msg()) }).whole() == 42
}
