module scheme

import arena

// Independent frozen57 follow-up: no child compilation/execution.
fn caf_review_eval(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn caf_review_original(mut _vm VM, _args []Value) !Value {
	return EvalError{ message: 'caf-original-writer', source_path: 'original-writer.scm', offset: 73, line: 7, column: 11 }
}

fn caf_review_secondary(mut _vm VM, _args []Value) !Value {
	return EvalError{ message: 'caf-secondary-closer', source_path: 'secondary-closer.scm', offset: 901, line: 99, column: 6 }
}

fn caf_review_host_close(mut vm VM, args []Value) !Value {
	vm.close_output_port(args[0])!
	return unspecified()
}

fn caf_review_native_transfer(mut vm VM, args []Value) !Value {
	return vm.call(args[0], [integer(17)])
}

fn caf_review_limit_writer(mut vm VM, _args []Value) !Value {
	if (vm.lookup('caf-arm-limit')!).is_true() {
		mut machine := vm.active[vm.active.len - 1]
		machine.steps = vm.options.max_steps
	}
	return caf_review_original(mut vm, []Value{})
}

fn caf_review_probe(mut vm VM, args []Value) !Value {
	p := args[0]
	resource := custom_output_resource(p)
	if isnil(resource) || isnil(resource.active) {
		return failure('cleanup lost transferred resource lease')
	}
	active := resource.active
	context := resource.active_context
	if !active.close_attempted || !active.closing || !p.output_pointer().closed || !p.output_pointer().busy {
		return failure('cleanup callback ran without its closing lease')
	}
	for name in ['flush-output-port', 'close-port', 'port-position'] {
		if _ := vm.call(vm.lookup(name)!, [p]) {
			return failure('cleanup allowed same-port ${name} reentry')
		} else {
			if is_control_transfer(err) { return err }
		}
	}
	if _ := vm.call(vm.lookup('put-string')!, [p, string_value('nested')]) {
		return failure('cleanup allowed write reentry')
	} else {
		if is_control_transfer(err) { return err }
	}
	if (vm.eval('42')!).whole() != 42 { return failure('independent nested entry failed') }
	if voidptr(resource.active) != voidptr(active) || resource.active_context != context || !p.output_pointer().busy {
		return failure('nested failure released outer cleanup lease')
	}
	gc_collect()
	return boolean(true)
}

fn caf_review_readonly(mut vm VM, args []Value) !Value {
	if _ := vm.call(vm.lookup('bytevector-u8-set!')!, [args[0], integer(0), integer(0)]) {
		return failure('encoded packet exposed mutable internal bytes')
	} else {
		if is_control_transfer(err) { return err }
	}
	gc_collect()
	return boolean(true)
}

struct CafReviewError {
	message string
	path    string
	offset  int
	line    int
	column  int
}

fn caf_review_error(err IError) CafReviewError {
	assert err is EvalError, err.msg()
	if err is EvalError {
		return CafReviewError{err.message, err.source_path, err.offset, err.line, err.column}
	}
	panic(err.msg())
}

fn caf_review_expected() CafReviewError {
	return CafReviewError{'caf-original-writer', 'original-writer.scm', 73, 7, 11}
}

fn caf_review_clean(vm &VM, p Value, resource &CustomPortResource) {
	assert vm.active.len == 0
	assert isnil(vm.ports) || isnil(vm.ports.bindings)
	assert p.output_pointer().closed && !p.output_pointer().busy
	assert resource.closed && isnil(resource.active) && resource.active_context == 0
}

fn caf_review_setup(mut vm VM, closer string) (Value, &CustomPortResource) {
	vm.register('caf-original', caf_review_original) or { panic(err.msg()) }
	vm.register('caf-secondary', caf_review_secondary) or { panic(err.msg()) }
	vm.register('caf-probe', caf_review_probe) or { panic(err.msg()) }
	vm.eval('(define caf-closed 0)
 (define caf-raw (make-custom-binary-output-port "followup" caf-original #f #f ${closer}))
 (define caf-p (transcoded-port caf-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))') or { panic(err.msg()) }
	p := vm.lookup('caf-p') or { panic(err.msg()) }
	if _ := vm.eval('(put-string caf-p "λ😀")') {
		assert false
	} else {
		assert caf_review_error(err) == caf_review_expected()
	}
	return p, custom_output_resource(p)
}

fn test_caf_review_cleanup_reentry_and_gc_preserve_exact_original_located_error() {
	mut vm := new()
	p, resource := caf_review_setup(mut vm, '(lambda () (set! caf-closed (+ caf-closed 1)) (caf-probe caf-p) (caf-secondary))')
	mut failed := false
	vm.close_output_port(p) or {
		failed = true
		assert caf_review_error(err) == caf_review_expected()
	}
	assert failed
	assert caf_review_eval(mut vm, 'caf-closed') == '1'
	caf_review_clean(vm, p, resource)
	vm.close_output_port(p) or { panic(err.msg()) }
	assert caf_review_eval(mut vm, 'caf-closed') == '1'
	assert caf_review_eval(mut vm, '(+ 20 22)') == '42'
}

fn test_caf_review_explicit_host_close_cleanup_inherits_its_enclosing_parameter_base() {
	mut vm := new()
	vm.register('caf-host-close', caf_review_host_close) or { panic(err.msg()) }
	vm.eval('(define caf-q (make-parameter 1)) (define caf-observed 0)') or { panic(err.msg()) }
	p, resource := caf_review_setup(mut vm, '(lambda () (set! caf-closed (+ caf-closed 1)) (set! caf-observed (caf-q)) (caf-probe caf-p) (values 1 2))')
	if _ := vm.eval('(parameterize ((caf-q 2)) (caf-host-close caf-p))') {
		assert false
	} else {
		assert caf_review_error(err) == caf_review_expected()
	}
	assert caf_review_eval(mut vm, '(list caf-observed (caf-q) caf-closed)') == '(2 1 1)'
	caf_review_clean(vm, p, resource)
}

fn test_caf_review_nested_failing_close_started_by_cleanup_keeps_first_error_and_attempts_each_closer_once() {
	mut vm := new()
	vm.register('caf-original', caf_review_original) or { panic(err.msg()) }
	vm.register('caf-secondary', caf_review_secondary) or { panic(err.msg()) }
	vm.eval('(define caf-events (quote ()))
 (define caf-braw (make-custom-binary-output-port "b" caf-secondary #f #f
  (lambda () (set! caf-events (cons (quote b) caf-events)) (caf-secondary))))
 (define caf-b (transcoded-port caf-braw (make-transcoder (utf-8-codec))))
 (define caf-araw (make-custom-binary-output-port "a" caf-original #f #f
  (lambda () (set! caf-events (cons (quote a) caf-events)) (close-port caf-b))))
 (define caf-a (transcoded-port caf-araw (make-transcoder (utf-8-codec))))') or { panic(err.msg()) }
	for source in ['(put-string caf-a "λ")', '(put-string caf-b "λ")'] {
		if _ := vm.eval(source) {
			assert false
		}
	}
	a := vm.lookup('caf-a') or { panic(err.msg()) }
	b := vm.lookup('caf-b') or { panic(err.msg()) }
	ar := custom_output_resource(a)
	br := custom_output_resource(b)
	if _ := vm.eval('(close-port caf-a)') {
		assert false
	} else {
		assert caf_review_error(err) == caf_review_expected()
	}
	assert caf_review_eval(mut vm, '(reverse caf-events)') == '(a b)'
	caf_review_clean(vm, a, ar)
	caf_review_clean(vm, b, br)
	vm.eval('(close-port caf-a) (close-port caf-b)') or { panic(err.msg()) }
	assert caf_review_eval(mut vm, '(reverse caf-events)') == '(a b)'
}

fn test_caf_review_native_continuation_transfer_from_cleanup_escapes_and_replays_original_error() {
	mut vm := new()
	vm.register('caf-native-transfer', caf_review_native_transfer) or { panic(err.msg()) }
	vm.eval('(define caf-saved #f) (define caf-leave #f) (define caf-after 0)') or { panic(err.msg()) }
	p, resource := caf_review_setup(mut vm, '(lambda () (set! caf-closed (+ caf-closed 1))
 (call/cc (lambda (k) (set! caf-saved k) (caf-native-transfer caf-leave)))
 (set! caf-after (+ caf-after 1)) (values 1 2))')
	assert caf_review_eval(mut vm, '(call/cc (lambda (k) (set! caf-leave k) (close-port caf-p)))') == '17'
	caf_review_clean(vm, p, resource)
	gc_collect()
	for _ in 0 .. 2 {
		if _ := vm.eval('(caf-saved 0)') {
			assert false
		} else {
			assert caf_review_error(err) == caf_review_expected()
		}
		caf_review_clean(vm, p, resource)
	}
	assert caf_review_eval(mut vm, '(list caf-closed caf-after)') == '(1 2)'
}

fn test_caf_review_budget_failure_before_cleanup_callback_start_returns_original_without_restarting_queue() {
	mut vm := new_with_options(Options{ max_steps: 1000 }) or { panic(err.msg()) }
	vm.register('caf-limit-writer', caf_review_limit_writer) or { panic(err.msg()) }
	vm.eval('(define caf-arm-limit #f) (define caf-closed 0)
 (define caf-raw (make-custom-binary-output-port "prestart-limit" caf-limit-writer #f #f
  (lambda () (set! caf-closed (+ caf-closed 1)))))
 (define caf-p (transcoded-port caf-raw (make-transcoder (utf-8-codec))))') or { panic(err.msg()) }
	if _ := vm.eval('(put-string caf-p "λ")') {
		assert false
	}
	vm.eval('(set! caf-arm-limit #t)') or { panic(err.msg()) }
	p := vm.lookup('caf-p') or { panic(err.msg()) }
	resource := custom_output_resource(p)
	if _ := vm.eval('(close-port caf-p)') {
		assert false
	} else {
		assert caf_review_error(err) == caf_review_expected()
	}
	// Controls remain live: exhausted budget cannot run a Scheme closer.
	assert caf_review_eval(mut vm, 'caf-closed') == '0'
	caf_review_clean(vm, p, resource)
	assert caf_review_eval(mut vm, '(+ 1 2)') == '3'
}

fn test_caf_review_borrowed_cleanup_queue_and_error_lifetimes_end_before_arena_free() {
	mut vm := new()
	vm.register('caf-original', caf_review_original) or { panic(err.msg()) }
	vm.register('caf-secondary', caf_review_secondary) or { panic(err.msg()) }
	vm.eval('(define caf-closed 0)') or { panic(err.msg()) }
	writer := vm.lookup('caf-original') or { panic(err.msg()) }
	closer := vm.eval('(lambda () (set! caf-closed (+ caf-closed 1)) (caf-secondary))') or { panic(err.msg()) }
	put := vm.lookup('put-string') or { panic(err.msg()) }
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		raw := vm.make_custom_binary_output_port('borrowed-close-failure', writer, boolean(false), boolean(false), closer) or { panic(err.msg()) }
		p := vm.transcoded_port(raw, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
		resource := custom_output_resource(p)
		if _ := vm.call(put, [p, string_value('λ😀')]) {
			assert false
		}
		mut failed := false
		vm.close_output_port(p) or {
			failed = true
			assert caf_review_error(err) == caf_review_expected()
		}
		assert failed
		caf_review_clean(vm, p, resource)
		region.pop()
		region.free()
	}
	gc_collect()
	assert caf_review_eval(mut vm, '(list caf-closed (+ 20 22))') == '(3 42)'
}

fn test_caf_review_retained_internal_encoded_packet_is_readonly_and_alive_after_close_and_gc() {
	mut vm := new()
	vm.register('caf-readonly', caf_review_readonly) or { panic(err.msg()) }
	assert caf_review_eval(mut vm, '(define caf-packet #f)
 (define caf-raw (make-custom-binary-output-port "retain-packet"
  (lambda (b s n) (set! caf-packet b) (caf-readonly b) n) #f #f #f))
 (define caf-p (transcoded-port caf-raw (make-transcoder (utf-16-codec) (eol-style none) (error-handling-mode raise))))
 (put-string caf-p "λ😀") (bytevector-length caf-packet)') == '6'
	packet := vm.lookup('caf-packet') or { panic(err.msg()) }
	assert packet.read_only
	assert packet.bytevector_pointer().bytes == [u8(3), 187, 216, 61, 222, 0]
	vm.close_output_port(vm.lookup('caf-p') or { panic(err.msg()) }) or { panic(err.msg()) }
	gc_collect()
	assert packet.bytevector_pointer().bytes == [u8(3), 187, 216, 61, 222, 0]
	assert caf_review_eval(mut vm, '(bytevector-length caf-packet)') == '6'
}

fn test_caf_review_old_callback_ack_does_not_rewind_backlog_progressed_by_another_flush() {
	mut vm := new()
	vm.eval('(define caf-mode 1) (define caf-calls 0) (define caf-saved #f) (define caf-first #t)
 (define caf-requests (quote ())) (define caf-sink (open-output-bytevector))
 (define caf-raw (make-custom-binary-output-port "shared-backlog"
  (lambda (b s n) (set! caf-calls (+ caf-calls 1))
   (set! caf-requests (cons (bytevector-u8-ref b s) caf-requests))
   (if (= caf-mode 1)
    (if caf-first (begin (set! caf-first #f) (put-bytevector caf-sink b s 1)
      (call/cc (lambda (k) (set! caf-saved k) 1))) (car 0))
    (if (= caf-mode 2)
     (if (= caf-calls 3) (begin (put-bytevector caf-sink b s 2) 2) (car 0))
     (begin (put-bytevector caf-sink b s n) n)))) #f #f #f))
 (define caf-p (transcoded-port caf-raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))') or { panic(err.msg()) }
	if _ := vm.eval('(put-string caf-p "λ😀")') {
		assert false
	}
	if _ := vm.eval('(set! caf-mode 2) (flush-output-port caf-p)') {
		assert false
	}
	assert caf_review_eval(mut vm, '(reverse caf-requests)') == '(206 187 187 159)'
	vm.eval('(set! caf-mode 3) (caf-saved 1)') or { panic(err.msg()) }
	// The first new request must honor the shared queue's offset3, even though
	// the old operation also has its own private future suffix to replay.
	assert caf_review_eval(mut vm, '(list-ref (reverse caf-requests) 4)') == '159'
	vm.close_output_port(vm.lookup('caf-p') or { panic(err.msg()) }) or { panic(err.msg()) }
	assert vm.active.len == 0
}
