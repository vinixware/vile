module scheme

import reader
import arena

struct ValuesForward400Observation {
	text string
	steps int
	error string
	effects string
}

// Execute unchanged bytecode one instruction at a time as an independent
// reference. In particular, do not infer step costs from the proposed plan.
fn values_forward400_observe(source string, single bool, limit int) !ValuesForward400Observation {
	mut vm := new_with_options(Options{max_steps: limit, max_frames: 0})!
	invocation := vm.next_context()
	function := vm.new_source_program(reader.read_all(source)!, invocation, unsafe { nil }, '', false)!
	original := function.instructions.clone()
	mut machine := Machine{function: function, context: invocation, logical_context: invocation}
	entry := vm.enter_program(mut machine)!
	defer { vm.leave_entry(entry) }
	mut message := ''
	mut value := unspecified()
	if single {
		for !machine.finished {
			assert machine.steps < 100000
			ins := machine.function.instructions[machine.ip]
			machine.ip++
			machine.origin = ins.origin
			machine.charge(limit) or { message = machine.located(err).msg(); break }
			machine.execute(mut vm, ins) or { message = machine.located(err).msg(); break }
		}
		if message == '' { value = machine.stack[0] }
	} else {
		value = machine.run(mut vm) or { message = err.msg(); unspecified() }
	}
	assert function.instructions == original
	effect := vm.lookup('effects') or { unspecified() }
	return ValuesForward400Observation{
		text: if message == '' { write(value)! } else { '' }
		steps: machine.steps
		error: message
		effects: write(effect)!
	}
}

fn values_forward400_compare(source string, expected string) ! {
	fast := values_forward400_observe(source, false, 0)!
	plain := values_forward400_observe(source, true, 0)!
	assert fast.error == '' && fast.text == expected, source
	assert fast == plain, source
}

fn test_values_forward400_results_aliases_mutation_and_live_bindings() {
	for source,expected in {
		'(list (call-with-values (lambda()(values)) list) (call-with-values (lambda()(values 42)) list) (call-with-values (lambda()(values 20 22)) +))': '(() (42) 42)'
		'(define pack values)(define bridge call-with-values)(bridge (lambda()(pack 20 21 22)) (lambda x x))': '(20 21 22)'
		'(define v(vector 1))(call-with-values (lambda()(values v v)) (lambda(a b)(vector-set! a 0 42)(list(eq? a b)(vector-ref b 0))))': '(#t 42)'
		'(let((values(lambda(a b)(list a b)))) (call-with-values (lambda()(values 20 22)) list))': '((20 22))'
		'(define p values)(set! values (lambda(a b)99))(call-with-values (lambda()(p 20 22)) +)': '42'
		'(define effects 0)(call-with-values (lambda()(set! effects 1)(values 20 22)) (lambda(a b)(set! effects(+ effects 1))(+ a b effects)))': '44'
	} { values_forward400_compare(source,expected)! }
}

fn test_values_forward400_preserves_each_budget_error_and_effect_boundary() {
	for source in [
		'(define effects 0)(call-with-values (lambda()(set! effects 1)(values 20 22)) (lambda(a b)(set! effects 2)(+ a b)))',
		'(define effects 0)(call-with-values (lambda()(set! effects 1)(values 20 22)) (lambda(a)(set! effects 2)a))',
		'(define effects 0)(call-with-values (lambda()(set! effects 1)(values 20 22)) #f)',
	] {
		full := values_forward400_observe(source,false,0)!
		assert full.steps < 160
		for limit in 0 .. full.steps + 2 {
			fast := values_forward400_observe(source,false,limit)!
			plain := values_forward400_observe(source,true,limit)!
			assert fast == plain, '${limit}: ${source}: ${fast} != ${plain}'
		}
	}
}

fn test_values_forward400_growth_continuations_and_nested_tail_consumers() {
	args := []string{len: 300, init: index.str()}.join(' ')
	values_forward400_compare('(call-with-values (lambda()(values ${args})) (lambda x(length x)))','300')!
	mut vm := new_with_options(Options{max_steps: 0, max_frames: 20000})!
	vm.eval('(define saved #f)(define kept #f)
 (define (producer)(let((x(call/cc(lambda(k)(set! saved k)20))))(values x 22)))
 (define (consumer a b)(set! kept(lambda()a))(+ a b))')!
	assert vm.eval('(call-with-values producer consumer)')!.whole() == 42
	for n in [30,40] {
		gc_collect()
		assert vm.call(vm.lookup('saved')!,[integer(n)])!.whole() == n + 22
		assert vm.call(vm.lookup('kept')!,[])!.whole() == n
	}
	vm.eval('(define (nested n) (if (= n 0) (values 20 22)
 (call-with-values (lambda()(nested(- n 1))) values)))')!
	assert vm.eval('(call-with-values (lambda()(nested 4096)) +)')!.whole() == 42
	assert vm.active.len == 0
}

fn test_values_forward400_repeated_packet_allocation_is_bounded() {
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	defer { region.pop(); region.free() }
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 16})!
	vm.eval('(define (producer)(values 20 22))(define (consumer a b)(+ a b))
 (define (loop n acc)(if (= n 0) acc
 (loop(- n 1)(+ acc(call-with-values producer consumer)))))')!
	procedure := vm.lookup('loop')!
	mut args := [integer(100),integer(0)]
	assert vm.call(procedure,args)!.whole() == 4200
	mut retained := []int{cap: 2}
	for count in [100,10000] {
		container_store_validated(mut args,0,integer(count))
		before := region.used()
		result := vm.call(procedure,args)!
		used := region.used() - before
		assert result.whole() == i64(count) * 42
		retained << used
		println('VALUES400_ALLOCATION ${count} ${used}')
	}
	assert retained[1] <= retained[0] + 512, retained.str()
}

fn test_values_forward400_handoff_preserves_registers_roots_and_private_buffers() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	producer := vm.eval('(lambda()(values 20 22))')!
	consumer := vm.lookup('+')!
	bridge_env := &Environment{slots: [producer,consumer]}
	mut machine := Machine{function: producer.procedure_pointer().function,
		env: &Environment{slots: [integer(99)]},base: 2,steps: 9,
		stack: [integer(9),consumer,integer(88),vm.lookup('values')!,integer(20),integer(22)],
		frames: [CallFrame{function: &call_values_bridge_function,env: bridge_env,ip: 3,base: 1}]}
	frames := machine.frames.clone()
	stack := machine.stack.clone()
	frame_data := machine.frames.data
	stack_data := machine.stack.data
	mut region := arena.new(chunk_size: 4096)
	region.push()
	before := region.used()
	accepted := machine.forward_values_to_consumer(vm,3,2)
	used := region.used() - before
	region.pop()
	region.free()
	assert accepted && used == 0
	assert machine.steps == 10 && machine.ip == 4 && machine.base == 1
	assert machine.origin == reader.no_node && !machine.finished
	assert voidptr(machine.function) == voidptr(&call_values_bridge_function)
	assert voidptr(machine.env) == voidptr(bridge_env)
	assert machine.stack.data == stack_data && machine.stack.len == 4
	assert machine.stack[0].whole() == 9 && machine.stack[1].pointer() == consumer.pointer()
	assert machine.stack[2].whole() == 20 && machine.stack[3].whole() == 22
	for i in 4 .. 6 { assert unsafe { (&Value(stack_data))[i] }.tag == .unspecified }
	assert machine.frames.data == frame_data && machine.frames.len == 0
	dead := unsafe { (&CallFrame(frame_data))[0] }
	assert isnil(dead.function) && isnil(dead.env)
	assert machine.cached == 1 && machine.spares[1].slots[0].tag == .unspecified
	assert frames.len == 1 && frames[0].ip == 3 && frames[0].base == 1
	assert stack.len == 6 && stack[2].whole() == 88 && stack[4].whole() == 20
}

fn test_values_forward400_rejection_preserves_every_machine_register_and_buffer() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	producer := vm.eval('(lambda()(values 20 22))')!
	consumer := vm.lookup('+')!
	for reason in 0 .. 6 {
		vm.options = Options{...vm.options,max_steps: if reason == 0 { 1 } else { 0 }}
		mut machine := Machine{function: producer.procedure_pointer().function,
			env: &Environment{slots: [integer(99)]},base: if reason == 1 { 0 } else { 1 },
			steps: 9,ip: 7,stack: [consumer,vm.lookup('values')!,integer(20),integer(22)],
			frames: if reason == 2 { []CallFrame{} } else {
				[CallFrame{function: if reason == 3 { producer.procedure_pointer().function }
					else { &call_values_bridge_function },
					ip: if reason == 4 { 4 } else { 3 },base: 0}]
			}}
		function := machine.function
		env := machine.env
		stack := machine.stack.clone()
		frames := machine.frames.clone()
		stack_data := machine.stack.data
		frame_data := machine.frames.data
		assert !machine.forward_values_to_consumer(vm,1,if reason == 5 { 1 } else { 2 })
		assert machine.steps == 9 && machine.ip == 7 && machine.cached == 0 && !machine.finished
		assert machine.base == if reason == 1 { 0 } else { 1 }
		assert voidptr(machine.function) == voidptr(function) && voidptr(machine.env) == voidptr(env)
		assert machine.stack.data == stack_data && machine.frames.data == frame_data
		assert machine.stack == stack && machine.frames.len == frames.len
		if frames.len > 0 {
			assert machine.frames[0].ip == frames[0].ip
			assert voidptr(machine.frames[0].function) == voidptr(frames[0].function)
		}
	}
}

fn test_values_forward400_bridge_shares_only_immutable_protocol_across_vms() {
	mut a := new_with_options(Options{max_steps: 0})!
	mut b := new_with_options(Options{max_steps: 0})!
	pa := a.lookup('call-with-values')!.procedure_pointer()
	pb := b.lookup('call-with-values')!.procedure_pointer()
	assert voidptr(pa.function) == voidptr(&call_values_bridge_function)
	assert voidptr(pb.function) == voidptr(&call_values_bridge_function)
	assert voidptr(pa.owner) != voidptr(pb.owner)
	a.eval('(define first #f)(call-with-values (lambda()(values 20 22)) (lambda(a b)(set! first(lambda()a))(+ a b)))')!
	b.eval('(define second #f)(call-with-values (lambda()(values 30 12)) (lambda(a b)(set! second(lambda()b))(+ a b)))')!
	gc_collect()
	assert a.eval('(first)')!.whole() == 20 && b.eval('(second)')!.whole() == 12
	foreign := a.lookup('call-with-values')!
	if _ := b.call(foreign,[]) { assert false }
	assert a.eval('(call-with-values (lambda()(values 1 2)) +)')!.whole() == 3
	assert b.eval('(call-with-values (lambda()(values 3 4)) +)')!.whole() == 7
}

fn test_budget_values401_handoff_requires_two_remaining_charges() {
	mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
	producer := vm.eval('(lambda()(values 20 22))')!
	consumer := vm.lookup('+')!
	for limit in [0,8,9,10,11,12] {
		vm.options = Options{...vm.options,max_steps: limit}
		bridge_env := &Environment{slots: [producer,consumer]}
		mut machine := Machine{function: producer.procedure_pointer().function,
			env: &Environment{slots: [integer(99)]},base: 1,ip: 7,steps: 9,
			stack: [consumer,vm.lookup('values')!,integer(20),integer(22)],
			frames: [CallFrame{function: &call_values_bridge_function,env: bridge_env,ip: 3,base: 0}]}
		stack := machine.stack.clone()
		frame_data := machine.frames.data
		stack_data := machine.stack.data
		env := machine.env
		accepted := machine.forward_values_to_consumer(vm,1,2)
		assert accepted == (limit == 0 || limit >= 11), limit.str()
		if accepted {
			assert machine.steps == 10 && machine.ip == 4 && machine.base == 0
			assert machine.frames.len == 0 && machine.stack.len == 3
			assert machine.stack[0].pointer() == consumer.pointer()
			assert machine.stack[1].whole() == 20 && machine.stack[2].whole() == 22
			machine.apply(mut vm,2,true)!
			assert machine.steps == 11 && machine.finished
			assert machine.stack.len == 1 && machine.stack[0].whole() == 42
		} else {
			assert machine.steps == 9 && machine.ip == 7 && machine.base == 1
			assert machine.frames.len == 1 && machine.stack == stack
			assert voidptr(machine.env) == voidptr(env) && machine.cached == 0
			assert machine.frames.data == frame_data && machine.stack.data == stack_data
		}
	}
}

fn test_budget_values401_repeated_packet_allocation_is_bounded() {
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	defer { region.pop(); region.free() }
	mut vm := new_with_options(Options{max_frames: 16})!
	assert vm.options.max_steps == 1000000
	vm.eval('(define (producer)(values 20 22))(define (consumer a b)(+ a b))
 (define (loop n acc)(if (= n 0) acc
 (loop(- n 1)(+ acc(call-with-values producer consumer)))))')!
	procedure := vm.lookup('loop')!
	mut args := [integer(100),integer(0)]
	assert vm.call(procedure,args)!.whole() == 4200
	mut retained := []int{cap: 2}
	for count in [100,10000] {
		container_store_validated(mut args,0,integer(count))
		before := region.used()
		result := vm.call(procedure,args)!
		used := region.used() - before
		assert result.whole() == i64(count) * 42
		retained << used
		println('BUDGET401_ALLOCATION ${count} ${used}')
	}
	assert retained[1] <= retained[0] + 512, retained.str()
}
