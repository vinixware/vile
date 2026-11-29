module scheme

import os
import time

fn library_include_root() string {
	root := os.join_path(os.temp_dir(), 'vile-library-include-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(os.join_path(root, 'parts')) or { panic(err) }
	return root
}

fn test_library_includes_expand_declarations_and_bodies_in_order_with_origin_specific_imports() {
	root := library_include_root()
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'parts', 'interface.scm'), '(export answer) (import (scheme base))
	 (include-library-declarations "more.scm")') or { panic(err) }
	os.write_file(os.join_path(root, 'parts', 'more.scm'), '(import (only (helper) increment))') or { panic(err) }
	os.write_file(os.join_path(root, 'parts', 'helper.sld'), '(define-library (helper) (export increment) (import (scheme base))
	 (begin (define (increment x) (+ x 22))))') or { panic(err) }
	os.write_file(os.join_path(root, 'parts', 'body.scm'), '(define answer (increment first))') or { panic(err) }
	os.write_file(os.join_path(root, 'main.sld'), '(define-library (main)
	 (include-library-declarations "parts/interface.scm")
	 (cond-expand (vile (begin (define first 20))) (else (include "absent.scm")))
	 (include "parts/body.scm"))') or { panic(err) }
	entry := os.join_path(root, 'entry.scm')
	os.write_file(entry, '(import (main)) answer') or { panic(err) }
	mut vm := new()
	assert vm.eval_file(entry) or { panic(err) }.whole() == 42
}

fn test_libraries_declared_in_included_sources_keep_their_own_resolution_context() {
	root := library_include_root()
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'parts', 'declarations.scm'), '(define-library (included) (export answer)
	 (import (scheme base) (helper)) (begin (define answer value)))') or { panic(err) }
	os.write_file(os.join_path(root, 'parts', 'helper.sld'), '(define-library (helper) (export value) (import (scheme base)) (begin (define value 42)))') or { panic(err) }
	entry := os.join_path(root, 'entry.scm')
	os.write_file(entry, '(include "parts/declarations.scm") (import (included)) answer') or { panic(err) }
	mut vm := new()
	assert vm.eval_file(entry) or { panic(err) }.whole() == 42
}

fn test_library_included_export_and_declaration_errors_preserve_source_paths() {
	root := library_include_root()
	defer { os.rmdir_all(root) or {} }
	interface_path := os.join_path(root, 'parts', 'interface.scm')
	os.write_file(interface_path, '\n(export absent)') or { panic(err) }
	os.write_file(os.join_path(root, 'main.sld'), '(define-library (main) (include-library-declarations "parts/interface.scm"))') or { panic(err) }
	entry := os.join_path(root, 'entry.scm')
	os.write_file(entry, '(import (main))') or { panic(err) }
	mut first := new()
	if _ := first.eval_file(entry) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == interface_path && err.line == 2, err.msg()
		}
	}
	os.write_file(interface_path, '\n(display "invalid declaration")') or { panic(err) }
	mut second := new()
	if _ := second.eval_file(entry) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.source_path == interface_path && err.line == 2, err.msg()
		}
	}
}

fn test_alternate_library_declarations_and_included_macros_share_the_same_runtime() {
	root := library_include_root()
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'parts', 'interface.vile'), 'export(answer)\nimport((scheme,base))') or { panic(err) }
	os.write_file(os.join_path(root, 'parts', 'body.scm'), '(define-syntax twice (syntax-rules () ((_ x) (+ x x)))) (define answer (twice 21))') or { panic(err) }
	os.write_file(os.join_path(root, 'main.vile'), 'define-library((main,),include-library-declarations("parts/interface.vile"),include-ci("parts/body.scm"))') or { panic(err) }
	entry := os.join_path(root, 'entry.vile')
	os.write_file(entry, 'import((main,))\nanswer') or { panic(err) }
	mut vm := new()
	assert vm.eval_file(entry) or { panic(err) }.whole() == 42
}

fn test_included_declarations_retain_the_discovery_root_for_imports_and_library_requirements() {
	root := library_include_root()
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(os.join_path(root, 'pkg', 'parts')) or { panic(err) }
	os.write_file(os.join_path(root, 'pkg', 'main.sld'), '(define-library (pkg main)
	 (include-library-declarations "parts/interface.scm") (begin (define answer value)))') or { panic(err) }
	os.write_file(os.join_path(root, 'pkg', 'parts', 'interface.scm'), '(export answer) (import (scheme base))
	 (cond-expand ((library (pkg helper)) (import (pkg helper))) (else (import (missing))))') or { panic(err) }
	os.write_file(os.join_path(root, 'pkg', 'helper.sld'), '(define-library (pkg helper) (export value) (import (scheme base)) (begin (define value 42)))') or { panic(err) }
	entry := os.join_path(root, 'entry.scm')
	os.write_file(entry, '(import (pkg main)) answer') or { panic(err) }
	mut vm := new()
	assert vm.eval_file(entry) or { panic(err) }.whole() == 42
}
