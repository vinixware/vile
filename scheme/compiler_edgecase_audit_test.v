module scheme

import arena
import os
import reader
import time

fn compiler_edge_error(mut vm VM, source string) EvalError {
	if _ := vm.eval(source) {
		assert false, source
	} else {
		assert err is EvalError, err.msg()
		if err is EvalError { return err }
	}
	return EvalError{}
}

fn test_import_set_diagnostics_show_public_empty_nul_and_case_sensitive_names() {
	for spelling, expected in {
		'||':              '||'
		r'|\x0;x|':        r'|\x0;x|'
		r'|\x0;source/x|': r'|\x0;source/x|'
		'MiXeD':           'MiXeD'
		'|two words|':     '|two words|'
	} {
		for form in ['(only (scheme base) ${spelling})', '(except (scheme base) ${spelling})',
			'(rename (scheme base) (${spelling} renamed))'] {
			mut vm := new()
			err := compiler_edge_error(mut vm, '#!no-fold-case (import ${form})')
			assert err.message == 'import set has no identifier ${expected}', err.message
			assert !err.message.contains('\x00')
			assert vm.active.len == 0
			assert vm.eval('42') or { panic(err.msg()) }.whole() == 42
		}
		mut vm := new()
		err := compiler_edge_error(mut vm, '#!no-fold-case
 (import (rename (scheme base) (${spelling} first) (${spelling} second)))')
		assert err.message == 'duplicate import rename for ${expected}', err.message
	}
}

fn test_library_collision_export_and_namespace_diagnostics_do_not_leak_encoded_keys() {
	for spelling, expected in {
		'||':       '||'
		r'|\x0;x|': r'|\x0;x|'
		'MiXeD':    'MiXeD'
	} {
		declaration := '#!no-fold-case
 (define-library (edge first) (export ${spelling}) (import (scheme base))
  (begin (define ${spelling} 20)))'
		mut vm := new()
		vm.eval(declaration) or { panic(err.msg()) }
		err := compiler_edge_error(mut vm, '#!no-fold-case
 (define-library (edge second) (export ${spelling}) (import (scheme base))
  (begin (define ${spelling} 22)))
 (import (edge first) (edge second))')
		assert err.message == 'conflicting imports for ${expected}', err.message
		assert !err.message.contains('\x00')
		if _ := vm.lookup(spelling, fold_case: false) {
			assert false
		}
		assert vm.active.len == 0
		space := vm.new_environment() or { panic(err.msg()) }
		vm.define_in(space, spelling, integer(7), fold_case: false) or { panic(err.msg()) }
		if _ := vm.eval_in('(import (edge first))', space) {
			assert false
		} else {
			assert err is EvalError
			if err is EvalError {
				assert err.message == 'import conflicts with existing binding ${expected}', err.message
			}
		}
		assert vm.lookup_in(space, spelling, fold_case: false) or { panic(err.msg()) }.whole() == 7
		mut missing := new()
		export_error := compiler_edge_error(mut missing, '#!no-fold-case
 (define-library (edge missing) (export ${spelling}) (import (scheme base)))
 (import (edge missing))')
		assert export_error.message == 'library (edge missing) exports unbound identifier ${expected}', export_error.message
		assert !export_error.message.contains('\x00')
		assert missing.eval('42') or { panic(err.msg()) }.whole() == 42
	}
}

fn test_missing_library_diagnostics_preserve_empty_and_control_character_name_parts() {
	for spelling, expected in {
		'||':             '||'
		r'|\x0;library|': r'|\x0;library|'
		'|two words|':    '|two words|'
		'MiXeD':          'MiXeD'
	} {
		mut vm := new()
		err := compiler_edge_error(mut vm, '#!no-fold-case (import (${spelling} 17))')
		assert err.message == 'library not found: (${expected} 17)', err.message
		assert !err.message.contains('\x00')
	}
}

fn test_imported_macro_literals_keep_identity_through_nested_empty_and_nul_renames() {
	mut vm := new()
	value := vm.eval(r'#!no-fold-case
 (define-library (edge literals)
  (export || |\x0;source/x| classify next!)
  (import (scheme base))
  (begin (define || 20) (define |\x0;source/x| 22)
   (define (next!) (set! || (+ || 1)) ||)
   (define-syntax classify (syntax-rules (|| |\x0;source/x|)
    ((_ ||) 1) ((_ |\x0;source/x|) 2) ((_ other) 3)))))
 (import (rename (prefix (only (edge literals) || |\x0;source/x| classify next!) p/)
  (p/ Empty) (|p/\x0;source/x| Nul) (p/classify Which) (p/next! Next)))
 (list (Which Empty) (Which Nul) (let ((Empty 0)) (Which Empty)) (Next) Empty Nul)') or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(1 2 3 21 21 22)'
}

fn test_datum_label_identity_survives_staged_begins_for_compound_and_scalar_literals() {
	for literal in ['(leaf)', '(leaf . #1#)', '#(#1#)', '"same"', '#u8(0 255)'] {
		for nested in [false, true] {
			mut vm := new()
			first := "(define first '#1=${literal})"
			second := "(define second '#1#)"
			source := if nested {
				'(begin (begin ${first}) (begin (begin ${second})) (eq? first second))'
			} else {
				'(begin ${first} ${second} (eq? first second))'
			}
			assert vm.eval(source) or { panic(err.msg()) }.is_true(), source
		}
	}
}

fn test_generated_staged_literals_use_detached_coordinates_and_separate_driver_caches() {
	mut vm := new()
	value := vm.eval("(define p (cons 1 '())) (set-cdr! p p)
 (define q (cons 2 '())) (set-cdr! q q)
 (eval (list 'begin (list 'define 'a (list 'quote p))
  (list 'begin (list 'define 'b (list 'quote p)) (list 'define 'c (list 'quote q))))
  (interaction-environment))
 (list (eq? a b) (eq? a c) (eq? a (cdr a)) (eq? c (cdr c)) (car a) (car c))") or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(#t #f #t #t 1 2)'
	vm.eval("(begin (define earlier '#1=(old)) (define earlier-alias '#1#))") or { panic(err.msg()) }
	vm.eval("(begin (define later '#1=(new)) (define later-alias '#1#))") or { panic(err.msg()) }
	assert write(vm.eval('(list (eq? earlier earlier-alias) (eq? later later-alias) (eq? earlier later) earlier later)') or { panic(err.msg()) }) or { panic(err.msg()) } == '(#t #t #f (old) (new))'
}

fn test_shared_literals_cross_library_declaration_and_initializer_handoffs() {
	mut vm := new()
	value := vm.eval("(begin
 (define root '#1=(leaf . #1#))
 (define-library (edge left) (export datum) (import (scheme base)) (begin (define datum '#1#)))
 (define-library (edge right) (export datum) (import (scheme base)) (begin (define datum '#1#)))
 (import (prefix (edge left) left/) (prefix (edge right) right/))
 (list (eq? root left/datum) (eq? left/datum right/datum) (eq? root (cdr root))))") or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(#t #t #t)'
}

fn test_macro_generated_libraries_preserve_captured_mutual_graphs_and_private_names() {
	mut vm := new()
	value := vm.eval("(define hidden 7)
 (define-syntax publish (syntax-rules () ((_ public payload)
  (define-library (edge generated) (export public) (import (scheme base))
   (begin (define hidden 99) (define (public) (quote payload)))))))
 (define p (cons #f '())) (define v (vector p)) (set-car! p v)
 (eval (list 'publish 'answer p) (interaction-environment))
 (import (edge generated))
 (define result (answer))
 (list hidden (eq? result (vector-ref (car result) 0)) (eq? result (answer)) (eq? result p))") or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(7 #t #t #f)'
}

fn test_shared_cache_does_not_publish_failed_graphs_across_staged_forms() {
	mut vm := new()
	for source in ["(begin (if #f '#1=(#u8(256)) #t) '#1#)",
		"(begin (if #f '#1=#(#u8(1.0)) #t) (begin '#1#))"] {
		err := compiler_edge_error(mut vm, source)
		assert err.message.contains('byte') || err.message.contains('integer'), err.message
		assert vm.active.len == 0
		assert vm.eval('42') or { panic(err.msg()) }.whole() == 42
	}
	assert write(vm.eval("(begin (if #f '#1=(#2=(valid) #u8(-1)) #t) '#2#)") or { panic(err.msg()) }) or { panic(err.msg()) } == '(valid)'
}

fn test_prepared_source_graph_cache_lookups_allocate_no_operation_storage() {
	mut region := arena.new()
	region.push()
	mut vm := new()
	doc := reader.read_all('#1=(42 . #1#)') or { panic(err.msg()) }
	mut code := vm.new_code(doc, vm.next_context(), unsafe { nil }, '')
	value := code.datum(doc.forms[0]) or { panic(err.msg()) }
	before := region.used()
	for _ in 0 .. 1001 {
		cached := code.shared_graph_literal(doc.forms[0]) or { panic('missing shared literal') }
		assert eqv(cached, value)
		assert eqv(code.datum(doc.forms[0]) or { panic(err.msg()) }, value)
	}
	assert region.used() == before
	region.pop()
	region.free()
}

fn test_include_ci_directives_stay_local_and_graphs_do_not_alias_between_documents() {
	root := os.join_path(os.temp_dir(), 'vile-compiler-edge-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err.msg()) }
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'first.scm'), "#!no-fold-case (define MiXeD 20) (define first '#1=(old . #1#))") or { panic(err.msg()) }
	os.write_file(os.join_path(root, 'second.scm'), "(DEFINE MIXED 22) (define second '#1=(new . #1#))") or { panic(err.msg()) }
	entry := os.join_path(root, 'main.scm')
	os.write_file(entry, '#!no-fold-case (include-ci "first.scm" "second.scm")
 (list MiXeD mixed (eq? first (cdr first)) (eq? second (cdr second)) (eq? first second))') or { panic(err.msg()) }
	mut vm := new()
	assert write(vm.eval_file(entry) or { panic(err.msg()) }) or { panic(err.msg()) } == '(20 22 #t #t #f)'
}

fn test_port_datum_caches_remain_mutable_and_isolated_from_the_next_outer_datum() {
	mut vm := new()
	input := vm.open_input_string('(#1=(leaf . #1#) #1# #2=#u8(1 2) #2#)
 (#1=(leaf . #1#) #1# #2=#u8(1 2) #2#)') or { panic(err.msg()) }
	one := vm.read(input) or { panic(err.msg()) }
	two := vm.read(input) or { panic(err.msg()) }
	vm.define('one', one) or { panic(err.msg()) }
	vm.define('two', two) or { panic(err.msg()) }
	value := vm.eval('(list (eq? (car one) (cadr one)) (eq? (caddr one) (car (cdddr one)))
 (eq? (car two) (cadr two)) (eq? (caddr two) (car (cdddr two)))
 (eq? (car one) (car two)) (eq? (caddr one) (caddr two)))') or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(#t #t #t #t #f #f)'
	vm.eval("(set-car! (car one) 'changed) (bytevector-u8-set! (caddr one) 0 99)") or { panic(err.msg()) }
	assert write(vm.eval('(list (car (cadr one)) (bytevector-u8-ref (car (cdddr one)) 0)
 (car (car two)) (bytevector-u8-ref (caddr two) 0))') or { panic(err.msg()) }) or { panic(err.msg()) } == '(changed 99 leaf 1)'
}

fn test_labelled_included_library_declaration_begins_keep_one_literal_identity() {
	root := os.join_path(os.temp_dir(), 'vile-cache-declarations-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err.msg()) }
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'clauses.scm'), "(export first second) (import (scheme base))
 (begin (define first '#1=(leaf . #1#)) (define second '#1#))") or { panic(err.msg()) }
	os.write_file(os.join_path(root, 'main.sld'), '(define-library (main)
 (include-library-declarations "clauses.scm"))') or { panic(err.msg()) }
	entry := os.join_path(root, 'entry.scm')
	os.write_file(entry, '(import (main)) (list (eq? first second) (eq? first (cdr first)))') or { panic(err.msg()) }
	mut vm := new()
	assert write(vm.eval_file(entry) or { panic(err.msg()) }) or { panic(err.msg()) } == '(#t #t)'
}

fn test_lexical_includes_in_sibling_libraries_do_not_reuse_virtual_source_ids() {
	root := os.join_path(os.temp_dir(), 'vile-cache-lexical-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err.msg()) }
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'first.scm'), "'#1=(old . #1#)") or { panic(err.msg()) }
	os.write_file(os.join_path(root, 'second.scm'), "'#1=(new . #1#)") or { panic(err.msg()) }
	entry := os.join_path(root, 'entry.scm')
	os.write_file(entry, '(begin
 (define sentinel \'#0=(root))
 (define-library (first) (export one) (import (scheme base))
  (begin (define (one) (include "first.scm"))))
 (define-library (second) (export two) (import (scheme base))
  (begin (define (two) (include "second.scm"))))
 (import (first) (second))
 (list (car (one)) (car (two)) (eq? (one) (two))
  (eq? (one) (cdr (one))) (eq? (two) (cdr (two)))))') or { panic(err.msg()) }
	mut vm := new()
	assert write(vm.eval_file(entry) or { panic(err.msg()) }) or { panic(err.msg()) } == '(old new #f #t #t)'
}

fn test_root_driver_continuation_reentry_reuses_only_its_own_outer_form_cache() {
	mut vm := new()
	vm.eval("(define saved #f) (call/cc (lambda (k) (set! saved k) 0))
 (begin (define first '#1=(leaf . #1#)) (define second '#1#))") or { panic(err.msg()) }
	original := vm.lookup('first') or { panic(err.msg()) }
	for _ in 0 .. 3 {
		gc_collect()
		vm.eval('(saved 0)') or { panic(err.msg()) }
		assert eqv(original, vm.lookup('first') or { panic(err.msg()) })
		assert eqv(original, vm.lookup('second') or { panic(err.msg()) })
		assert vm.active.len == 0
	}
}
