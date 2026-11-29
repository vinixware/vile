module scheme

import arena
import context

// Independent io40 binary-output/control regressions; authored, not executed.
fn cio_review_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn cio_review_clean(vm &VM, port Value) {
	assert vm.active.len == 0
	assert isnil(vm.ports) || isnil(vm.ports.bindings)
	assert !port.output_pointer().busy
	resource := custom_output_resource(port)
	if !isnil(resource) {
		assert isnil(resource.active) && resource.active_context == 0
	}
}

fn cio_review_probe_busy(mut vm VM, args []Value) !Value {
	port := args[0]
	requests := [
		['put-u8', 'write'],
		['port-position', 'get'],
		['set-port-position!', 'set'],
		['close-port', 'close'],
	]
	for request in requests {
		arguments := if request[1] in ['write', 'set'] { [port, integer(0)] } else { [port] }
		if _ := vm.call(vm.lookup(request[0])!, arguments) {
			return failure('same-port callback reentry unexpectedly succeeded: ${request[0]}')
		} else {
			if is_control_transfer(err) { return err }
		}
		if !port.output_pointer().busy {
			return failure('failed child reentry cleared parent lease')
		}
	}
	return integer(1)
}

fn test_cio_review_same_port_nested_host_rejection_preserves_guard_and_recovers_after_callback_error() {
	mut vm := new()
	vm.register('cio-probe-busy', cio_review_probe_busy) or { panic(err.msg()) }
	vm.eval('(define failing #t) (define gets 0) (define sets 0) (define closes 0)
 (define p (make-custom-binary-output-port "reentry"
  (lambda (b s n) (cio-probe-busy p) (if failing (car 0) n))
  (lambda () (set! gets (+ gets 1)) 0)
  (lambda (x) (set! sets (+ sets 1)))
  (lambda () (cio-probe-busy p) (set! closes (+ closes 1)) (values 1 2))))') or { panic(err.msg()) }
	port := vm.lookup('p') or { panic(err.msg()) }
	if _ := vm.eval('(put-u8 p 65)') {
		assert false
	}
	cio_review_clean(vm, port)
	assert cio_review_text(mut vm, '(list gets sets closes)') == '(0 0 0)'
	vm.eval('(set! failing #f) (put-u8 p 66) (close-port p)') or { panic(err.msg()) }
	assert cio_review_text(mut vm, '(list gets sets closes (output-port-open? p))') == '(0 0 1 #f)'
	cio_review_clean(vm, port)
}

fn test_cio_review_nested_different_custom_ports_keep_outer_lease_and_callback_dynamic_parameters() {
	mut vm := new()
	vm.register('cio-probe-busy', cio_review_probe_busy) or { panic(err.msg()) }
	assert cio_review_text(mut vm, '(define setting (make-parameter 0)) (define seen (quote ()))
 (define p #f)
 (define q (make-custom-binary-output-port "inner"
  (lambda (b s n) (cio-probe-busy p)
   (set! seen (cons (list (setting) (bytevector-u8-ref b s)) seen)) n) #f #f #f))
 (set! p (make-custom-binary-output-port "outer"
  (lambda (b s n) (put-u8 q (bytevector-u8-ref b s)) 1) #f #f #f))
 (parameterize ((setting 42)) (put-bytevector p #u8(10 20 30)))
 (reverse seen)') == '((42 10) (42 20) (42 30))'
	p := vm.lookup('p') or { panic(err.msg()) }
	q := vm.lookup('q') or { panic(err.msg()) }
	cio_review_clean(vm, p)
	cio_review_clean(vm, q)
	vm.close_output_port(p) or { panic(err.msg()) }
	vm.close_output_port(q) or { panic(err.msg()) }
}

fn test_cio_review_omitted_output_under_parameterize_routes_to_custom_port_after_public_name_rebinding() {
	mut vm := new()
	assert cio_review_text(mut vm, '(define seen (quote ()))
 (define p (make-custom-binary-output-port "parameter"
  (lambda (b s n) (set! seen (cons (bytevector-copy b s (+ s n)) seen)) n) #f #f #f))
 (define original-current current-output-port)
 (define current-output-port 0)
 (parameterize ((original-current p))
  (write-u8 65) (write-bytevector #u8(0 1 2 3) p 1 3)
  (write-bytevector #u8(7 8)))
 (reverse seen)') == '(#u8(65) #u8(1 2) #u8(7 8))'
	port := vm.lookup('p') or { panic(err.msg()) }
	cio_review_clean(vm, port)
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_cio_review_partial_ack_capture_replay_preserves_private_ranges_and_shared_source_mutation() {
	mut vm := new()
	assert cio_review_text(mut vm, '(define saved #f) (define requests (quote ()))
 (define source (bytevector 10 20 30 40))
 (define p (make-custom-binary-output-port "branches"
  (lambda (b s n)
   (set! requests (cons (list (eq? b source) s n (bytevector-u8-ref b s)) requests))
   (cond ((= s 0) 1) ((= s 1) (call/cc (lambda (k) (set! saved k) 1))) (else n)))
  #f #f #f))
 (put-bytevector p source) (reverse requests)') == '((#t 0 4 10) (#t 1 3 20) (#t 2 2 30))'
	vm.eval('(bytevector-u8-set! source 3 99)') or { panic(err.msg()) }
	gc_collect()
	assert cio_review_text(mut vm, '(saved 2)') == '((#t 0 4 10) (#t 1 3 20) (#t 2 2 30) (#t 3 1 99))'
	assert cio_review_text(mut vm, '(saved 1)') == '((#t 0 4 10) (#t 1 3 20) (#t 2 2 30) (#t 3 1 99) (#t 2 2 30))'
	port := vm.lookup('p') or { panic(err.msg()) }
	cio_review_clean(vm, port)
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_cio_review_writer_dynamic_wind_escape_reentry_and_intervening_port_use_balance_lease() {
	mut vm := new()
	assert cio_review_text(mut vm, '(define saved #f) (define leave #f)
 (define first #t) (define events (quote ()))
 (define p (make-custom-binary-output-port "wind"
  (lambda (b s n)
   (dynamic-wind
    (lambda () (set! events (cons (quote before) events)))
    (lambda () (if first
      (begin (set! first #f) (call/cc (lambda (k) (set! saved k) (leave 17)))) n))
    (lambda () (set! events (cons (quote after) events))))) #f #f #f))
 (call/cc (lambda (escape) (set! leave escape) (put-u8 p 65)))') == '17'
	port := vm.lookup('p') or { panic(err.msg()) }
	cio_review_clean(vm, port)
	vm.eval('(put-u8 p 66)') or { panic(err.msg()) }
	vm.eval('(saved 1)') or { panic(err.msg()) }
	assert cio_review_text(mut vm, '(reverse events)') == '(before after before after before after)'
	cio_review_clean(vm, port)
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_cio_review_saved_write_continuation_after_port_close_cannot_reopen_resource() {
	mut vm := new()
	vm.eval('(define saved #f)
 (define p (make-custom-binary-output-port "closed-replay"
  (lambda (b s n) (call/cc (lambda (k) (set! saved k) n))) #f #f #f))
 (put-u8 p 65) (close-port p)') or { panic(err.msg()) }
	port := vm.lookup('p') or { panic(err.msg()) }
	if _ := vm.eval('(saved 1)') {
		assert false
	}
	assert port.output_pointer().closed
	cio_review_clean(vm, port)
}

fn test_cio_review_get_set_position_callbacks_capture_replay_and_ignore_set_multiple_values() {
	mut vm := new()
	assert cio_review_text(mut vm, '(define get-k #f) (define set-k #f) (define position 0)
 (define p (make-custom-binary-output-port "positions" (lambda (b s n) n)
  (lambda () (call/cc (lambda (k) (set! get-k k) position)))
  (lambda (x) (set! position x) (call/cc (lambda (k) (set! set-k k) (values)))) #f))
 (port-position p)') == '0'
	assert cio_review_text(mut vm, '(get-k 1267650600228229401496703205376)') == '1267650600228229401496703205376'
	if _ := vm.eval('(get-k)') {
		assert false
	}
	port := vm.lookup('p') or { panic(err.msg()) }
	cio_review_clean(vm, port)
	vm.eval('(set-port-position! p 7)') or { panic(err.msg()) }
	vm.eval('(set-k 1 2 3)') or { panic(err.msg()) }
	assert cio_review_text(mut vm, 'position') == '7'
	cio_review_clean(vm, port)
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_cio_review_close_callback_escape_capture_and_multishot_finalize_once() {
	mut vm := new()
	assert cio_review_text(mut vm, '(define close-k #f) (define leave #f) (define closes 0)
 (define p (make-custom-binary-output-port "closing" (lambda (b s n) n) #f #f
  (lambda () (set! closes (+ closes 1))
   (call/cc (lambda (k) (set! close-k k) (leave 88))))))
 (call/cc (lambda (escape) (set! leave escape) (close-port p) 17))') == '88'
	port := vm.lookup('p') or { panic(err.msg()) }
	assert port.output_pointer().closed
	cio_review_clean(vm, port)
	vm.close_output_port(port) or { panic(err.msg()) }
	assert cio_review_text(mut vm, '(close-k)') == '17'
	assert cio_review_text(mut vm, '(close-k 1 2 3)') == '17'
	assert cio_review_text(mut vm, '(list closes (output-port-open? p))') == '(1 #f)'
	cio_review_clean(vm, port)
}

fn test_cio_review_controller_pending_multiple_values_survive_captured_close_callback() {
	mut vm := new()
	assert cio_review_text(mut vm, '(define close-k #f) (define leave #f) (define closes 0)
 (define p (make-custom-binary-output-port "controller" (lambda (b s n) n) #f #f
  (lambda () (set! closes (+ closes 1))
   (call/cc (lambda (k) (set! close-k k) (leave 99))))))
 (call/cc (lambda (escape) (set! leave escape)
  (call-with-values (lambda () (call-with-port p (lambda (q) (values 7 8)))) list)))') == '99'
	assert cio_review_text(mut vm, '(close-k)') == '(7 8)'
	assert cio_review_text(mut vm, '(close-k 1 2 3)') == '(7 8)'
	assert cio_review_text(mut vm, 'closes') == '1'
	cio_review_clean(vm, vm.lookup('p') or { panic(err.msg()) })
}

fn test_cio_review_controller_body_error_and_escape_follow_nonreturning_open_port_policy() {
	mut vm := new()
	vm.eval('(define closes 0) (define saved #f)
 (define p (make-custom-binary-output-port "nonreturn" (lambda (b s n) n) #f #f
  (lambda () (set! closes (+ closes 1)) (values))))') or { panic(err.msg()) }
	port := vm.lookup('p') or { panic(err.msg()) }
	if _ := vm.eval('(call-with-port p (lambda (q) (put-u8 q 65) (car 0)))') {
		assert false
	}
	assert cio_review_text(mut vm, '(list closes (output-port-open? p))') == '(0 #t)'
	cio_review_clean(vm, port)
	assert cio_review_text(mut vm, '(call/cc (lambda (escape)
  (call-with-port p (lambda (q)
   (call/cc (lambda (k) (set! saved k) (escape 17)))))))') == '17'
	vm.eval('(put-u8 p 66)') or { panic(err.msg()) }
	assert cio_review_text(mut vm, '(saved 42)') == '42'
	assert cio_review_text(mut vm, '(list closes (output-port-open? p))') == '(1 #f)'
	cio_review_clean(vm, port)
}

fn test_cio_review_controller_close_callback_error_closes_resource_and_preserves_binding_cleanup() {
	mut vm := new()
	vm.eval('(define closes 0)
 (define p (make-custom-binary-output-port "close-error" (lambda (b s n) n) #f #f
  (lambda () (set! closes (+ closes 1)) (car 0))))') or { panic(err.msg()) }
	port := vm.lookup('p') or { panic(err.msg()) }
	resource := custom_output_resource(port)
	if _ := vm.eval('(call-with-port p (lambda (q) (values 7 8)))') {
		assert false
	}
	assert port.output_pointer().closed && resource.closed && isnil(resource.active)
	cio_review_clean(vm, port)
	vm.close_output_port(port) or { panic(err.msg()) }
	assert cio_review_text(mut vm, 'closes') == '1'
}

fn test_cio_review_zero_progress_remains_subject_to_instruction_budget_and_recovers() {
	mut vm := new_with_options(Options{ max_steps: 2500, max_frames: 32 }) or { panic(err.msg()) }
	vm.eval('(define zero #t) (define calls 0)
 (define p (make-custom-binary-output-port "zero-loop"
  (lambda (b s n) (set! calls (+ calls 1)) (if zero 0 n)) #f #f #f))') or { panic(err.msg()) }
	if _ := vm.eval('(put-u8 p 65)') {
		assert false
	} else {
		assert err.msg().contains('step limit')
	}
	port := vm.lookup('p') or { panic(err.msg()) }
	cio_review_clean(vm, port)
	assert (vm.lookup('calls') or { panic(err.msg()) }).whole() > 1
	vm.eval('(set! zero #f) (put-u8 p 66)') or { panic(err.msg()) }
	cio_review_clean(vm, port)
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_cio_review_zero_progress_cancellation_releases_lease_without_resetting_control_budget() {
	mut background := context.background()
	mut ctx, cancel := context.with_cancel(mut background)
	defer { cancel() }
	mut vm := new()
	vm.register('cio-cancel-now', fn [cancel] (mut _inner VM, _args []Value) !Value {
		cancel()
		return unspecified()
	}) or { panic(err.msg()) }
	vm.eval('(define stopping #t)
 (define p (make-custom-binary-output-port "cancel"
  (lambda (b s n) (if stopping (begin (cio-cancel-now) 0) n)) #f #f #f))') or { panic(err.msg()) }
	if _ := vm.with_context(mut ctx, fn (mut inner VM) !Value { return inner.eval('(put-u8 p 65)') }) {
		assert false
	} else {
		assert err is CancellationRequest && is_control_transfer(err)
	}
	port := vm.lookup('p') or { panic(err.msg()) }
	cio_review_clean(vm, port)
	vm.eval('(set! stopping #f) (put-u8 p 66)') or { panic(err.msg()) }
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_cio_review_many_short_writes_use_bounded_frames_on_same_machine() {
	mut vm := new_with_options(Options{ max_steps: 100000, max_frames: 16 }) or { panic(err.msg()) }
	assert cio_review_text(mut vm, '(define calls 0)
 (define p (make-custom-binary-output-port "many"
  (lambda (b s n) (set! calls (+ calls 1)) 1) #f #f #f))
 (put-bytevector p (make-bytevector 1000 7)) calls') == '1000'
	port := vm.lookup('p') or { panic(err.msg()) }
	cio_review_clean(vm, port)
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_cio_review_retained_scalar_and_source_buffers_survive_gc_and_later_operations() {
	mut vm := new()
	assert cio_review_text(mut vm, '(define retained (quote ()))
 (define source (bytevector 10 20 30))
 (define p (make-custom-binary-output-port "retain"
  (lambda (b s n) (set! retained (cons b retained)) n) #f #f #f))
 (put-u8 p 0) (put-u8 p 255) (put-bytevector p source 1 1)
 (reverse retained)') == '(#u8(0) #u8(255) #u8(10 20 30))'
	gc_collect()
	assert cio_review_text(mut vm, '(bytevector-u8-set! source 0 77)
 (put-u8 p 42) (reverse retained)') == '(#u8(0) #u8(255) #u8(77 20 30) #u8(42))'
	vm.close_output_port(vm.lookup('p') or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_cio_review_borrowed_caller_operations_do_not_publish_dead_caches_or_retained_buffers() {
	mut vm := new()
	vm.eval('(define retained (quote ()))') or { panic(err.msg()) }
	callback := vm.eval('(lambda (b s n) (set! retained (cons b retained)) n)') or { panic(err.msg()) }
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		port := vm.make_custom_binary_output_port('borrowed', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
		vm.write_u8(port, 65) or { panic(err.msg()) }
		vm.write_bytevector(port, bytevector([u8(1), 2]), 0, 2) or { panic(err.msg()) }
		assert cio_review_text(mut vm, '(reverse retained)') == '(#u8(65) #u8(1 2))'
		vm.close_output_port(port) or { panic(err.msg()) }
		// Explicit arena ownership: do not retain these buffers after freeing it.
		vm.define('retained', nil_value()) or { panic(err.msg()) }
		cio_review_clean(vm, port)
		region.pop()
		region.free()
	}
	gc_collect()
	port := vm.make_custom_binary_output_port('persistent', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
	vm.write_u8(port, 90) or { panic(err.msg()) }
	assert cio_review_text(mut vm, 'retained') == '(#u8(90))'
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_cio_review_validation_failure_has_no_callback_effects_and_foreign_optional_callbacks_rejected() {
	mut vm := new()
	mut foreign := new()
	vm.eval('(define writes 0) (define gets 0) (define sets 0)
 (define p (make-custom-binary-output-port "validation"
  (lambda (b s n) (set! writes (+ writes 1)) n)
  (lambda () (set! gets (+ gets 1)) 0)
  (lambda (x) (set! sets (+ sets 1))) #f))') or { panic(err.msg()) }
	for source in ['(put-u8 p -1)', '(put-u8 p 256)', '(put-u8 p 1.0)',
		'(put-bytevector p #u8(1 2) 1 2)', '(write-bytevector #u8(1 2) p 2 1)',
		'(set-port-position! p -1)', '(set-port-position! p 1.0)', '(put-u8 p 1 2)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	assert cio_review_text(mut vm, '(list writes gets sets)') == '(0 0 0)'
	write_callback := vm.eval('(lambda (b s n) n)') or { panic(err.msg()) }
	foreign_callback := foreign.eval('(lambda args 0)') or { panic(err.msg()) }
	for index in 0 .. 3 {
		mut callbacks := [boolean(false), boolean(false), boolean(false)]
		callbacks[index] = foreign_callback
		if _ := vm.make_custom_binary_output_port('foreign-option', write_callback, callbacks[0], callbacks[1], callbacks[2]) {
			assert false
		}
	}
	port := vm.lookup('p') or { panic(err.msg()) }
	cio_review_clean(vm, port)
	vm.close_output_port(port) or { panic(err.msg()) }
}
