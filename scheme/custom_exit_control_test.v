module scheme

// Standalone prospective exit-control tests, authored against frozen144.
// Explicit checks survive -prod; no helpers from another _test.v file.
const cex144_fixture = '
(define cx-hooks 0) (define cx-status -1) (define cx-log (quote ()))
(define cx-root 0) (define cx-closes 0) (define cx-other-closes 0)
(define cx-tail 0) (define cx-saved #f) (define cx-cancel #f)
(define cx-fail #f) (define cx-writes 0) (define cx-bytes (quote ()))
(define cx-p #f) (define cx-q #f)
(define (cx-mark tag)
 (set! cx-log (cons (list tag (cx-depth) (cx-context)) cx-log)))
(define (cx-make closer)
 (make-custom-binary-output-port "exit-review"
  (lambda (b s n) n) #f #f closer))
(define (cx-close)
 (set! cx-closes (+ cx-closes 1)) (cx-mark (quote close)) (values 1 2))'

fn cex144_check(ok bool, label string) {
	if !ok { panic(label) }
}

fn cex144_depth(mut vm VM, _args []Value) !Value {
	return integer(vm.active.len)
}

fn cex144_context(mut vm VM, _args []Value) !Value {
	if vm.active.len == 0 { return failure('no active context') }
	return integer(i64(vm.active.last().context))
}

fn cex144_fail(mut _vm VM, _args []Value) !Value {
	return failure('cex144-closer-failure')
}

fn cex144_hook(mut vm VM, request ExitRequest) ! {
	hooks := vm.lookup('cx-hooks')!.whole()
	vm.define('cx-hooks', integer(hooks + 1))!
	vm.define('cx-status', integer(request.status))!
	for name in ['cx-p', 'cx-q'] {
		p := vm.lookup(name)!
		if p.tag == .output_port || p.tag == .input_output_port {
			cex144_check(p.output_pointer().closed, 'exit hook before managed port close')
		}
	}
}

fn cex144_init(mut vm VM) {
	vm.register('cx-depth', cex144_depth) or { panic(err.msg()) }
	vm.register('cx-context', cex144_context) or { panic(err.msg()) }
	vm.register('cx-failure', cex144_fail) or { panic(err.msg()) }
	vm.eval(cex144_fixture) or { panic(err.msg()) }
}

fn cex144_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err.msg()}') }
}

fn cex144_text(mut vm VM, source string) string {
	return write(cex144_eval(mut vm, source)) or { panic(err.msg()) }
}

fn cex144_exit(mut vm VM, source string, status i64) {
	if _ := vm.eval(source) {
		panic('exit unexpectedly returned: ${source}')
	} else {
		if err is ExitRequest {
			cex144_check(err.status == status && !err.emergency, 'wrong exit request')
		} else {
			panic('expected ExitRequest: ${err.msg()}')
		}
	}
	cex144_check(vm.active.len == 0, 'entry leak after exit')
	cex144_check(isnil(vm.ports.bindings), 'managed binding leak after exit')
}

fn test_cex144_normal_cleanup_callback_runs_on_exiting_machine_before_host_hook() {
	mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	cex144_exit(mut vm, '(set! cx-p (cx-make cx-close))
 (call-with-port cx-p (lambda (p) (set! cx-root (cx-context)) (exit 7)))', 7)
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-hooks cx-status
 (= (cadar cx-log) 1) (= (caddar cx-log) cx-root))') == '(1 1 7 #t #t)',
		'closer nested another VM entry/context or ran after hook')
}

fn test_cex144_closer_exit_supersedes_status_and_keeps_remaining_managed_resources() {
	mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	cex144_exit(mut vm, '(set! cx-p (cx-make (lambda ()
 (set! cx-closes (+ cx-closes 1)) (cx-mark (quote outer)))))
 (set! cx-q (cx-make (lambda () (set! cx-other-closes (+ cx-other-closes 1))
 (cx-mark (quote inner)) (exit 29))))
 (call-with-port cx-p (lambda (p)
  (call-with-port cx-q (lambda (q) (set! cx-root (cx-context)) (exit 7)))))', 29)
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-other-closes cx-hooks cx-status
 (output-port-open? cx-p) (output-port-open? cx-q))') == '(1 1 1 29 #f #f)',
		'superseding closer exit swallowed or lost outer queued resource')
}

fn test_cex144_after_continuation_cancellation_precedes_physical_closer_commit() {
	mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	cex144_check(cex144_eval(mut vm, '(set! cx-p (cx-make cx-close))
 (call/cc (lambda (cancel)
  (dynamic-wind (lambda () 0)
   (lambda () (call-with-port cx-p (lambda (p) (exit 7))))
   (lambda () (cancel 42)))))').whole() == 42, 'after did not cancel pending exit')
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-hooks (output-port-open? cx-p))') == '(0 0 #t)',
		'pending exit closed custom port before after could cancel')
	cex144_check(vm.active.len == 0 && isnil(vm.ports.bindings), 'cancelled exit leaked entry/binding')
	cex144_eval(mut vm, '(close-port cx-p)')
}

fn test_cex144_closer_continuation_replays_cleanup_tail_and_hook_without_new_physical_close() {
	mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	cex144_exit(mut vm, '(set! cx-p (cx-make (lambda ()
 (set! cx-closes (+ cx-closes 1)) (cx-mark (quote close))
 (call/cc (lambda (k) (set! cx-saved k) 0))
 (set! cx-tail (+ cx-tail 1)) (values 1 2))))
 (call-with-port cx-p (lambda (p) (exit 17)))', 17)
	for count in [2, 3] {
		gc_collect()
		cex144_exit(mut vm, '(cx-saved 99)', 17)
		cex144_check(cex144_text(mut vm, '(list cx-closes cx-tail cx-hooks cx-status)') == '(1 ${count} ${count} 17)',
			'captured closer excluded cleanup continuation or repeated physical closer')
	}
}

fn test_cex144_closer_can_escape_and_resume_its_cleanup_without_reclosing() {
	mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	cex144_check(cex144_eval(mut vm, '(call/cc (lambda (cancel)
 (set! cx-cancel cancel)
 (set! cx-p (cx-make (lambda () (set! cx-closes (+ cx-closes 1))
  (call/cc (lambda (k) (set! cx-saved k) (cx-cancel 42)))
  (set! cx-tail (+ cx-tail 1)))))
 (call-with-port cx-p (lambda (p) (exit 23)))))').whole() == 42,
		'closer continuation transfer was swallowed')
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-tail cx-hooks (output-port-open? cx-p))') == '(1 0 0 #f)',
		'escaped closer committed hook or reopened physically closing port')
	gc_collect()
	cex144_exit(mut vm, '(cx-saved 0)', 23)
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-tail cx-hooks)') == '(1 1 1)',
		'resumed closer did not finish original cleanup exactly once')
}

fn test_cex144_ordinary_close_error_is_suppressed_but_remaining_queue_is_drained() {
	mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	cex144_exit(mut vm, '(set! cx-p (cx-make (lambda ()
 (set! cx-closes (+ cx-closes 1)) (cx-mark (quote outer)))))
 (set! cx-q (cx-make (lambda () (set! cx-other-closes (+ cx-other-closes 1))
 (cx-mark (quote inner)) (cx-failure))))
 (call-with-port cx-p (lambda (p) (call-with-port cx-q (lambda (q) (exit 31)))))', 31)
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-other-closes cx-hooks cx-status
 (map cadr cx-log))') == '(1 1 1 31 (1 1))',
		'ordinary close error replaced exit/stopped remaining cleanup or nested callback')
}

fn test_cex144_failed_exit_winder_does_not_run_scheme_closers_during_error_unwind() {
	mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	if _ := vm.eval('(set! cx-p (cx-make cx-close))
 (dynamic-wind (lambda () 0)
  (lambda () (call-with-port cx-p (lambda (p) (exit 7))))
  (lambda () (cx-failure)))') {
		panic('failed winder unexpectedly returned')
	} else {
		if is_control_transfer(err) { panic('ordinary winder failure became control request') }
	}
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-hooks)') == '(0 0)',
		'error-boundary cleanup invoked a user Scheme closer')
	cex144_check(vm.active.len == 0 && isnil(vm.ports.bindings), 'error-boundary entry/binding leak')
	p := vm.lookup('cx-p') or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_cex144_pending_encoded_suffix_drains_or_releases_closer_before_exit_hook() {
	for fail_during_exit in [false, true] {
		mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
		cex144_init(mut vm)
		cex144_eval(mut vm, '(set! cx-p (make-custom-binary-output-port "pending-exit"
 (lambda (b s n) (set! cx-writes (+ cx-writes 1)) (cx-mark (quote write))
  (if (and cx-fail (> cx-writes 1)) (cx-failure)
   (begin (set! cx-bytes (cons (bytevector-u8-ref b s) cx-bytes)) 1)))
 #f #f cx-close))
 (set! cx-p (transcoded-port cx-p (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))
 (set! cx-fail #t)')
		if _ := vm.eval('(put-string cx-p "λ")') {
			panic('partial writer did not fail')
		} else {
			if is_control_transfer(err) { panic(err.msg()) }
		}
		cex144_eval(mut vm, '(set! cx-log (quote ()))')
		vm.define('cx-fail', boolean(fail_during_exit)) or { panic(err.msg()) }
		cex144_exit(mut vm, '(call-with-port cx-p (lambda (p) (exit 37)))', 37)
		cex144_check(cex144_text(mut vm, '(list cx-closes cx-hooks cx-status (map cadr cx-log))') == '(1 1 37 (1 1))',
			'pending drain/closer escaped exiting Machine or close-error cleanup stopped exit')
		cex144_check(cex144_text(mut vm, '(reverse cx-bytes)') == if fail_during_exit {
			'(206)'
		} else {
			'(206 187)'
		},
			'accepted prefix or pending suffix corrupted during exit')
	}
}

// Append to custom_exit_control_test.v; deliberately uses its cex144 helpers.
// Authored against frozen146; not compiled/run/formatted. Checks survive -prod.

fn test_cex146_exhausted_closer_budget_propagates_without_hook_or_recovery_loop() {
	mut vm := new_with_options(Options{ max_steps: 2000, exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	if _ := vm.eval('(set! cx-p (cx-make (lambda ()
 (set! cx-closes (+ cx-closes 1)) (let spin () (spin)))))
 (call-with-port cx-p (lambda (p) (exit 41)))') {
		panic('infinite closer returned')
	} else {
		cex144_check(!is_control_transfer(err) && err.msg().contains('evaluation step limit exceeded'),
			'exhausted closer budget was suppressed or replaced')
	}
	cex144_check(vm.active.len == 0 && isnil(vm.ports.bindings), 'budget failure leaked entry/binding')
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-hooks (output-port-open? cx-p))') == '(1 0 #f)',
		'budget exhaustion retried closer or invoked exit hook')
}

fn test_cex146_failing_host_hook_runs_once_and_its_error_propagates() {
	mut vm := new_with_options(Options{
		exit_handler: fn (mut vm VM, _request ExitRequest) ! {
			hooks := vm.lookup('cx-hooks')!.whole()
			vm.define('cx-hooks', integer(hooks + 1))!
			return failure('cex146-host-hook-failure')
		}
	}) or { panic(err.msg()) }
	cex144_init(mut vm)
	if _ := vm.eval('(set! cx-p (cx-make cx-close))
 (call-with-port cx-p (lambda (p) (exit 41)))') {
		panic('failing host hook returned')
	} else {
		cex144_check(!is_control_transfer(err) && err.msg().contains('cex146-host-hook-failure'),
			'host hook failure was suppressed/replaced')
	}
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-hooks (output-port-open? cx-p))') == '(1 1 #f)',
		'host hook retried via stale in-flight close recovery')
	cex144_check(vm.active.len == 0 && isnil(vm.ports.bindings), 'hook failure leaked entry/binding')
}

fn test_cex146_emergency_exit_from_closer_bypasses_remaining_queue_and_winders() {
	mut vm := new_with_options(Options{
		exit_handler: fn (mut vm VM, request ExitRequest) ! {
			hooks := vm.lookup('cx-hooks')!.whole()
			vm.define('cx-hooks', integer(hooks + 1))!
			vm.define('cx-status', integer(request.status))!
		}
	}) or { panic(err.msg()) }
	cex144_init(mut vm)
	if _ := vm.eval('(set! cx-p (cx-make cx-close))
 (set! cx-q (cx-make (lambda () (set! cx-other-closes (+ cx-other-closes 1))
  (dynamic-wind (lambda () 0) (lambda () (emergency-exit 19))
   (lambda () (set! cx-tail (+ cx-tail 1)))))))
 (call-with-port cx-p (lambda (p) (call-with-port cx-q (lambda (q) (exit 7)))))') {
		panic('emergency exit returned')
	} else {
		if err is ExitRequest {
			cex144_check(err.emergency && err.status == 19, 'wrong emergency request')
		} else {
			panic('expected emergency ExitRequest: ${err.msg()}')
		}
	}
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-other-closes cx-tail cx-hooks cx-status
 (output-port-open? cx-p) (output-port-open? cx-q))') == '(0 1 0 1 19 #t #f)',
		'emergency exit resumed queue/winder or was replaced by normal exit')
	cex144_check(vm.active.len == 0 && isnil(vm.ports.bindings), 'emergency exit leaked entry/binding')
	cex144_eval(mut vm, '(close-port cx-p)')
}

fn test_cex146_native_reentry_exit_from_closer_retains_outer_committed_queue() {
	mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	vm.register('cx-native-exit', fn (mut vm VM, _args []Value) !Value {
		return vm.eval('(exit 43)')
	}) or { panic(err.msg()) }
	cex144_exit(mut vm, '(set! cx-p (cx-make cx-close))
 (set! cx-q (cx-make (lambda () (set! cx-other-closes (+ cx-other-closes 1))
 (cx-native-exit) (set! cx-tail (+ cx-tail 1)))))
 (call-with-port cx-p (lambda (p) (call-with-port cx-q (lambda (q) (exit 7)))))', 43)
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-other-closes cx-tail cx-hooks cx-status
 (output-port-open? cx-p) (output-port-open? cx-q))') == '(1 1 0 1 43 #f #f)',
		'native reentry lost committed outer queue or ran old closer tail')
}

fn test_cex146_ordinary_closer_failure_abandons_user_after_but_finishes_exit_queue() {
	mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	cex144_exit(mut vm, '(set! cx-p (cx-make cx-close))
 (set! cx-q (cx-make (lambda () (set! cx-other-closes (+ cx-other-closes 1))
 (dynamic-wind (lambda () 0) (lambda () (cx-failure))
  (lambda () (set! cx-tail (+ cx-tail 1)))))))
 (call-with-port cx-p (lambda (p) (call-with-port cx-q (lambda (q) (exit 41)))))', 41)
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-other-closes cx-tail cx-hooks cx-status)') == '(1 1 0 1 41)',
		'ordinary-error recovery ran user after or abandoned remaining cleanup')
}

fn test_cex146_encoded_failure_closer_escape_and_multishot_keep_exit_recovery_checkpoint() {
	mut vm := new_with_options(Options{ exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	cex144_eval(mut vm, '(set! cx-p (cx-make cx-close))
 (set! cx-q (make-custom-binary-output-port "failure-capture"
 (lambda (b s n) (set! cx-writes (+ cx-writes 1))
  (if (> cx-writes 1) (cx-failure) 1)) #f #f
 (lambda () (set! cx-other-closes (+ cx-other-closes 1))
  (call/cc (lambda (k) (set! cx-saved k) (cx-cancel 42)))
  (set! cx-tail (+ cx-tail 1)) (values 1 2))))
 (set! cx-q (transcoded-port cx-q (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))')
	if _ := vm.eval('(put-string cx-q "λ")') {
		panic('partial writer did not fail')
	} else {
		if is_control_transfer(err) { panic(err.msg()) }
	}
	cex144_check(cex144_eval(mut vm, '(call/cc (lambda (cancel) (set! cx-cancel cancel)
 (call-with-port cx-p (lambda (p) (call-with-port cx-q (lambda (q) (exit 47)))))))').whole() == 42,
		'failure closer did not escape suspended cleanup')
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-other-closes cx-tail cx-hooks cx-writes
 (output-port-open? cx-p) (output-port-open? cx-q))') == '(0 1 0 0 3 #t #f)',
		'failure-close escape committed hook/outer closer or lost physical close claim')
	for count in [1, 2] {
		gc_collect()
		cex144_exit(mut vm, '(cx-saved 0)', 47)
		cex144_check(cex144_text(mut vm, '(list cx-closes cx-other-closes cx-tail cx-hooks cx-writes)') == '(1 1 ${count} ${count} 3)',
			'failure bridge lost queue checkpoint or replay requested terminal physical I/O')
	}
}

// Append to custom_exit_control_test.v: uses its cex144 helpers/fixture.
// Prospective source147 native-abandonment oracles; not executed/formatted.

fn test_cex147_emergency_from_custom_closer_releases_unbound_native_outer_on_host_return() {
	mut vm := new_with_options(Options{
		exit_handler: fn (mut vm VM, request ExitRequest) ! {
			hooks := vm.lookup('cx-hooks')!.whole()
			vm.define('cx-hooks', integer(hooks + 1))!
			vm.define('cx-status', integer(request.status))!
		}
	}) or { panic(err.msg()) }
	cex144_init(mut vm)
	outer := vm.open_output_string() or { panic(err.msg()) }
	vm.define('cx-p', outer) or { panic(err.msg()) }
	if _ := vm.eval('(set! cx-q (cx-make (lambda ()
 (set! cx-other-closes (+ cx-other-closes 1)) (emergency-exit 53))))
 (call-with-port cx-p (lambda (p) (display "retained" p)
  (call-with-port cx-q (lambda (q) (exit 7)))))') {
		panic('emergency exit returned')
	} else {
		if err is ExitRequest {
			cex144_check(err.emergency && err.status == 53, 'wrong emergency request')
		} else {
			panic('expected emergency ExitRequest: ${err.msg()}')
		}
	}
	cex144_check(outer.output_pointer().closed, 'host return left committed native outer port open')
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-other-closes cx-hooks cx-status
 (output-port-open? cx-q) (get-output-string cx-p))') == '(0 1 1 53 #f "retained")',
		'native abandonment ran another Scheme closer/hook or lost memory output')
	cex144_check(vm.active.len == 0 && isnil(vm.ports.bindings), 'emergency leaked entry/binding')
}

fn test_cex147_exhausted_custom_closer_releases_unbound_native_outer_without_exit_hook() {
	mut vm := new_with_options(Options{ max_steps: 2000, exit_handler: cex144_hook }) or { panic(err.msg()) }
	cex144_init(mut vm)
	outer := vm.open_output_string() or { panic(err.msg()) }
	vm.define('cx-p', outer) or { panic(err.msg()) }
	if _ := vm.eval('(set! cx-q (cx-make (lambda ()
 (set! cx-other-closes (+ cx-other-closes 1)) (let spin () (spin)))))
 (call-with-port cx-p (lambda (p) (display "retained" p)
  (call-with-port cx-q (lambda (q) (exit 7)))))') {
		panic('exhausted closer returned')
	} else {
		cex144_check(!is_control_transfer(err) && err.msg().contains('evaluation step limit exceeded'),
			'budget diagnostic was suppressed/replaced')
	}
	cex144_check(outer.output_pointer().closed, 'budget abandonment left committed native outer port open')
	cex144_check(cex144_text(mut vm, '(list cx-closes cx-other-closes cx-hooks
 (output-port-open? cx-q) (get-output-string cx-p))') == '(0 1 0 #f "retained")',
		'budget cleanup invoked more Scheme callbacks/hook or lost native output')
	cex144_check(vm.active.len == 0 && isnil(vm.ports.bindings), 'budget leaked entry/binding')
}
