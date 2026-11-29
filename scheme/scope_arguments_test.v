module scheme

import arena
import reader

struct ScopeArgumentObservation {
	text string
	message string
	steps int
}

// Execute an independently compiled copy through the original closure protocol.
// This transformation belongs only to tests, including the zero-argument case.
fn scope_arguments_as_closures(mut function Function) int {
	mut converted := 0
	for i in 0 .. function.children.len {
		mut child := function.children[i]
		converted += scope_arguments_as_closures(mut child)
	}
	for i in 0 .. function.instructions.len {
		ins := function.instructions[i]
		op := match ins.op {
			.scope_function { Op.closure }
			.scope_call { Op.call }
			.scope_tail { Op.tail_call }
			else { ins.op }
		}
		function.instructions[i] = Instruction{...ins, op: op}
		if ins.op == .scope_function { converted++ }
	}
	return converted
}

fn scope_arguments_observe(source string, reference bool, limit int, frames int) !ScopeArgumentObservation {
	mut vm := new_with_options(Options{max_steps: limit, max_frames: frames})!
	context := vm.next_context()
	// Compile all forms now: a staged source driver would not yet contain the
	// binding instructions that the reference must replace.
	doc := reader.read_all(source)!
	mut function := compile_program(vm.new_code(doc, context, unsafe { nil }, ''), doc.forms)
	if reference { assert scope_arguments_as_closures(mut function) > 0 }
	mut machine := Machine{function: function, context: context, logical_context: context}
	entry := vm.enter_program(mut machine)!
	defer { vm.leave_entry(entry) }
	mut message := ''
	value := machine.run(mut vm) or { message = err.msg(); unspecified() }
	return ScopeArgumentObservation{text: if message == '' { write(value)! } else { '' }, message: message, steps: machine.steps}
}

fn test_scope_arguments_match_closure_results_and_exact_virtual_steps() {
	for source, expected in {
		'(let ((a 20)(b 22)) (+ a b))': '42'
		'(let ((x 10)) (let ((x (+ x 1))(y x)) (list x y)))': '(11 10)'
		'(define x 1)(let ((a(begin(set! x(+ x 1)) x))(b(begin(set! x(* x 2)) x))) (list a b x))': '(2 4 4)'
		'(let ((x 20)) (list 1 (let ((a 2)) (+ a x)) (let ((b 3)(c 4)) (+ b c x))))': '(1 22 27)'
		'(let ((x 7)) (let () (let ((a x)) (+ a x))))': '14'
		'(let ((f(lambda(x)(+ x 1)))(x 20)) (let ((y(f x))) (+ x y)))': '41'
		'(let ((x 2)) (define y (+ x 1)) (+ x y))': '5'
		'(let loop ((n 20)(a 0)) (if (= n 0) a (let ((x n)) (loop (- n 1) (+ a x)))))': '210'
	} {
		actual := scope_arguments_observe(source, false, 0, 0)!
		original := scope_arguments_observe(source, true, 0, 0)!
		assert actual.message == '' && actual.text == expected, source
		assert actual.text == original.text && actual.steps == original.steps, source
	}
}

fn test_scope_arguments_preserve_step_frame_errors_and_source_locations() {
	for source in ['(define(f n)(let ((a n)(b(+ n 1))) (+ a b)))(f 20)',
		'(let ((a 1)) (let ((b 2)) (let ((c 3)) (+ a b c))))',
		'(let ((a(car 0))) (+ a 1))', '(let ((a 1)) (+ a x) (define x 2))'] {
		for frames in [0, 1, 2] {
			for limit in 0 .. 48 {
				actual := scope_arguments_observe(source, false, limit, frames)!
				original := scope_arguments_observe(source, true, limit, frames)!
				assert actual.text == original.text && actual.message == original.message, '${source}/${limit}/${frames}'
				assert actual.steps == original.steps, '${source}/${limit}/${frames}'
			}
		}
	}
}

fn test_scope_arguments_keep_pending_function_across_multishot_initializers() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define saved #f)(define ticks 0)(define x 10)
 (define(work) (let ((a(call/cc(lambda(k)(set! saved k) 1)))
                    (b(begin(set! ticks(+ ticks 1)) x))) (list a b ticks)))')!
	assert write(vm.eval('(work)')!)! == '(1 10 1)'
	vm.eval('(set! x 20)')!
	gc_collect()
	assert write(vm.call(vm.lookup('saved')!, [integer(7)])!)! == '(7 20 2)'
	gc_collect()
	assert write(vm.call(vm.lookup('saved')!, [integer(9)])!)! == '(9 20 3)'
	assert vm.eval('(+ 20 22)')!.whole() == 42
}

fn test_scope_arguments_keep_fresh_escaped_locations_and_gc_roots() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.eval('(define(make n) (let ((x n)(v(vector n)))
 (lambda(d) (set! x(+ x d)) (vector-set! v 0 x) v)))
 (define a(make 1))(define b(make 100))')!
	a := vm.call(vm.lookup('a')!, [integer(2)])!
	b := vm.call(vm.lookup('b')!, [integer(4)])!
	gc_collect()
	assert a.vector_pointer().items[0].whole() == 3
	assert b.vector_pointer().items[0].whole() == 104
	assert vm.call(vm.lookup('a')!, [integer(5)])!.pointer() == a.pointer()
	assert a.vector_pointer().items[0].whole() == 8
	assert b.vector_pointer().items[0].whole() == 104
	vm.eval('(define saved #f)(define(make-again)
 (let ((x(call/cc(lambda(k)(set! saved k) 10)))) (lambda(d)(set! x(+ x d)) x)))')!
	first := vm.call(vm.lookup('make-again')!, [])!
	second := vm.call(vm.lookup('saved')!, [integer(100)])!
	assert vm.call(first, [integer(1)])!.whole() == 11
	assert vm.call(second, [integer(2)])!.whole() == 102
}

fn scope_arguments_host_reentry(mut vm VM, _args []Value) !Value {
	mut temporary := arena.new()
	temporary.push()
	defer { temporary.pop(); temporary.free() }
	return vm.eval('(let ((a 20)(b 22)) (+ a b))')
}

fn test_scope_arguments_survive_borrowed_arena_reentry_and_saved_continuations() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	vm.register('host-entry', scope_arguments_host_reentry)!
	// Continuations and their code stay in the VM's durable allocator. The
	// host initializer borrows and releases another arena while this scope's
	// private function is pending on the outer machine's operand stack.
	vm.eval('(define saved #f)(define(work)
 (let ((x(call/cc(lambda(k)(set! saved k) 1))) (y(host-entry))) (+ x y)))')!
	assert vm.call(vm.lookup('work')!, [])!.whole() == 43
	gc_collect()
	assert vm.call(vm.lookup('saved')!, [integer(10)])!.whole() == 52
	assert vm.active.len == 0
	assert vm.eval('(let ((x 40)) (+ x 2))')!.whole() == 42
}

fn test_scope_arguments_preserve_dynamic_extents_macros_and_vile_frontend() {
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 0})!
	assert write(vm.eval('(define trace(list))(define p(make-parameter 1))
 (define saved #f)
 (let ((x(dynamic-wind(lambda()(set! trace(cons 1 trace)))
         (lambda()(parameterize((p 7)) (call/cc(lambda(k)(set! saved k)(p)))))
         (lambda()(set! trace(cons 2 trace)))))) (list x (p) (reverse trace)))')!)! == '(7 1 (1 2))'
	assert write(vm.call(vm.lookup('saved')!, [integer(9)])!)! == '(9 1 (1 2 1 2))'
	assert vm.eval('(define-syntax bind-add(syntax-rules()((_ n)
 (let ((x n)(y 2)) (+ x y))))) (let ((x 99)) (bind-add 40))')!.whole() == 42
	vm.eval_alt('work := fn(x) { let((y(x + 1), z(x + 2)), { x + y + z }) }')!
	assert vm.call(vm.lookup('work')!, [integer(10)])!.whole() == 33
}

fn scope_arguments_deny_entry(mut vm VM, mut machine Machine) ! {
	mut denied := arena.new(limits: arena.ChunkLimits{max_live_bytes: 0})
	denied.push()
	defer { denied.pop(); denied.free() }
	machine.call_scope(mut vm, 1, false)!
}

fn test_scope_arguments_denial_preserves_pending_arguments_and_caller() {
	mut bounded := new_bounded(Options{}, arena.ChunkLimits{max_live_bytes: 32 * 1024 * 1024})!
	defer { bounded.close() or { panic(err) } }
	bounded.run(fn (mut vm VM) !Value {
		function := vm.eval('(lambda(a)(+ a 1))')!.procedure_pointer().function
		caller := &Function{code: &Code{}}
		parent := &Environment{slots: [integer(9)], escaped: true}
		mut machine := Machine{function: caller, env: parent,
			stack: [payload_value(.scope_function, function), integer(41)], frames: []CallFrame{cap: 1}}
		mut denied := false
		scope_arguments_deny_entry(mut vm, mut machine) or { assert err is ResourceLimitRequest; denied = true }
		assert denied && machine.stack.len == 2 && machine.stack[1].whole() == 41
		assert machine.stack[0].pointer() == voidptr(function)
		assert voidptr(machine.function) == voidptr(caller) && voidptr(machine.env) == voidptr(parent)
		assert machine.frames.len == 0 && parent.slots[0].whole() == 9
		return vm.eval('(+ 20 22)')
	})!
}
