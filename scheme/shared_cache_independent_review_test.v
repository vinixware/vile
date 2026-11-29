module scheme

import os
import time

fn shared_cache_review_root() string {
	root := os.join_path(os.temp_dir(), 'vile-shared-cache-review-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err.msg()) }
	return root
}

fn shared_cache_review_retains(code &Code, needle Value) bool {
	if isnil(code.graphs) || isnil(code.graphs.literals) { return false }
	for _, entry in code.graphs.literals.sources {
		for _, value in entry.values {
			if eqv(value, needle) { return true }
		}
	}
	return false
}

fn test_distinct_outer_datums_do_not_make_escaped_closures_retain_each_others_cache() {
	mut vm := new()
	vm.eval("(define (first) '#1=(first . #1#))
 (define (second) '#1=(second . #1#))") or { panic(err.msg()) }
	first := vm.lookup('first') or { panic(err.msg()) }.procedure_pointer().function.code
	second := vm.lookup('second') or { panic(err.msg()) }.procedure_pointer().function.code
	first_value := vm.eval('(first)') or { panic(err.msg()) }
	second_value := vm.eval('(second)') or { panic(err.msg()) }
	// Observe retained payloads, permitting a future implementation to release
	// an unneeded completed cache altogether rather than keeping a distinct one.
	assert !shared_cache_review_retains(first, second_value)
	assert !shared_cache_review_retains(second, first_value)
	assert vm.eval('(eq? (first) (cdr (first)))') or { panic(err.msg()) }.is_true()
	assert vm.eval('(eq? (second) (cdr (second)))') or { panic(err.msg()) }.is_true()
}

fn test_independent_library_datums_in_one_discovered_file_have_separate_literal_caches() {
	root := shared_cache_review_root()
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(os.join_path(root, 'cache')) or { panic(err.msg()) }
	os.write_file(os.join_path(root, 'cache', 'first.sld'), "(define-library (cache first)
 (export get) (import (scheme base)) (begin (define (get) '#1=(first . #1#))))
 (define-library (cache second)
 (export get) (import (scheme base)) (begin (define (get) '#1=(second . #1#))))") or { panic(err.msg()) }
	mut vm := new()
	vm.add_library_path(root) or { panic(err.msg()) }
	vm.eval('(import (prefix (cache first) f/) (prefix (cache second) s/))') or { panic(err.msg()) }
	first := vm.lookup('f/get') or { panic(err.msg()) }.procedure_pointer().function.code
	second := vm.lookup('s/get') or { panic(err.msg()) }.procedure_pointer().function.code
	first_value := vm.eval('(f/get)') or { panic(err.msg()) }
	second_value := vm.eval('(s/get)') or { panic(err.msg()) }
	assert !shared_cache_review_retains(first, second_value)
	assert !shared_cache_review_retains(second, first_value)
	assert write(vm.eval('(list (car (f/get)) (car (s/get)) (eq? (f/get) (s/get)))') or { panic(err.msg()) }) or { panic(err.msg()) } == '(first second #f)'
}

fn test_separate_include_forms_do_not_collide_reused_virtual_source_ranges() {
	root := shared_cache_review_root()
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'first.scm'), "(define first '#1=(old . #1#))") or { panic(err.msg()) }
	os.write_file(os.join_path(root, 'second.scm'), "(define second '#1=(new . #1#))") or { panic(err.msg()) }
	entry := os.join_path(root, 'main.scm')
	os.write_file(entry, '(begin (define anchor \'#1=(anchor))
 (include "first.scm") (include "second.scm")
 (list (car first) (car second) (eq? first second)
  (eq? first (cdr first)) (eq? second (cdr second))))') or { panic(err.msg()) }
	mut vm := new()
	actual := write(vm.eval_file(entry) or { panic(err.msg()) }) or { panic(err.msg()) }
	assert actual == '(old new #f #t #t)', actual
}

fn test_one_outer_datum_keeps_shared_literals_across_continuation_replay_and_late_library_init() {
	mut vm := new()
	value := vm.eval("(begin
 (define saved #f) (define original '#1=(leaf . #1#))
 (call/cc (lambda (k) (set! saved k) 0))
 (begin (define replay '#1#))
 (define (get) '#1#)
 (eq? original replay))") or { panic(err.msg()) }
	assert value.is_true()
	for _ in 0 .. 3 {
		gc_collect()
		assert vm.eval('(saved 0)') or { panic(err.msg()) }.is_true()
		assert vm.eval('(eq? original (get))') or { panic(err.msg()) }.is_true()
	}
	mut later := new()
	later.eval("(begin
 (define original '#1=(late . #1#))
 (define-library (cache delayed) (export datum) (import (scheme base))
  (begin (define datum '#1#))))") or { panic(err.msg()) }
	for _ in 0 .. 3 { gc_collect() }
	assert later.eval('(import (cache delayed)) (eq? original datum)') or { panic(err.msg()) }.is_true()
	assert later.eval('(eq? datum (cdr datum))') or { panic(err.msg()) }.is_true()
}

fn test_failed_graph_materialization_preserves_previously_published_shared_children() {
	mut vm := new()
	value := vm.eval("(begin
 (define good '#2=(valid . #2#))
 (if #f '#1=(#2# #u8(256)) #t)
 (begin (define again '#2#))
 (list (eq? good again) (eq? again (cdr again)) (car again)))") or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(#t #t valid)'
	if _ := vm.eval("(begin
 (define other '#2=(valid . #2#))
 (if #f '#1=(#2# #u8(256)) #t)
 '#1#)") {
		assert false
	} else {
		assert err is EvalError, err.msg()
	}
	assert vm.active.len == 0
	assert vm.eval('(eq? other (cdr other))') or { panic(err.msg()) }.is_true()
}
