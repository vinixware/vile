module scheme

fn test_library_export_transforms_preserve_empty_nul_and_case_sensitive_names() {
	mut vm := new()
	vm.bind_global('\x00Secret', integer(99))
	source := r'#!no-fold-case
 (define-library (reader names)
  (export || |\x0;Secret| (rename |\x0;Secret| Renamed))
  (import (scheme base))
  (begin (define || 7) (define |\x0;Secret| 42)))
 (import (rename (only (reader names) || |\x0;Secret| Renamed)
                 (|| Empty) (|\x0;Secret| |\x0;Imported|)))
 (import (prefix (only (reader names) |\x0;Secret|) pre/))
 (import (prefix (only (reader names) |\x0;Secret|) ||))
 (import (prefix (only (reader names) ||) |\x0;P|))
 (list Empty |\x0;Imported| Renamed |pre/\x0;Secret| |\x0;Secret| |\x0;P|)'
	assert write(vm.eval(source) or { panic(err.msg()) }) or { panic(err.msg()) } == '(7 42 42 42 42 7)'
	assert vm.global_lookup('\x00Secret') or { panic(err.msg()) }.whole() == 99
	assert vm.lookup(r'|\x0;Secret|', fold_case: false) or { panic(err.msg()) }.whole() == 42
}

fn test_vile_imports_use_the_same_external_name_keys_without_hijacking_or() {
	mut vm := new()
	vm.eval(r'#!no-fold-case
 (define-library (reader names) (export || |\x0;Secret|)
  (import (scheme base)) (begin (define || 7) (define |\x0;Secret| 42)))') or { panic(err.msg()) }
	assert vm.eval_alt('#!no-fold-case\nimport((reader,names))\n' + r'|\x0;Secret|') or { panic(err.msg()) }.whole() == 42
	assert vm.eval_alt('eval(quote(||),interaction-environment())') or { panic(err.msg()) }.whole() == 7
	assert vm.eval_alt('#f || 2') or { panic(err.msg()) }.whole() == 2
}

fn test_selector_words_remain_valid_library_names_in_r7rs_import_sets() {
	mut vm := new()
	value := vm.eval('(define-library (only) (export a) (import (scheme base)) (begin (define a 1)))
 (define-library (prefix part) (export a) (import (scheme base)) (begin (define a 2)))
 (define-library (rename one two) (export a) (import (scheme base)) (begin (define a 3)))
 (define-library (except 1) (export a) (import (scheme base)) (begin (define a 4)))
 (import (rename (only) (a only-value)))
 (import (prefix (prefix part) p/))
 (import (rename (rename one two) (a rename-value)))
 (import (prefix (except 1) e/))
 (list only-value p/a rename-value e/a)') or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(1 2 3 4)'
}

fn test_circular_nested_import_transformations_fail_without_native_loops() {
	mut vm := new()
	for source in ['(import #1=(only #1# x))', '(import #1=(except #1# x))',
		'(import #1=(prefix #1# p/))', '(import #1=(rename #1# (x y)))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
			assert err.msg().contains('circular syntax'), err.msg()
		}
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err.msg()) }.whole() == 42
	}
}
