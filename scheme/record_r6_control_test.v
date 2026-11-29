module scheme

import context
import os
import reader
import time

fn record_r6_control_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_r6_protocol_callback_errors_exit_and_emergency_cleanup() {
	root := os.join_path(os.temp_dir(), 'vile-r6-record-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'record.txt')
	for emergency in [false, true] {
		mut vm := new()
		exit := if emergency { 'emergency-exit' } else { 'exit' }
		source := '(define port #f) (define mark 0)
   (call-with-output-file "${path}" (lambda(p)(set! port p)
    (dynamic-wind (lambda()(set! mark 1))
     (lambda()(define-record-type t (protocol (lambda(p)(${exit} 7)))))
     (lambda()(set! mark 2)))))'
		if _ := vm.eval(source) {
			assert false
		} else {
			assert err is ExitRequest, err.msg()
			if err is ExitRequest {
				assert err.status == 7 && err.emergency == emergency
			}
		}
		assert record_r6_control_text(mut vm, '(list (output-port-open? port) mark)') == if emergency {
			'(#f 1)'
		} else {
			'(#f 2)'
		}
		assert vm.active.len == 0
		os.rm(path) or { panic(err) }
	}
	mut vm := new()
	for source in ['(define-record-type t (protocol (lambda(p)42)))',
		'(define-record-type t (protocol (lambda(p)(values p p))))',
		'(define-record-type t (protocol (lambda(p)(/ 1 0))))',
		'(define-record-type t (fields x)) (make-t)', '(define-record-type t (fields x)) (make-t 1 2)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
		assert record_r6_control_text(mut vm, '(+ 20 22)') == '42'
	}
}

fn test_r6_capture_during_protocol_preparation_replays_definition_without_reinvoking_protocol() {
	mut vm := new()
	assert record_r6_control_text(mut vm, '(define saved #f) (define calls 0)
  (define-record-type t (fields x)
   (protocol (lambda(p)(set! calls (+ calls 1)) (call/cc(lambda(k)(set! saved k)p)))))
  (define first (make-t 20)) (list (t-x first) calls)') == '(20 1)'
	for _ in 0 .. 3 {
		gc_collect()
		// The continuation resumes at the protocol return: the replacement constructor
		// is committed and later source forms replay, without restarting the callback.
		assert record_r6_control_text(mut vm, '(saved (lambda(x) first))') == '(20 1)'
	}
	assert vm.active.len == 0
}

fn test_r6_protocol_native_capture_reentry_and_tail_constructor_recursion() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 12 }) or { panic(err) }
	vm.register('host-prepare', fn (mut vm VM, args []Value) !Value {
		vm.define('host-p', args[0])!
		return vm.eval('(call/cc(lambda(k)(set! saved k)host-p))')
	}) or { panic(err) }
	assert record_r6_control_text(mut vm, '(define saved #f)
  (define-record-type t (fields x) (protocol host-prepare))
  (define first (make-t 42)) (t-x first)') == '42'
	// A completed native entry resumes at its own existing VM boundary.
	resumed := vm.eval('(saved (lambda(x)first))') or { panic(err) }
	assert resumed.tag == .procedure
	assert eqv(vm.call(resumed, [integer(0)]) or { panic(err) }, vm.lookup('first') or { panic(err) })
	assert record_r6_control_text(mut vm, '(define-record-type recursive (fields x)
  (protocol(lambda(p)(letrec((run(lambda(n)(if (= n 0)(p 42)(run (- n 1))))))run))))
  (recursive-x (make-recursive 100000))') == '42'
	assert vm.active.len == 0
}

fn test_r6_protocol_callbacks_share_instruction_limits() {
	mut vm := new_with_options(Options{ max_steps: 180 }) or { panic(err) }
	if _ := vm.eval('(define-record-type t (protocol(lambda(p)(let loop()(loop)))))') {
		assert false
	} else {
		assert err.msg().contains('step limit'), err.msg()
	}
	assert vm.active.len == 0
	assert record_r6_control_text(mut vm, '(+ 20 22)') == '42'
}

fn test_r6_protocol_cancellation_closes_managed_files_without_running_after_thunks() {
	root := os.join_path(os.temp_dir(), 'vile-r6-cancel-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'record.txt')
	mut background := context.background()
	mut ctx, cancel := context.with_cancel(mut background)
	defer { cancel() }
	mut vm := new()
	vm.register('cancel-protocol', fn [cancel] (mut _vm VM, _args []Value) !Value {
		cancel()
		return integer(0)
	}) or { panic(err) }
	vm.define('path', string_value(path)) or { panic(err) }
	if _ := vm.with_context(mut ctx, fn (mut vm VM) !Value {
		return vm.eval('(define port #f) (define mark 0)
   (call-with-output-file path(lambda(p)(set! port p)
    (dynamic-wind (lambda()(set! mark 1))
     (lambda()(define-record-type t(protocol cancel-protocol)))
     (lambda()(set! mark 2)))))')
	}) {
		assert false
	} else {
		assert err is CancellationRequest, err.msg()
	}
	assert vm.active.len == 0
	assert record_r6_control_text(mut vm, '(list (output-port-open? port) mark)') == '(#f 1)'
}

fn test_r6_anonymous_uids_survive_plain_source_recompilation_and_compiled_replay() {
	for wrapper in ['', 'begin', 'begin begin'] {
		mut vm := new()
		parts := wrapper.split(' ')
		mut prefix := ''
		mut suffix := ''
		for part in parts {
			if part != '' {
				prefix += '(begin '
				suffix += ')'
			}
		}
		first := vm.eval('(define saved #f) (call/cc(lambda(k)(set! saved k)0))
   ${prefix}(define-record-type t (nongenerative) (fields x))${suffix}
   (record-type-descriptor t)') or { panic(err) }
		for _ in 0 .. 3 {
			gc_collect()
			resumed := vm.eval('(saved 0)') or { panic(err) }
			assert eqv(first, resumed), wrapper
		}
	}
	mut vm := new()
	assert record_r6_control_text(mut vm, '(define saved #f)
  (define (factory) (call/cc(lambda(k)(set! saved k)0))
   (define-record-type t(nongenerative)(fields x)) (record-type-descriptor t))
  (define original(factory)) (eq? original(factory))') == '#t'
	assert record_r6_control_text(mut vm, '(eq? original(saved 0))') == '#t'
}

fn test_r6_genuine_macro_reexpansions_get_fresh_automatic_uids_and_stable_explicit_uids() {
	for wrapper in ['', 'begin', 'begin begin'] {
		mut vm := new()
		mut prefix := ''
		mut suffix := ''
		for part in wrapper.split(' ') {
			if part != '' {
				prefix += '(begin '
				suffix += ')'
			}
		}
		first := vm.eval('(define-syntax build (syntax-rules () ((_ auto explicit)
    (begin ' + prefix + '(define-record-type auto(nongenerative)(fields x))' + suffix + '
     (define-record-type explicit(nongenerative stable-source-uid)(fields x))))))
   (define saved #f) (call/cc(lambda(k)(set! saved k)0)) (build auto explicit)
   (list(record-type-descriptor auto)(record-type-descriptor explicit))') or { panic(err) }.list_items() or { panic(err) }
		second := vm.eval('(saved 0)') or { panic(err) }.list_items() or { panic(err) }
		assert !eqv(first[0], second[0])
		assert eqv(first[1], second[1])
	}
	// Capturing after expansion, inside a staged expanded begin, keeps both
	// occurrences distinct and stable without re-expanding the outer macro.
	mut vm := new()
	first := vm.eval('(define saved #f)
  (define-syntax build (syntax-rules () ((_)
   (begin (call/cc(lambda(k)(set! saved k)0))
    (begin(define-record-type a(nongenerative)(fields x)))
    (begin(define-record-type b(nongenerative)(fields x)))
    (list(record-type-descriptor a)(record-type-descriptor b)))))) (build)') or { panic(err) }.list_items() or { panic(err) }
	second := vm.eval('(saved 0)') or { panic(err) }.list_items() or { panic(err) }
	assert !eqv(first[0], first[1])
	assert eqv(first[0], second[0]) && eqv(first[1], second[1])
}

fn test_r6_anonymous_uids_in_distinct_included_documents_keep_virtual_occurrence_identity() {
	root := os.join_path(os.temp_dir(), 'vile-record-uids-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err.msg()) }
	defer { os.rmdir_all(root) or {} }
	a := '(call/cc(lambda(k)(set! saved-a k)0)) (define-record-type a(nongenerative)(fields x))'
	b := '(call/cc(lambda(k)(set! saved-b k)0)) (define-record-type b(nongenerative)(fields x))'
	first_doc := reader.read_all(a) or { panic(err.msg()) }
	second_doc := reader.read_all(b) or { panic(err.msg()) }
	// Equal local indexes exercise SourceDocuments' disjoint virtual ranges.
	assert first_doc.forms[1] == second_doc.forms[1]
	first_path := os.join_path(root, 'a.scm')
	second_path := os.join_path(root, 'b.scm')
	os.write_file(first_path, a) or { panic(err.msg()) }
	os.write_file(second_path, b) or { panic(err.msg()) }
	mut vm := new()
	original := vm.eval('(define saved-a #f)(define saved-b #f)
  (include "${first_path}" "${second_path}")
  (list(record-type-descriptor a)(record-type-descriptor b))') or { panic(err.msg()) }.list_items() or { panic(err.msg()) }
	assert !eqv(original[0], original[1])
	// The include has already expanded before the capture inside its first file.
	// Replaying its remaining driver stages must reuse both exact occurrences.
	for _ in 0 .. 3 {
		gc_collect()
		replay := vm.eval('(saved-a 0)') or { panic(err.msg()) }.list_items() or { panic(err.msg()) }
		assert eqv(original[0], replay[0]) && eqv(original[1], replay[1])
	}
	assert vm.active.len == 0
}
