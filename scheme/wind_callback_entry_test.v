module scheme

import arena
import reader

struct WindEntryObservation {
	text string
	message string
	steps int
}

fn wind_entry_observe_machine(mut vm VM, source string, limit int, frames int) !Value {
	vm.options = Options{...vm.options, max_steps: limit, max_frames: frames}
	context := vm.next_context()
	function := vm.new_source_program(reader.read_all(source)!, context, unsafe { nil }, '', false)!
	mut machine := Machine{function: function, context: context, logical_context: context}
	entry := vm.enter_program(mut machine)!
	defer { vm.leave_entry(entry) }
	mut message := ''
	value := machine.run(mut vm) or { message = err.msg(); unspecified() }
	return vector([integer(machine.steps), string_value(message), string_value(if message == '' { write(value)! } else { '' })])
}

fn wind_entry_observe(source string, bounded_reference bool, limit int, frames int) !WindEntryObservation {
	if bounded_reference {
		mut bounded := new_bounded(Options{}, arena.ChunkLimits{max_live_bytes: 32 * 1024 * 1024})!
		defer { bounded.close() or { panic(err) } }
		result := bounded.run(fn [source, limit, frames] (mut vm VM) !Value {
			return wind_entry_observe_machine(mut vm, source, limit, frames)
		})!
		items := result.vector_pointer().items
		return WindEntryObservation{steps: int(items[0].whole()), message: items[1].as_string()!, text: items[2].as_string()!}
	}
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	items := wind_entry_observe_machine(mut vm, source, limit, frames)!.vector_pointer().items
	return WindEntryObservation{steps: int(items[0].whole()), message: items[1].as_string()!, text: items[2].as_string()!}
}

fn test_wind_callback_entry_matches_full_application_results_errors_and_budgets() {
	for source in [
		'(dynamic-wind (lambda() 1) (lambda() 42) (lambda() 3))',
		'(let((x 0))(dynamic-wind (lambda()(set! x (+ x 1))) (lambda()(set! x (+ x 2))) (lambda()(set! x (+ x 4)))) x)',
		'(call-with-values (lambda()(dynamic-wind (lambda()(values 1 2)) (lambda()(values 20 22)) (lambda()(values)))) +)',
		'(call/cc(lambda(exit)(dynamic-wind (lambda()0) (lambda()(exit 42)) (lambda()0))))',
		'(dynamic-wind (lambda(x)x) (lambda()42) (lambda()0))',
	] {
		for frames in [0, 1, 3] {
			for limit in [0, 1, 2, 5, 10, 16, 24, 32, 48, 64, 128] {
				actual := wind_entry_observe(source, false, limit, frames)!
				reference := wind_entry_observe(source, true, limit, frames)!
				assert actual.text == reference.text && actual.message == reference.message, '${source}/${limit}/${frames}'
				assert actual.steps == reference.steps, '${source}/${limit}/${frames}'
			}
		}
	}
}

fn test_wind_callback_entry_preserves_multishot_before_body_and_after_snapshots() {
	for site in 0 .. 3 {
		mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
		capture := '(call/cc(lambda(k)(if saved #f (set! saved k)) 0))'
		before := if site == 0 { capture } else { '0' }
		body := if site == 1 { capture } else { '0' }
		after := if site == 2 { capture } else { '0' }
		assert vm.eval('(define saved #f)(define path (list))
 (dynamic-wind (lambda()(set! path(cons 1 path)) ${before})
 (lambda()(set! path(cons 2 path)) (+ 42 ${body}))
 (lambda()(set! path(cons 3 path)) ${after}))')!.whole() == 42
		for n in [7, 9] {
			gc_collect()
			assert vm.call(vm.lookup('saved')!, [integer(n)])!.whole() == if site == 1 { 42 + n } else { 42 }
			assert vm.active.len == 0
		}
		expected := ['(1 2 3 2 3 2 3)', '(1 2 3 1 3 1 3)', '(1 2 3)'][site]
		assert write(vm.eval('(reverse path)')!)! == expected
	}
}

fn test_wind_callback_entry_keeps_captured_parents_and_published_locations() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define(make x)
 (dynamic-wind (lambda()(set! x(+ x 1)))
 (lambda()(lambda(d)(set! x(+ x d)) x))
 (lambda()(set! x(+ x 10)))))
 (define a(make 1))(define b(make 100))')!
	gc_collect()
	assert write(vm.eval('(list(a 2)(b 3)(a 4)(b 5))')!)! == '(14 114 18 119)'
}

fn test_wind_callback_entry_keeps_host_rest_primitive_and_foreign_paths() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.register('host-answer', fn (mut _vm VM, args []Value) !Value {
		assert args.len == 0
		return integer(42)
	})!
	assert vm.eval('(dynamic-wind + host-answer (lambda xs xs))')!.whole() == 42
	mut other := new()
	vm.define('foreign', other.eval('(lambda()42)')!)!
	for source in ['(dynamic-wind foreign (lambda()42) (lambda()0))',
		'(dynamic-wind (lambda()0) foreign (lambda()0))',
		'(dynamic-wind (lambda()0) (lambda()42) foreign)'] {
		mut message := ''
		vm.eval(source) or { message = err.msg(); unspecified() }
		assert message.contains('another VM')
		assert vm.active.len == 0
	}
}

fn test_wind_callback_entry_preserves_parameter_extents_and_host_reentry() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.register('host-read', fn (mut vm VM, _args []Value) !Value {
		return vm.eval('(p)')!
	})!
	assert vm.eval('(define p(make-parameter 1))(define saved #f)(define path(list))
 (parameterize((p 10))
 (dynamic-wind (lambda()(set! path(cons(host-read) path)))
 (lambda()(call/cc(lambda(k)(set! saved k) (host-read))))
 (lambda()(set! path(cons(host-read) path)))))')!.whole() == 10
	assert write(vm.eval('(list(p)(reverse path))')!)! == '(1 (10 10))'
	gc_collect()
	assert write(vm.eval('(saved 42)')!)! == '42'
	assert write(vm.eval('(list(p)(reverse path))')!)! == '(1 (10 10 10 10))'
	assert vm.active.len == 0
}

fn test_wind_callback_entry_works_in_vile_syntax() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	assert vm.eval_alt('x:=0\nanswer:=dynamic-wind(fn(){x=x+1},fn(){40+x},fn(){x=x+1})\nanswer+x')!.whole() == 43
}
