module scheme

import context
import arena
import os
import time

fn assert_cancellation_request(err IError) {
	assert err is CancellationRequest, err.msg()
	assert is_control_transfer(err)
	if err is CancellationRequest {
		assert err.reason !is none
	}
}

fn test_precanceled_host_scope_does_not_run_work_and_restores_plain_evaluation() {
	mut background := context.background()
	mut ctx, cancel := context.with_cancel(mut background)
	defer { cancel() }
	cancel()
	mut vm := new()
	if _ := vm.with_context(mut ctx, fn (mut _vm VM) !Value {
		return failure('pre-canceled work ran')
	}) {
		assert false
	} else {
		assert_cancellation_request(err)
	}
	assert isnil(vm.system.evaluation)
	assert vm.eval('(+ 20 22)') or { panic(err) }.whole() == 42
}

fn test_cancellation_after_host_callback_stops_both_frontends() {
	for alt in [false, true] {
		mut background := context.background()
		mut ctx, cancel := context.with_cancel(mut background)
		defer { cancel() }
		mut vm := new_with_options(Options{ max_steps: 10000 }) or { panic(err) }
		vm.register('stop-now', fn [cancel] (mut _vm VM, _args []Value) !Value {
			cancel()
			return unspecified()
		}) or { panic(err) }
		vm.eval('(define observed #f)') or { panic(err) }
		if _ := vm.with_context(mut ctx, fn [alt] (mut vm VM) !Value {
			return if alt {
				vm.eval_alt('stop-now()\nobserved=#t')
			} else {
				vm.eval('(stop-now) (set! observed #t)')
			}
		}) {
			assert false
		} else {
			assert_cancellation_request(err)
		}
		assert !vm.eval('observed') or { panic(err) }.is_true()
		assert vm.active.len == 0 && isnil(vm.system.evaluation)
	}
}

fn test_saved_continuation_uses_the_current_host_context() {
	mut background := context.background()
	mut ctx, cancel := context.with_cancel(mut background)
	defer { cancel() }
	mut vm := new()
	result := vm.with_context(mut ctx, fn (mut vm VM) !Value {
		return vm.eval('(define saved #f) (+ 100 (call/cc (lambda(k)(set! saved k) 1)))')
	}) or { panic(err) }
	assert result.whole() == 101
	cancel()
	assert vm.call(vm.lookup('saved') or { panic(err) }, [integer(2)]) or { panic(err) }.whole() == 102
}

@[heap]
struct CancellationProbe {
mut:
	queries      int
	done_queries int
	work_done    int
}

struct ProbeContext {
	done_signal chan int
mut:
	probe  &CancellationProbe
	reason string
}

fn (mut ctx ProbeContext) done() chan int {
	ctx.probe.done_queries++
	return ctx.done_signal
}

fn (mut ctx ProbeContext) err() IError {
	ctx.probe.queries++
	return error(ctx.reason)
}

fn test_context_error_is_queried_only_after_signal_and_uses_live_host_state() {
	probe := &CancellationProbe{}
	mut ctx := ProbeContext{ probe: probe, reason: 'old reason' }
	mut vm := new()
	result := vm.with_context(mut ctx, fn (mut vm VM) !Value { return vm.eval('42') }) or { panic(err) }
	assert result.whole() == 42 && probe.queries == 0
	mut ctx_ref := &ctx
	vm.register('signal-stop', fn [mut ctx_ref] (mut _vm VM, _args []Value) !Value {
		ctx_ref.reason = 'new reason'
		ctx_ref.done_signal.close()
		return unspecified()
	}) or { panic(err) }
	if _ := vm.with_context(mut ctx, fn (mut vm VM) !Value { return vm.eval('(signal-stop) 99') }) {
		assert false
	} else {
		assert_cancellation_request(err)
		assert err.msg().contains('new reason'), err.msg()
	}
	assert probe.queries == 1
}

fn test_cached_context_signal_is_acquired_once_and_open_context_never_queries_error() {
	mut ctx := &ProbeContext{ probe: &CancellationProbe{}, reason: 'not canceled' }
	mut vm := new()
	result := vm.with_context(mut ctx, fn (mut vm VM) !Value {
		vm.eval('(let loop ((n 1000)) (if (= n 0) 0 (loop (- n 1))))')!
		vm.eval_alt('20+20')!
		return vm.call(vm.lookup('+')!, [integer(20), integer(22)])
	}) or { panic(err) }
	assert result.whole() == 42
	assert ctx.probe.done_queries == 1
	assert ctx.probe.queries == 0
	assert isnil(vm.system.evaluation)
}

fn test_independent_nested_context_cancel_restores_live_parent_scope() {
	mut outer := &ProbeContext{ probe: &CancellationProbe{}, reason: 'outer canceled' }
	mut inner := &ProbeContext{ probe: &CancellationProbe{}, reason: 'inner canceled' }
	mut vm := new()
	vm.register('stop-inner', fn [mut inner] (mut _vm VM, _args []Value) !Value {
		inner.done_signal.close()
		return unspecified()
	}) or { panic(err) }
	result := vm.with_context(mut outer, fn [mut inner] (mut vm VM) !Value {
		parent := vm.system.evaluation
		if _ := vm.with_context(mut inner, fn (mut vm VM) !Value {
			return vm.eval('(stop-inner) 0')
		}) {
			return failure('inner context did not cancel')
		} else {
			assert_cancellation_request(err)
			assert err.msg().contains('inner canceled')
		}
		assert voidptr(vm.system.evaluation) == voidptr(parent)
		return vm.eval('42')
	}) or { panic(err) }
	assert result.whole() == 42
	assert outer.probe.queries == 0 && inner.probe.queries == 1
	assert isnil(vm.system.evaluation) && vm.active.len == 0
}

fn test_inner_independent_scope_observes_canceled_active_parent() {
	mut outer := &ProbeContext{ probe: &CancellationProbe{}, reason: 'parent reason' }
	mut inner := &ProbeContext{ probe: &CancellationProbe{}, reason: 'child reason' }
	mut vm := new()
	vm.register('stop-parent', fn [mut outer] (mut _vm VM, _args []Value) !Value {
		outer.done_signal.close()
		return unspecified()
	}) or { panic(err) }
	if _ := vm.with_context(mut outer, fn [mut inner] (mut vm VM) !Value {
		return vm.with_context(mut inner, fn (mut vm VM) !Value {
			return vm.eval('(stop-parent) 99')
		})
	}) {
		assert false
	} else {
		assert_cancellation_request(err)
		assert err.msg().contains('parent reason')
	}
	assert inner.probe.queries == 0 && outer.probe.queries == 1
	assert !inner.done_signal.closed
	assert isnil(vm.system.evaluation) && vm.active.len == 0
	assert vm.eval('42') or { panic(err) }.whole() == 42
}

fn test_derived_standard_contexts_cancel_with_their_parent() {
	mut background := context.background()
	mut parent, cancel_parent := context.with_cancel(mut background)
	defer { cancel_parent() }
	mut child, cancel_child := context.with_cancel(mut parent)
	defer { cancel_child() }
	mut vm := new()
	vm.register('stop-parent', fn [cancel_parent] (mut _vm VM, _args []Value) !Value {
		cancel_parent()
		return unspecified()
	}) or { panic(err) }
	if _ := vm.with_context(mut parent, fn [mut child] (mut vm VM) !Value {
		return vm.with_context(mut child, fn (mut vm VM) !Value {
			return vm.eval('(stop-parent) 99')
		})
	}) {
		assert false
	} else {
		assert_cancellation_request(err)
	}
	mut parent_done := parent.done()
	mut child_done := child.done()
	assert parent_done.closed && child_done.closed
	assert isnil(vm.system.evaluation)
}

struct WorkFailure {
	Error
	marker int
}

fn (failure &WorkFailure) msg() string { return 'original work failure' }

fn test_work_failure_wins_over_postwork_cancellation_and_scope_restores_on_exit() {
	mut ctx := &ProbeContext{ probe: &CancellationProbe{}, reason: 'canceled after failure' }
	mut vm := new()
	if _ := vm.with_context(mut ctx, fn [mut ctx] (mut _vm VM) !Value {
		ctx.done_signal.close()
		return WorkFailure{ marker: 42 }
	}) {
		assert false
	} else {
		assert err is WorkFailure
		if err is WorkFailure {
			assert err.marker == 42
		}
	}
	assert ctx.probe.queries == 0
	assert isnil(vm.system.evaluation)
	mut native_ctx := &ProbeContext{ probe: &CancellationProbe{}, reason: 'native canceled' }
	vm.register('fail-and-cancel', fn [mut native_ctx] (mut _vm VM, _args []Value) !Value {
		native_ctx.done_signal.close()
		return WorkFailure{ marker: 43 }
	}) or { panic(err) }
	if _ := vm.with_context(mut native_ctx, fn (mut vm VM) !Value {
		return vm.call(vm.lookup('fail-and-cancel')!, [])
	}) {
		assert false
	} else {
		assert err is WorkFailure
		if err is WorkFailure {
			assert err.marker == 43
		}
	}
	assert native_ctx.probe.queries == 0 && isnil(vm.system.evaluation)
	mut open := &ProbeContext{ probe: &CancellationProbe{}, reason: 'still open' }
	if _ := vm.with_context(mut open, fn (mut vm VM) !Value { return vm.eval('(exit 7)') }) {
		assert false
	} else {
		assert err is ExitRequest
		if err is ExitRequest {
			assert err.status == 7
		}
	}
	assert open.probe.queries == 0 && isnil(vm.system.evaluation)
	assert vm.eval('42') or { panic(err) }.whole() == 42
}

fn test_postwork_empty_evaluation_and_direct_native_call_detect_cancellation() {
	for mode in 0 .. 3 {
		mut ctx := &ProbeContext{ probe: &CancellationProbe{}, reason: 'direct scope cancel' }
		mut vm := new()
		vm.register('stop-native', fn [mut ctx] (mut _vm VM, _args []Value) !Value {
			ctx.done_signal.close()
			ctx.probe.work_done++
			return integer(99)
		}) or { panic(err) }
		if _ := vm.with_context(mut ctx, fn [mode, mut ctx] (mut vm VM) !Value {
			if mode == 2 { return vm.call(vm.lookup('stop-native')!, []) }
			ctx.done_signal.close()
			return if mode == 0 { integer(99) } else { vm.eval('')! }
		}) {
			assert false, mode.str()
		} else {
			assert_cancellation_request(err)
		}
		assert ctx.probe.queries == 1
		if mode == 2 {
			assert ctx.probe.work_done == 1
		}
		assert isnil(vm.system.evaluation) && vm.active.len == 0
	}
}

fn test_native_reentry_inherits_the_context_and_continuations_do_not_capture_it() {
	mut old := &ProbeContext{ probe: &CancellationProbe{}, reason: 'old context' }
	mut vm := new()
	vm.with_context(mut old, fn (mut vm VM) !Value {
		return vm.eval('(define saved #f) (define hook (lambda () 0))
		 (+ 100 (begin (call/cc (lambda (k) (set! saved k) 1)) (hook)))')
	}) or { panic(err) }
	old.done_signal.close()
	assert vm.call(vm.lookup('saved') or { panic(err) }, [integer(1)]) or { panic(err) }.whole() == 100
	mut current := &ProbeContext{ probe: &CancellationProbe{}, reason: 'new context' }
	vm.register('hook', fn [mut current] (mut _vm VM, _args []Value) !Value {
		current.done_signal.close()
		return integer(2)
	}) or { panic(err) }
	vm.register('reenter', fn (mut vm VM, _args []Value) !Value {
		return vm.call(vm.lookup('saved')!, [integer(2)])
	}) or { panic(err) }
	if _ := vm.with_context(mut current, fn (mut vm VM) !Value { return vm.eval('(reenter)') }) {
		assert false
	} else {
		assert_cancellation_request(err)
		assert err.msg().contains('new context')
	}
	assert old.probe.queries == 0 && current.probe.queries == 1
	assert isnil(vm.system.evaluation) && vm.active.len == 0
	assert vm.eval('42') or { panic(err) }.whole() == 42
}

fn test_file_entries_preserve_typed_cancellation_in_both_frontends() {
	path := os.join_path(os.temp_dir(), 'vile-cancel-source-${os.getpid()}-${time.sys_mono_now()}')
	defer { os.rm(path) or {} }
	for alt in [false, true] {
		os.write_file(path, if alt {
			'stop-now()\nobserved=#t'
		} else {
			'(stop-now) (set! observed #t)'
		}) or { panic(err) }
		mut ctx := &ProbeContext{ probe: &CancellationProbe{}, reason: 'file canceled' }
		mut vm := new()
		vm.eval('(define observed #f)') or { panic(err) }
		vm.register('stop-now', fn [mut ctx] (mut _vm VM, _args []Value) !Value {
			ctx.done_signal.close()
			return unspecified()
		}) or { panic(err) }
		if _ := vm.with_context(mut ctx, fn [path, alt] (mut vm VM) !Value {
			return vm.eval_file_as(path, if alt { .vile } else { .scheme })
		}) {
			assert false
		} else {
			assert_cancellation_request(err)
		}
		assert !vm.eval('observed') or { panic(err) }.is_true()
		assert isnil(vm.system.evaluation) && vm.active.len == 0
	}
}

fn test_cancellation_closes_managed_files_skips_user_winders_and_cleans_pending_exit() {
	path := os.join_path(os.temp_dir(), 'vile-cancel-output-${os.getpid()}-${time.sys_mono_now()}')
	defer { os.rm(path) or {} }
	for pending_exit in [false, true] {
		mut ctx := &ProbeContext{ probe: &CancellationProbe{}, reason: 'file scope canceled' }
		mut hooks := &CancellationProbe{}
		mut vm := new_with_options(Options{
			exit_handler: fn [mut hooks] (mut _vm VM, _request ExitRequest) ! { hooks.queries++ }
		}) or { panic(err) }
		base := vm.open_output_string() or { panic(err) }
		vm.set_output_port(base) or { panic(err) }
		vm.define('path', string_value(path)) or { panic(err) }
		vm.eval("(define held #f) (define log '())") or { panic(err) }
		vm.register('stop-now', fn [mut ctx] (mut _vm VM, _args []Value) !Value {
			ctx.done_signal.close()
			return unspecified()
		}) or { panic(err) }
		mut descriptors := 0
		$if linux {
			descriptors = os.ls('/proc/self/fd') or { panic(err) }.len
		}
		if _ := vm.with_context(mut ctx, fn [pending_exit] (mut vm VM) !Value {
			return vm.eval(if pending_exit {
				'(dynamic-wind (lambda () 0)
				 (lambda () (call-with-output-file path (lambda (p)
				  (set! held p) (display "buffered" p) (exit 7))))
				 (lambda () (stop-now)))'
			} else {
				'(dynamic-wind (lambda () (set! log (cons \'before log)))
				 (lambda () (call-with-output-file path (lambda (p)
				  (set! held p) (display "buffered" p) (stop-now))))
				 (lambda () (set! log (cons \'after log))))'
			})
		}) {
			assert false
		} else {
			assert_cancellation_request(err)
		}
		assert hooks.queries == 0
		held := vm.lookup('held') or { panic(err) }
		assert held.output_pointer().closed && !held.output_pointer().file.is_opened
		assert os.read_file(path) or { panic(err) } == 'buffered'
		assert eqv(vm.current_output_port() or { panic(err) }, base)
		assert isnil(vm.ports.bindings) && isnil(vm.system.evaluation) && vm.active.len == 0
		if !pending_exit {
			assert write(vm.eval('log') or { panic(err) }) or { panic(err) } == '(before)'
		}
		$if linux {
			assert os.ls('/proc/self/fd') or { panic(err) }.len == descriptors
		}
	}
}

fn test_threaded_standard_cancellation_and_deadlines_interrupt_instruction_execution() {
	mut background := context.background()
	for deadline in [false, true] {
		mut ctx, cancel := if deadline {
			context.with_timeout(mut background, 20 * time.millisecond)
		} else {
			context.with_cancel(mut background)
		}
		defer { cancel() }
		started := chan int{cap: 1}
		cancel_worker := spawn fn (started chan int, cancel context.CancelFn, deadline bool) {
			if deadline { return }
			if deadline { return }
			_ := <-started
			if !deadline {
				time.sleep(5 * time.millisecond)
				cancel()
			}
		}(started, cancel, deadline)
		mut vm := new_with_options(Options{ max_steps: 50000000, max_frames: 10 }) or { panic(err) }
		vm.register('started', fn [started] (mut _vm VM, _args []Value) !Value {
			started <- 1
			return unspecified()
		}) or { panic(err) }
		if _ := vm.with_context(mut ctx, fn (mut vm VM) !Value {
			return vm.eval('(started) (let loop () (loop))')
		}) {
			assert false
		} else {
			assert_cancellation_request(err)
			assert err.msg().contains(if deadline { 'deadline' } else { 'canceled' })
		}
		cancel_worker.wait()
		assert isnil(vm.system.evaluation) && vm.active.len == 0
	}
}

fn cancellation_region_text(region &arena.Arena, mut ctx ProbeContext) !string {
	region.push()
	defer { region.pop() }
	mut vm := new()
	value := vm.with_context(mut ctx, fn (mut vm VM) !Value {
		gc_collect()
		return vm.eval('(list "region" (+ 20 22))')
	})!
	return write(value)
}

fn test_host_context_outside_gc_free_vm_regions_remains_live_after_resets() {
	mut ctx := &ProbeContext{ probe: &CancellationProbe{}, reason: 'host alive' }
	mut region := arena.new(chunk_size: 1024 * 1024)
	defer { region.free() }
	for _ in 0 .. 16 {
		assert !region.owns(ctx)
		borrowed := cancellation_region_text(&region, mut ctx) or { panic(err) }
		owned := borrowed.clone()
		region.reset()
		assert region.used() == 0 && region.capacity() == 1024 * 1024
		assert owned == '("region" 42)'
		unsafe { owned.free() }
	}
	assert ctx.probe.done_queries == 16 && ctx.probe.queries == 0
	ctx.done_signal.close()
	region.push()
	mut vm := new()
	mut borrowed := ''
	if _ := vm.with_context(mut ctx, fn (mut vm VM) !Value { return vm.eval('99') }) {
		assert false
	} else {
		assert_cancellation_request(err)
		borrowed = err.msg()
	}
	region.pop()
	owned := borrowed.clone()
	region.free()
	assert owned == 'evaluation canceled: host alive'
	unsafe { owned.free() }
}

fn test_standard_timer_context_outlives_a_freed_vm_region_after_cancel_returns() {
	// The standard timer goroutine sleeps until its original deadline even
	// after cancel() returns. Its context and channel must stay outside region.
	mut background := context.background()
	mut ctx, cancel := context.with_timeout(mut background, 30 * time.millisecond)
	defer { cancel() }
	cancel()
	mut region := arena.new()
	region.push()
	mut vm := new()
	if _ := vm.with_context(mut ctx, fn (mut vm VM) !Value {
		return failure('pre-canceled work ran')
	}) {
		assert false
	} else {
		assert_cancellation_request(err)
	}
	region.pop()
	region.free()
	time.sleep(40 * time.millisecond)
	mut done := ctx.done()
	assert done.closed
	assert ctx.err().msg().contains('canceled')
}

fn test_open_context_polling_allocates_no_arena_storage() {
	mut ctx := &ProbeContext{ probe: &CancellationProbe{}, reason: 'open context' }
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	region_ref := &region
	mut vm := new()
	result := vm.with_context(mut ctx, fn [region_ref] (mut vm VM) !Value {
		control := vm.system.evaluation
		before := region_ref.used()
		for _ in 0 .. 10000 { control.check_control()! }
		assert region_ref.used() == before
		return integer(42)
	}) or { panic(err) }
	assert result.whole() == 42
	assert ctx.probe.done_queries == 1 && ctx.probe.queries == 0
}
