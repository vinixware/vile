module scheme

fn test_entry391_unsupported_closure_operator_has_no_rejected_loop_plan() {
	mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
	vm.eval('(define(increment x)(+ x 1))(define(twice f x)(f(f x)))
 (define(f n a)(if (= n 0) a (f (- n 1)(twice increment a))))')!
	assert vm.call(vm.lookup('f')!,[integer(10),integer(0)])!.whole() == 20
	assert isnil(vm.lookup('f')!.procedure_pointer().function.integer_tail)
}

fn test_entry391_cons_operator_has_no_rejected_loop_plan() {
	mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
	vm.eval('(define(f n a)(if (= n 0) a (f (- n 1)(cons n a))))')!
	assert write(vm.call(vm.lookup('f')!,[integer(3),nil_value()])!)! == '(1 2 3)'
	assert isnil(vm.lookup('f')!.procedure_pointer().function.integer_tail)
}

fn test_entry391_custom_comparison_has_no_rejected_loop_plan() {
	mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
	vm.eval('(define(same a b)(= a b))(define(f n a)(if (same n 0) a (f (- n 1)(+ a n))))')!
	assert vm.call(vm.lookup('f')!,[integer(10),integer(0)])!.whole() == 55
	assert isnil(vm.lookup('f')!.procedure_pointer().function.integer_tail)
}

fn test_entry391_numeric_work_runs_at_cached_closure_entry_before_fetch() {
	for tail in [false,true] {
		mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
		vm.eval('(define(f n a)(if (= n 0) a (f (- n 1)(+ a n))))')!
		f := vm.lookup('f')!
		assert vm.call(f,[integer(10),integer(0)])!.whole() == 55
		caller := vm.eval('(lambda()0)')!.procedure_pointer().function
		mut machine := Machine{function:caller,env:&Environment{},ip:7,
			stack:[f,integer(10),integer(0)],frames:[]CallFrame{cap:1}}
		assert machine.enter_cached_closure[PlainMachineLoop](vm,2,tail)
		assert machine.env.slots[0].whole() == 0 && machine.env.slots[1].whole() == 55
		assert machine.steps == 191 && machine.ip == 0
		assert machine.frames.len == if tail { 0 } else { 1 }
		assert machine.stack.len == 0
	}
}

fn test_entry391_admission_does_not_specialize_live_operator_bindings() {
	mut vm := new_with_options(Options{max_steps:0,max_frames:0})!
	vm.eval('(define old-plus +)(define(f n a)(if (= n 0) a (f (- n 1)(+ a n))))')!
	assert vm.call(vm.lookup('f')!,[integer(4),integer(1)])!.whole() == 11
	vm.define('+',vm.lookup('*')!)!
	assert vm.call(vm.lookup('f')!,[integer(4),integer(1)])!.whole() == 24
	vm.define('+',vm.lookup('old-plus')!)!
	vm.eval('(define combine(lambda(a b)7))(define(g n a)(if (= n 0) a (g (- n 1)(combine a n))))')!
	assert vm.call(vm.lookup('g')!,[integer(3),integer(0)])!.whole() == 7
	vm.define('combine',vm.lookup('+')!)!
	assert vm.call(vm.lookup('g')!,[integer(3),integer(0)])!.whole() == 6
}
