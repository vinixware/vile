module scheme

import arena
import os
import time

fn graph_syntax_value(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}\n${err}') }
}

fn test_staged_begin_body_and_feature_cycles_are_located_errors_and_leave_vm_usable() {
	mut vm := new_with_options(Options{ max_steps: 2000, max_expansions: 1000, max_frames: 64 }) or { panic(err) }
	for source in [
		'#1=(begin #1#)',
		'#1=(begin (begin #1#))',
		'((lambda () #1=(begin #1#)))',
		'((lambda () #1=(cond-expand (else #1#))))',
		'#1=(cond-expand (else #1#))',
		'(cond-expand (#1=(not #1#) 1) (else 2))',
		'(define-library (reader cyclic) #1=(cond-expand (else #1#)))',
	] {
		if _ := vm.eval('\n' + source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
			assert err.msg().contains('circular syntax'), '${source}: ${err}'
			if err is EvalError {
				assert err.line >= 2 && err.column >= 1, err.msg()
			}
		}
		assert vm.active.len == 0
		assert graph_syntax_value(mut vm, '(+ 20 22)').whole() == 42
	}
}

fn test_generated_staged_graph_identity_survives_import_and_allows_shared_groups() {
	mut vm := new_with_options(Options{ max_steps: 2000, max_expansions: 1000 }) or { panic(err) }
	graph_syntax_value(mut vm, "(define body (list 'begin #f)) (set-car! (cdr body) body)")
	if _ := vm.eval('(eval body (interaction-environment))') {
		assert false
	} else {
		assert err.msg().contains('circular syntax'), err.msg()
	}
	// Every imported subtree starts its own compact generated arena. Detached
	// identity must distinguish those local IDs from the enclosing begin's IDs.
	assert graph_syntax_value(mut vm, "(define count 0)
 (define chunk (list 'begin '(set! count (+ count 1))))
 (eval (list 'begin chunk chunk 'count) (interaction-environment))").whole() == 2
	assert graph_syntax_value(mut vm, '(begin #1=(begin (set! count (+ count 1))) #1# count)').whole() == 4
	assert graph_syntax_value(mut vm, '(let ((n 0)) #1=(begin (set! n (+ n 1))) #1# n)').whole() == 2
}

fn test_actual_macro_bindings_can_discard_graphs_before_executable_cycle_checks() {
	mut vm := new()
	assert graph_syntax_value(mut vm, '(define-syntax discard (syntax-rules () ((_ . ignored) 42)))
 (discard #1=(begin #1#))').whole() == 42
	// Expansion is staged: this definition changes the next occurrence from a
	// begin group into a macro invocation that ignores its captured graph.
	assert graph_syntax_value(mut vm, '#1=(begin
 (define-syntax begin (syntax-rules () ((_ . ignored) 43))) #1#)').whole() == 43
}

fn test_quasiquote_rejects_circular_templates_but_preserves_shared_data_and_unquotes() {
	mut vm := new()
	for source in ['`#1=(1 . #1#)', '`#1=#(#1#)', '`#1=(quasiquote #1#)',
		'(let ((x 42)) `#1=(,x . #1#))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('circular quasiquote'), '${source}: ${err}'
		}
		assert graph_syntax_value(mut vm, '42').whole() == 42
	}
	assert graph_syntax_value(mut vm, '(let ((v `(#1=(1 2) #1#))) (eq? (car v) (cadr v)))').is_true()
	assert graph_syntax_value(mut vm, '(let ((v `(,(quote #1=(1 . #1#)))))
 (eq? (car v) (cdr (car v))))').is_true()
	assert graph_syntax_value(mut vm, "(let ((quasiquote (lambda (v) v)))
 (let ((v (quasiquote '#1=(a . #1#)))) (eq? v (cdr v))))").is_true()
}

fn test_library_staging_and_library_discovery_keep_reader_graph_safety() {
	mut vm := new()
	assert graph_syntax_value(mut vm, "(define-library (reader graph)
 (export datum) (import (scheme base)) (begin (define datum '#1=(leaf . #1#))))
 (import (reader graph)) (eq? datum (cdr datum))").is_true()
	dir := os.join_path(os.temp_dir(), 'vile-graph-library-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(os.join_path(dir, 'reader')) or { panic(err) }
	defer { os.rmdir_all(dir) or {} }
	os.write_file(os.join_path(dir, 'reader', 'bad.sld'), '#1=(define-library (reader bad) . #1#)') or { panic(err) }
	vm.add_library_path(dir) or { panic(err) }
	assert graph_syntax_value(mut vm, '(cond-expand ((library (reader bad)) #f) (else #t))').is_true()
	// Includes can switch graph tracking on in the middle of an unlabelled
	// body/declaration walk; its existing cursor stack must remain aligned.
	cycle := os.join_path(dir, 'body.scm')
	declarations := os.join_path(dir, 'declarations.scm')
	os.write_file(cycle, '#1=(begin #1#)') or { panic(err) }
	os.write_file(declarations, '#1=(cond-expand (else #1#))') or { panic(err) }
	for source in ['(let () (include "${cycle}"))',
		'(define-library (reader included) (include-library-declarations "${declarations}"))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('circular syntax'), err.msg()
		}
	}
}

fn test_quasiquote_graph_scratch_is_released_before_published_values_escape() {
	mut region := arena.new(chunk_size: 1024 * 1024)
	region.push()
	mut vm := new()
	value := graph_syntax_value(mut vm, '(let ((x 42)) `(#1=(,x "kept") #1#))')
	assert region.owns(value.pointer())
	assert region.owns(value.pair_pointer().car.pointer())
	assert value.pair_pointer().car.pair_pointer().car.whole() == 42
	// Both appearances are active template occurrences; each owns valid storage.
	gc_collect()
	text := write(value) or { panic(err) }
	region.pop()
	owned := text.clone()
	region.free()
	assert owned == '((42 "kept") (42 "kept"))'
	unsafe { owned.free() }
}

fn test_failed_graph_literals_do_not_publish_partial_cached_placeholders() {
	mut vm := new()
	// Both occurrences refer to one labelled graph. The inactive branch is
	// compiled first; its failure must not turn the active one into an empty pair.
	for source in ["(if #f '#1=(#u8(256)) '#1#)", "(if #f '#1=#(#u8(1.0)) '#1#)",
		"(if #f '#1=(#2=(ok) #u8(-1)) '#1#)"] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains(if source.contains('1.0') { 'integer' } else { 'byte' }), err.msg()
		}
		assert vm.active.len == 0
		assert graph_syntax_value(mut vm, '42').whole() == 42
	}
}

fn test_eval_generated_libraries_preserve_pair_and_vector_graphs_without_reader_labels() {
	for vector_cycle in [false, true] {
		mut vm := new_with_options(Options{ max_steps: 2000 }) or { panic(err.msg()) }
		make_data := if vector_cycle {
			'(define data (vector #f)) (vector-set! data 0 data)'
		} else {
			"(define data (cons 'leaf '())) (set-cdr! data data)"
		}
		vm.eval(make_data) or { panic(err.msg()) }
		vm.eval("(eval (list 'define-library '(generated graph) '(export result) '(import (scheme base))
   (list 'begin (list 'define 'result (list 'quote data)))) (interaction-environment))") or { panic(err.msg()) }
		vm.eval('(import (generated graph))') or { panic(err.msg()) }
		expression := if vector_cycle {
			'(eq? result (vector-ref result 0))'
		} else {
			'(eq? result (cdr result))'
		}
		assert vm.eval(expression) or { panic(err.msg()) }.is_true()
		// A library publishes a literal snapshot rather than the mutable input graph.
		assert !eqv(vm.lookup('data') or { panic(err.msg()) }, vm.lookup('result') or { panic(err.msg()) })
	}
}

fn test_eval_generated_library_rejects_executable_cycles_and_recovers() {
	mut vm := new_with_options(Options{ max_steps: 2000, max_frames: 64 }) or { panic(err.msg()) }
	vm.eval("(define form (list 'begin #f)) (set-car! (cdr form) form)
  (eval (list 'define-library '(generated circular) '(import (scheme base))
   (list 'begin form)) (interaction-environment))") or { panic(err.msg()) }
	if _ := vm.eval('(import (generated circular))') {
		assert false
	} else {
		assert err.msg().contains('circular syntax'), err.msg()
	}
	assert vm.active.len == 0
	assert vm.eval('(+ 20 22)') or { panic(err.msg()) }.whole() == 42
}
