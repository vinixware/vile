module scheme

import os
import time

fn include_test_root() string {
	root := os.join_path(os.temp_dir(), 'vile-include-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err) }
	return root
}

fn test_include_splices_internal_definitions_into_the_surrounding_lexical_body() {
	root := include_test_root()
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'body.scm'), '0 (define counter x)
	 (define (next delta) (set! counter (+ counter delta)) counter)
	 (lambda () (next 11))') or { panic(err) }
	path := os.join_path(root, 'main.scm')
	os.write_file(path, '(define (make x) (include "body.scm")) (define saved (make 20)) (list (saved) (saved))') or { panic(err) }
	mut vm := new()
	assert write(vm.eval_file(path) or { panic(err) }) or { panic(err) } == '(31 42)'
	if _ := vm.lookup('counter') {
		assert false
	}
	gc_collect()
	assert vm.eval('(saved)') or { panic(err) }.whole() == 53
}

fn test_top_level_includes_stage_macros_and_preserve_textual_order_across_files() {
	root := include_test_root()
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'first.scm'), '(define x 20) (define-syntax plus-x (syntax-rules () ((_ y) (+ x y))))') or { panic(err) }
	os.write_file(os.join_path(root, 'second.scm'), '(set! x 21) (define answer (plus-x 21))') or { panic(err) }
	path := os.join_path(root, 'main.scm')
	os.write_file(path, '(include "first.scm" "second.scm") answer') or { panic(err) }
	mut vm := new()
	assert vm.eval_file(path) or { panic(err) }.whole() == 42
	assert vm.eval('(plus-x 22)') or { panic(err) }.whole() == 43
}

fn test_included_procedures_resolve_nested_includes_and_later_loads_from_their_own_files() {
	root := include_test_root()
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(os.join_path(root, 'parts', 'deep')) or { panic(err) }
	os.write_file(os.join_path(root, 'parts', 'body.scm'), '(include "deep/helper.scm") (define (read-value) (load "value.scm") (helper value))') or { panic(err) }
	os.write_file(os.join_path(root, 'parts', 'deep', 'helper.scm'), '(define (helper x) (+ x 1))') or { panic(err) }
	os.write_file(os.join_path(root, 'parts', 'value.scm'), '(define value 41)') or { panic(err) }
	path := os.join_path(root, 'main.scm')
	os.write_file(path, '(include "parts/body.scm")') or { panic(err) }
	mut vm := new()
	vm.eval_file(path) or { panic(err) }
	gc_collect()
	assert vm.eval('(read-value)') or { panic(err) }.whole() == 42
}

fn test_include_ci_folds_identifiers_without_changing_strings_and_alternate_files_autodetect() {
	root := include_test_root()
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'upper.scm'), '(DEFINE LOUD "MiX")') or { panic(err) }
	os.write_file(os.join_path(root, 'value.vile'), 'answer:=42') or { panic(err) }
	path := os.join_path(root, 'main.vile')
	os.write_file(path, 'include-ci("upper.scm")\ninclude("value.vile")\n[answer,loud]') or { panic(err) }
	mut vm := new()
	assert write(vm.eval_file(path) or { panic(err) }) or { panic(err) } == '#(42 "MiX")'
}

fn test_include_supports_values_empty_files_shadowing_and_host_search_paths() {
	root := include_test_root()
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'values.scm'), '0 (values 20 22)') or { panic(err) }
	os.write_file(os.join_path(root, 'empty.scm'), '') or { panic(err) }
	mut vm := new()
	vm.add_include_path(root) or { panic(err) }
	vm.add_include_path(root) or { panic(err) }
	assert vm.include_paths.len == 1
	assert vm.eval('(call-with-values (lambda () (include "values.scm")) +)') or { panic(err) }.whole() == 42
	assert vm.eval('(include "empty.scm")') or { panic(err) }.tag == .unspecified
	assert vm.eval('(let ((include +) (include-ci +)) (+ (include 10 11) (include-ci 12 9)))') or { panic(err) }.whole() == 42
	for source in ['(include)', '(include 42)', '(let ((path "values.scm")) (include path))',
		'(include "absent.scm")', '(include "bad\x00name")'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
		assert vm.active.len == 0
	}
	for path in ['', 'bad\x00name'] {
		if _ := vm.add_include_path(path) {
			assert false
		}
	}
}

fn test_include_errors_retain_the_included_file_after_compilation_and_gc() {
	root := include_test_root()
	defer { os.rmdir_all(root) or {} }
	body := os.join_path(root, 'body.scm')
	os.write_file(body, '\n\n(define (boom) (car 1))') or { panic(err) }
	path := os.join_path(root, 'main.scm')
	os.write_file(path, '(include "body.scm")') or { panic(err) }
	mut vm := new()
	vm.eval_file(path) or { panic(err) }
	gc_collect()
	if _ := vm.eval('(boom)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == body && err.line == 3, err.msg()
		}
	}
	os.write_file(body, '\n(define x 1)\n(define x 2)') or { panic(err) }
	os.write_file(path, '(define (bad) (include "body.scm")) (bad)') or { panic(err) }
	if _ := vm.eval_file(path) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == body && err.line == 3, err.msg()
		}
	}
	os.write_file(body, '\n(define') or { panic(err) }
	os.write_file(path, '(include "body.scm")') or { panic(err) }
	if _ := vm.eval_file(path) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == body, err.msg()
		}
	}
}

fn test_include_cycles_and_expansion_limits_fail_without_poisoning_the_vm() {
	root := include_test_root()
	defer { os.rmdir_all(root) or {} }
	first := os.join_path(root, 'first.scm')
	second := os.join_path(root, 'second.scm')
	os.write_file(first, '(include "second.scm")') or { panic(err) }
	os.write_file(second, '(include "first.scm")') or { panic(err) }
	mut vm := new()
	if _ := vm.eval_file(first) {
		assert false
	} else {
		assert err.msg().contains('cyclic source inclusion'), err.msg()
	}
	assert vm.eval('(+ 20 22)') or { panic(err) }.whole() == 42
	for i in 0 .. 8 {
		os.write_file(os.join_path(root, '${i}.scm'), if i == 7 {
			'42'
		} else {
			'(include "${i + 1}.scm")'
		}) or { panic(err) }
	}
	mut limited := new_with_options(Options{ max_expansions: 3 }) or { panic(err) }
	if _ := limited.eval_file(os.join_path(root, '0.scm')) {
		assert false
	} else {
		assert err.msg().contains('source expansion limit'), err.msg()
	}
	assert limited.eval('42') or { panic(err) }.whole() == 42
}
