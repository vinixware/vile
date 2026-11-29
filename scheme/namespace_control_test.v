module scheme

import os
import time

fn namespace_control_eval(mut vm VM, environment Value, source string) Value {
	return vm.eval_in(source, environment) or { panic('${source}: ${err}') }
}

fn namespace_control_import(mut vm VM, environment Value, names []string) {
	mut mapping := map[string]string{}
	for name in names { mapping[name] = name }
	vm.import_bindings(environment, vm.interaction_environment() or { panic(err) }, mapping) or { panic(err) }
}

fn test_namespace_continuations_preserve_original_global_locations_and_release_compiler_borrows() {
	mut vm := new()
	source := vm.new_environment() or { panic(err) }
	consumer := vm.new_environment() or { panic(err) }
	namespace_control_import(mut vm, source, ['+', 'call/cc'])
	assert namespace_control_eval(mut vm, source, '(define n 0) (define saved #f)
	 (call/cc (lambda (k) (set! saved k) 0)) (set! n (+ n 1)) n').whole() == 1
	vm.import_bindings(consumer, source, {
		'n':     'shared'
		'saved': 'resume'
	}) or { panic(err) }
	getter := namespace_control_eval(mut vm, consumer, '(lambda () shared)')
	assert isnil(getter.procedure_pointer().function.code.compiler_vm)
	assert isnil(getter.procedure_pointer().function.code.known_globals)
	continuation := vm.lookup_in(consumer, 'resume') or { panic(err) }
	captured := continuation.procedure_pointer().continuation
	assert isnil(captured.function.code.compiler_vm)
	for frame in captured.frames {
		if !isnil(frame.function.code) {
			assert isnil(frame.function.code.compiler_vm)
		}
	}
	for i in 2 .. 6 {
		gc_collect()
		assert vm.call(continuation, [integer(0)]) or { panic(err) }.whole() == i
		assert vm.call(getter, []) or { panic(err) }.whole() == i
		assert vm.lookup_in(source, 'n') or { panic(err) }.whole() == i
	}
}

fn test_namespace_entries_share_the_existing_parameter_context_on_native_reentry() {
	mut vm := new()
	vm.register('reenter', fn (mut vm VM, args []Value) !Value {
		if args.len != 1 { return failure('expected namespace') }
		return vm.eval_in('(set! x (p)) x', args[0])
	}) or { panic(err) }
	environment := vm.new_environment() or { panic(err) }
	namespace_control_import(mut vm, environment, ['make-parameter', 'reenter'])
	vm.define_in(environment, 'this', environment) or { panic(err) }
	assert namespace_control_eval(mut vm, environment, '(define x 0) (define p (make-parameter 1))
	 (parameterize ((p 42)) (reenter this))').whole() == 42
	assert namespace_control_eval(mut vm, environment, '(p)').whole() == 1
	assert vm.active.len == 0
}

fn test_namespace_eval_and_long_mutating_loops_keep_tail_space_and_budget_rules() {
	mut vm := new_with_options(Options{ max_frames: 4, max_steps: 0 }) or { panic(err) }
	environment := vm.new_environment() or { panic(err) }
	namespace_control_import(mut vm, environment, ['+', '-', '=', 'eval'])
	vm.define_in(environment, 'this', environment) or { panic(err) }
	assert namespace_control_eval(mut vm, environment, '(eval (quote (define x 0)) this)
	 (let loop ((n 100000)) (if (= n 0) x (begin (set! x (+ x 1)) (loop (- n 1)))))').whole() == 100000
	mut limited := new_with_options(Options{ max_steps: 100 }) or { panic(err) }
	space := limited.new_environment() or { panic(err) }
	if _ := limited.eval_in('(let loop () (loop))', space) {
		assert false
	} else {
		assert err.msg().contains('step limit')
	}
	assert namespace_control_eval(mut limited, space, '42').whole() == 42
}

fn test_namespace_source_entries_own_source_and_auto_detect_files_without_leaking_globals() {
	mut vm := new()
	environment := vm.new_environment() or { panic(err) }
	namespace_control_import(mut vm, environment, ['+'])
	mut source := '(define (answer) (+ 20 22))'.clone()
	vm.eval_in(source, environment) or { panic(err) }
	unsafe { source.free() }
	gc_collect()
	assert namespace_control_eval(mut vm, environment, '(answer)').whole() == 42
	assert vm.eval_alt_in('value:=answer()\nvalue', environment) or { panic(err) }.whole() == 42
	assert namespace_control_eval(mut vm, environment, 'value').whole() == 42
	if _ := vm.lookup('value') {
		assert false
	}
	root := os.join_path(os.temp_dir(), 'vile-namespace-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	for name, text in {
		'source.scm':  '(define from-file 42) from-file'
		'source.vile': 'from-file:=43\nfrom-file'
	} {
		path := os.join_path(root, name)
		os.write_file(path, text) or { panic(err) }
		expected := if name.ends_with('.scm') { 42 } else { 43 }
		assert vm.eval_file_in(path, environment) or { panic(err) }.whole() == expected
	}
	path := os.join_path(root, 'broken.scm')
	os.write_file(path, '(define x 0)\n(unknown 42)') or { panic(err) }
	if _ := vm.eval_file_in(path, environment) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.source_path == path
		}
	}
	if _ := vm.lookup('from-file') {
		assert false
	}
}

fn test_exported_macros_cannot_bypass_protection_of_their_own_imports() {
	mut vm := new()
	source := vm.new_environment() or { panic(err) }
	consumer := vm.new_environment() or { panic(err) }
	vm.import_bindings(source, vm.interaction_environment() or { panic(err) }, {
		'+': 'plus'
	}) or { panic(err) }
	namespace_control_eval(mut vm, source, '(define-syntax wrong-set (syntax-rules () ((_) (set! plus 0))))')
	vm.import_bindings(consumer, source, {
		'wrong-set': 'wrong-set'
	}) or { panic(err) }
	if _ := vm.eval_in('(wrong-set)', consumer) {
		assert false
	} else {
		assert err.msg().contains('imported binding plus'), err.msg()
	}
	assert vm.eval('(+ 20 22)') or { panic(err) }.whole() == 42
}
