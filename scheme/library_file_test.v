module scheme

import os
import time

fn library_file_root() string {
	root := os.join_path(os.temp_dir(), 'vile-library-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err) }
	return root
}

fn test_file_library_resolution_is_relative_to_each_declaring_file_and_preserves_diagnostics() {
	root := library_file_root()
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(os.join_path(root, 'pkg')) or { panic(err) }
	os.write_file(os.join_path(root, 'pkg', 'main.sld'), '(define-library (pkg main) (export answer)
	 (import (scheme base) (pkg helper)) (begin (define answer (+ value 1))))') or { panic(err) }
	os.write_file(os.join_path(root, 'pkg', 'helper.sld'), '(define-library (pkg helper) (export value) (import (scheme base)) (begin (define value 41)))') or { panic(err) }
	entry := os.join_path(root, 'program.scm')
	os.write_file(entry, '(import (pkg main)) answer') or { panic(err) }
	mut vm := new()
	before := os.getwd()
	assert vm.eval_file(entry) or { panic(err) }.whole() == 42
	assert os.getwd() == before
	os.write_file(os.join_path(root, 'bad.sld'), '(define-library (bad) (export answer) (import (scheme base))
	 (begin (define answer (car 1))))') or { panic(err) }
	os.write_file(entry, '(import (bad))') or { panic(err) }
	if _ := vm.eval_file(entry) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == os.join_path(root, 'bad.sld') && err.line == 2, err.msg()
		}
	}
	os.write_file(os.join_path(root, 'missing.sld'), '(define-library (missing)\n (export absent))') or { panic(err) }
	os.write_file(entry, '(import (missing))') or { panic(err) }
	if _ := vm.eval_file(entry) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == os.join_path(root, 'missing.sld') && err.line == 2, err.msg()
		}
	}
}

fn test_host_library_paths_and_source_frontends_are_independent_of_the_entry_frontend() {
	root := library_file_root()
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(os.join_path(root, 'example')) or { panic(err) }
	os.write_file(os.join_path(root, 'example', 'scheme.scm'), '(define-library (example scheme) (export first) (import (scheme base)) (begin (define first 20)))') or { panic(err) }
	os.write_file(os.join_path(root, 'example', 'alt.vile'), 'define-library((example,alt),export(second),import((scheme,base)),{second:=22})') or { panic(err) }
	mut vm := new()
	vm.add_library_path(root) or { panic(err) }
	vm.add_library_path(root) or { panic(err) }
	assert vm.libraries.paths.len == 1
	assert vm.eval('(import (example scheme) (example alt)) (+ first second)') or { panic(err) }.whole() == 42
	mut other := new()
	other.add_library_path(root) or { panic(err) }
	assert other.eval_alt('import((example,scheme),(example,alt))\nfirst+second') or { panic(err) }.whole() == 42
	assert vm.eval_alt('define-library((inline,),export(answer),import((scheme,base)),{answer:=42})\nimport((inline,))\nanswer') or { panic(err) }.whole() == 42
}

fn test_library_file_registration_validates_the_complete_document_before_publishing() {
	root := library_file_root()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'batch.sld')
	os.write_file(path, '(define-library (first))\n(define-library (broken) (export (rename x)))') or { panic(err) }
	mut vm := new()
	if _ := vm.register_library_file(path) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == path && err.line == 2, err.msg()
		}
	}
	assert vm.libraries.entries.len == 0
	os.write_file(path, '(define-library (first))\n(display "side effect")') or { panic(err) }
	if _ := vm.register_library_file(path) {
		assert false
	} else {
		assert err.msg().contains('only define-library')
	}
	assert vm.libraries.entries.len == 0
	os.write_file(path, '(define-library (first))\n(define-library (second))') or { panic(err) }
	vm.register_library_file(path) or { panic(err) }
	assert vm.libraries.entries.len == 2
	assert vm.eval('(import (first) (second))') or { panic(err) }.tag == .unspecified
}

fn test_library_path_mapping_is_injective_for_reserved_characters_and_numeric_components() {
	assert library_path_component(LibraryNamePart{'abc-xyz_42', false}) == 'abc-xyz_42'
	assert library_path_component(LibraryNamePart{'..', false}) == '%2e%2e'
	assert library_path_component(LibraryNamePart{'a/b', false}) == 'a%2fb'
	assert library_path_component(LibraryNamePart{'%2f', false}) == '%252f'
	assert library_path_component(LibraryNamePart{'1', false}) == '%31'
	assert library_path_component(LibraryNamePart{'1', true}) == '1'
	assert library_path_component(LibraryNamePart{'λ', false}) == '%ce%bb'
	assert library_path_component(LibraryNamePart{'', false}) == '%00'
	root := library_file_root()
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'a%2fb.sld'), '(define-library (a/b) (export answer) (import (scheme base)) (begin (define answer 42)))') or { panic(err) }
	mut vm := new()
	vm.add_library_path(root) or { panic(err) }
	assert vm.eval('(import (a/b)) answer') or { panic(err) }.whole() == 42
}

fn test_missing_library_names_do_not_publish_unrelated_declarations_and_can_be_retried() {
	root := library_file_root()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'wanted.sld')
	os.write_file(path, '(define-library (other))') or { panic(err) }
	mut vm := new()
	vm.add_library_path(root) or { panic(err) }
	if _ := vm.eval('(import (wanted))') {
		assert false
	} else {
		assert err.msg().contains('does not declare library (wanted)')
	}
	assert vm.libraries.entries.len == 0
	os.write_file(path, '(define-library (other)) (define-library (wanted))') or { panic(err) }
	assert vm.eval('(import (wanted))') or { panic(err) }.tag == .unspecified
	assert vm.libraries.entries.len == 2
}
