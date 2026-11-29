module scheme

fn library_control_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn test_library_initializers_suspend_on_continuation_escape_and_resume_the_same_locations() {
	mut vm := new()
	library_control_eval(mut vm, '(define-library (hooks) (export saved save! leave! set-leave! count tick!)
	 (import (scheme base))
	 (begin (define saved #f) (define leave #f) (define count 0)
	  (define (save! k) (set! saved k)) (define (set-leave! k) (set! leave k))
	  (define (leave!) (leave 99)) (define (tick!) (set! count (+ count 1)))))
	 (define-library (main) (export answer) (import (scheme base) (hooks))
	 (begin (tick!) (call/cc (lambda (k) (save! k) (leave!))) (define answer 42)))
	 (import (hooks))')
	assert library_control_eval(mut vm, "(call/cc (lambda (exit) (set-leave! exit)
	 (eval '(import (main)) (interaction-environment))))").whole() == 99
	assert library_control_eval(mut vm, 'count').whole() == 1
	mut suspended := 0
	for _, instance in vm.libraries.entries {
		if instance.status == .suspended { suspended++ }
		assert instance.active == 0
	}
	assert suspended == 1
	if _ := vm.eval('(import (main))') {
		assert false
	} else {
		assert err.msg().contains('initialization is suspended'), err.msg()
	}
	continuation := vm.lookup('saved') or { panic(err) }
	captured := continuation.procedure_pointer().continuation
	assert isnil(captured.function.code.compiler_vm) && isnil(captured.function.code.known_globals)
	for frame in captured.frames {
		if !isnil(frame.function.code) {
			assert isnil(frame.function.code.compiler_vm) && isnil(frame.function.code.known_globals)
		}
	}
	for _ in 0 .. 3 {
		gc_collect()
		vm.call(continuation, [integer(0)]) or { panic(err) }
		assert library_control_eval(mut vm, 'answer').whole() == 42
		assert library_control_eval(mut vm, 'count').whole() == 1
		for _, instance in vm.libraries.entries {
			assert instance.status == .ready && instance.active == 0
			assert isnil(instance.declaration) && instance.initializer.tag == .unspecified
		}
	}
}

fn test_import_based_environments_keep_library_private_macros_and_continuations() {
	mut vm := new()
	library_control_eval(mut vm, '(define-library (counter) (export next count) (import (scheme base))
	 (begin (define count 40)
	  (define-syntax next (syntax-rules () ((_) (begin (set! count (+ count 1)) count))))))
	 (define e (environment (quote (counter))))')
	assert library_control_eval(mut vm, "(eval '(next) e)").whole() == 41
	assert library_control_eval(mut vm, "(eval '(next) e)").whole() == 42
	if _ := vm.eval("(eval '(set! count 0) e)") {
		assert false
	} else {
		assert err.msg().contains('unbound variable set!'), err.msg()
	}
	assert library_control_eval(mut vm, '(import (counter)) count').whole() == 42
}

fn test_library_instruction_failure_cleans_private_context_without_poisoning_the_vm() {
	mut vm := new_with_options(Options{ max_steps: 350 }) or { panic(err) }
	library_control_eval(mut vm, '(define-library (forever) (import (scheme base)) (begin (let loop () (loop))))')
	if _ := vm.eval('(import (forever))') {
		assert false
	} else {
		assert err.msg().contains('step limit'), err.msg()
	}
	assert vm.active.len == 0
	mut failed := 0
	for _, instance in vm.libraries.entries {
		if instance.status == .failed { failed++ }
		assert instance.active == 0
	}
	assert failed == 1
	assert library_control_eval(mut vm, '(+ 20 22)').whole() == 42
	if _ := vm.eval('(import (forever))') {
		assert false
	} else {
		assert err.msg().contains('previously failed')
	}
}

fn test_native_reentry_can_observe_in_progress_initialization_without_abandoning_its_parent() {
	mut vm := new()
	vm.register('native', fn (mut vm VM, _args []Value) !Value {
		if _ := vm.eval('(import (main))') {
			return failure('unexpected successful recursive import')
		} else {
			if !err.msg().contains('already in progress') { return err }
		}
		return integer(42)
	}) or { panic(err) }
	library_control_eval(mut vm, '(define-library (hooks) (export configure! run) (import (scheme base))
	 (begin (define callback #f) (define (configure! f) (set! callback f)) (define (run) (callback))))
	 (define-library (main) (export answer) (import (scheme base) (hooks)) (begin (define answer (run))))
	 (import (hooks)) (configure! native)')
	assert library_control_eval(mut vm, '(import (main)) answer').whole() == 42
	for _, instance in vm.libraries.entries {
		assert instance.status == .ready && instance.active == 0
	}
	assert vm.active.len == 0
}

fn test_library_cycles_are_rejected_before_initialization_and_deep_dependencies_use_bounded_frames() {
	mut cyclic := new()
	library_control_eval(mut cyclic, '(define-library (a) (import (b))) (define-library (b) (import (a)))')
	if _ := cyclic.eval('(import (a))') {
		assert false
	} else {
		assert err.msg().contains('cyclic library dependency'), err.msg()
	}
	for _, instance in cyclic.libraries.entries {
		assert instance.status == .registered && instance.active == 0
	}
	assert library_control_eval(mut cyclic, '42').whole() == 42
	mut vm := new_with_options(Options{ max_frames: 12, max_steps: 0 }) or { panic(err) }
	library_control_eval(mut vm, '(define-library (link 0) (export n) (import (scheme base)) (begin (define n 0)))')
	for i in 1 .. 129 {
		library_control_eval(mut vm, '(define-library (link ${i}) (export n)
		 (import (scheme base) (rename (link ${i - 1}) (n previous)))
		 (begin (define n (+ previous 1))))')
	}
	assert library_control_eval(mut vm, '(import (link 128)) n').whole() == 128
	for _, instance in vm.libraries.entries {
		assert instance.status == .ready && instance.active == 0
	}
}

fn test_a_saved_initializer_continuation_can_resume_after_a_host_error() {
	mut vm := new()
	library_control_eval(mut vm, '(define-library (hooks) (export saved save!) (import (scheme base))
	 (begin (define saved #f) (define (save! k) (set! saved k))))
	 (define-library (recoverable) (export answer) (import (scheme base) (hooks))
	 (begin (if (call/cc (lambda (k) (save! k) #t)) (car 1) 0) (define answer 42)))
	 (import (hooks))')
	if _ := vm.eval('(import (recoverable))') {
		assert false
	}
	gc_collect()
	vm.call(vm.lookup('saved') or { panic(err) }, [boolean(false)]) or { panic(err) }
	assert library_control_eval(mut vm, 'answer').whole() == 42
	for _, instance in vm.libraries.entries {
		assert instance.status == .ready && instance.active == 0
	}
}

fn test_library_initializers_inherit_the_callers_dynamic_parameter_bindings() {
	mut vm := new()
	library_control_eval(mut vm, '(define-library (settings) (export p) (import (scheme base)) (begin (define p (make-parameter 1))))
	 (define-library (snapshot) (export captured) (import (scheme base) (settings)) (begin (define captured (p))))
	 (import (settings))')
	library_control_eval(mut vm, "(define e (parameterize ((p 42)) (environment '(snapshot))))")
	assert library_control_eval(mut vm, "(eval 'captured e)").whole() == 42
	assert library_control_eval(mut vm, '(p)').whole() == 1
}

fn test_queued_library_initializers_recheck_state_after_native_reentry() {
	mut vm := new()
	vm.register('initialize-a', fn (mut vm VM, _args []Value) !Value {
		return vm.eval('(import (a))')
	}) or { panic(err) }
	library_control_eval(mut vm, '(define-library (hooks) (export count tick! configure! run) (import (scheme base))
	 (begin (define count 0) (define callback #f) (define (tick!) (set! count (+ count 1)))
	  (define (configure! f) (set! callback f)) (define (run) (callback))))
	 (define-library (a) (export answer) (import (scheme base) (hooks)) (begin (tick!) (define answer 42)))
	 (define-library (b) (import (hooks)) (begin (run)))
	 (import (hooks)) (configure! initialize-a)')
	assert library_control_eval(mut vm, '(import (b) (a)) answer').whole() == 42
	assert library_control_eval(mut vm, 'count').whole() == 1
	for _, instance in vm.libraries.entries {
		assert instance.status == .ready && instance.active == 0
	}
}

fn test_a_failed_reentrant_initializer_is_not_restarted_by_the_queued_plan() {
	mut vm := new()
	vm.register('try-a', fn (mut vm VM, _args []Value) !Value {
		if _ := vm.eval('(import (a))') { return failure('expected failed initializer') }
		return integer(0)
	}) or { panic(err) }
	library_control_eval(mut vm, '(define-library (hooks) (export count tick! configure! run) (import (scheme base))
	 (begin (define count 0) (define callback #f) (define (tick!) (set! count (+ count 1)))
	  (define (configure! f) (set! callback f)) (define (run) (callback))))
	 (define-library (a) (import (scheme base) (hooks)) (begin (tick!) (car 1)))
	 (define-library (b) (import (hooks)) (begin (run)))
	 (import (hooks)) (configure! try-a)')
	if _ := vm.eval('(import (b) (a))') {
		assert false
	} else {
		assert err.msg().contains('previously failed'), err.msg()
	}
	assert library_control_eval(mut vm, 'count').whole() == 1
	for _, instance in vm.libraries.entries {
		assert instance.active == 0
	}
}
