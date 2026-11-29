module scheme

// Only builtins with an extension point may acquire a dispatch generic. Their
// procedure identity is shared by aliases and already-compiled callers.
fn (p &Procedure) goops_primitive_capable() bool {
	return match p.mode {
		.primitive {
			p.primitive in [.add, .subtract, .multiply, .divide, .num_eq, .less, .less_equal,
				.greater, .greater_equal, .abs, .acos, .complex_angle, .asin, .atan, .ceiling,
				.cos, .denominator, .equal, .even, .exact_to_inexact, .exactp, .exp, .expt,
				.finite, .floor, .floor_quotient, .floor_divide, .gcd, .imag_part,
				.inexact_to_exact, .inexactp, .infinite, .lcm, .log, .complex_magnitude,
				.maximum, .minimum, .modulo, .nan, .negative, .numerator, .odd, .positive,
				.quotient, .real_part, .remainder, .round, .sin, .sqrt, .tan, .truncate,
				.truncate_divide, .zero]
		}
		.native { p.native == procedure_setter }
		.port_io { p.native == port_write || p.native == port_display }
		else { false }
	}
}

fn (p &Procedure) goops_primitive_enabled() bool {
	return match p.mode {
		.primitive { !isnil(p.env) || p.primitive == .equal }
		.port_io { p.native == port_write || p.native == port_display }
		.native { !isnil(p.env) && p.native == procedure_setter }
		else { false }
	}
}

fn goops_primitive_object(value Value) bool {
	return value.tag in [.goops_instance, .goops_class, .goops_method, .goops_slot]
		|| (value.tag == .procedure && value.procedure_pointer().mode in [.goops_generic,
			.goops_make, .goops_accessor, .goops_generic_setter])
}

fn goops_false_native(mut vm VM, args []Value) !Value {
	return boolean(false)
}

fn (mut vm VM) goops_primitive_generic(value Value, reset bool) !Value {
	vm.ensure_goops()
	if value.tag != .procedure || !value.procedure_pointer().goops_primitive_capable() {
		return failure('expected a generic-capable primitive')
	}
	vm.check_callable_owner(value)!
	mut p := value.procedure_pointer()
	if !reset && !isnil(p.env) { return p.env.slots[0] }
	vm.goops_require_mutation(vm.allocation_owner)!
	generic := goops_new_generic(mut vm, text_value(.symbol, p.name))
	// The built-in write/display and equal? generics already have defaults.
	// Capture the unextended output procedure so next-method can print normally.
	if !reset && p.mode == .port_io {
		raw := procedure_value(&Procedure{ ...*p })
		vm.add_goops_slot_hook_method(generic, [vm.goops.top, vm.goops.top], raw)
	} else if !reset && p.mode == .primitive && p.primitive == .equal {
		raw := procedure_value(&Procedure{ mode: .native, owner: vm.owner, name: 'equal?', native: goops_false_native })
		vm.add_goops_slot_hook_method(generic, [vm.goops.top, vm.goops.top], raw)
	}
	if isnil(p.env) {
		p.env = &Environment{ slots: [generic], escaped: true }
	} else {
		p.env.slots[0] = generic
	}
	vm.invalidate_native_bindings()
	return generic
}

fn goops_enable_primitives_native(mut vm VM, args []Value) !Value {
	// Validate the entire batch before replacing any generic.
	for value in args {
		if value.tag != .procedure || !value.procedure_pointer().goops_primitive_capable() {
			return failure('expected a generic-capable primitive')
		}
		vm.check_callable_owner(value)!
	}
	for value in args { vm.goops_primitive_generic(value, true)! }
	return unspecified()
}

// Returns the new argument count, or -1 when the builtin handles the call.
fn (mut m Machine) prepare_goops_primitive(vm &VM, p &Procedure, base int, argc int) !int {
	args := m.arguments(base + 1)
	if p.mode == .native {
		if p.native != procedure_setter || argc != 1 { return -1 }
		if args[0].tag == .procedure && args[0].procedure_pointer().mode in [.with_setter,
			.goops_generic_setter, .goops_accessor] { return -1 }
	} else if p.primitive == .equal {
		if argc != 2 || eqv(args[0], args[1]) { return -1 }
		if args[0].tag == args[1].tag && args[0].tag in [.pair, .vector] {
			container_store_validated(mut m.stack, base, vm.goops.equal_graph)
			m.push(p.env.slots[0])
			return argc + 1
		}
		if !goops_primitive_object(args[0]) || !goops_primitive_object(args[1])
			|| voidptr(vm.goops_class_for(args[0])!) != voidptr(vm.goops_class_for(args[1])!) { return -1 }
	} else {
		mut required := false
		for arg in args {
			if !goops_numeric_primitive_accepts(p.primitive, arg, argc) { required = true; break }
		}
		if !required { return -1 }
		if p.primitive == .add && args[0].tag == .string {
			mut strings := true
			for arg in args { if arg.tag != .string { strings = false; break } }
			if strings { return -1 }
		}
		minimum, maximum := match p.primitive {
			.add, .multiply, .gcd, .lcm { 0, -1 }
			.subtract, .divide, .maximum, .minimum { 1, -1 }
			.num_eq, .less, .less_equal, .greater, .greater_equal { 2, -1 }
			.expt, .quotient, .remainder, .modulo, .floor_quotient, .floor_divide, .truncate_divide { 2, 2 }
			.atan, .log { 1, 2 }
			else { 1, 1 }
		}
		check_arity(p.name, argc, minimum, maximum)!
		if argc > 2 {
			helper := if p.primitive in [.num_eq, .less, .less_equal, .greater, .greater_equal] {
				vm.goops.compare_chain
			} else {
				vm.goops.reduce_chain
			}
			// Make room for the original primitive as the helper's first argument.
			m.push(m.stack.last())
			for i := argc; i > 0; i-- { m.stack[base + i] = m.stack[base + i - 1] }
			m.stack[base] = helper
			return argc + 1
		}
		// Guile's numeric equality presents an extended operand first when
		// the other operand is a builtin number.
		if p.primitive == .num_eq && argc == 2 && is_number(args[0]) {
			left, right := args[0], args[1]
			container_store_validated(mut m.stack, base + 1, right)
			container_store_validated(mut m.stack, base + 2, left)
		}
	}
	container_store_validated(mut m.stack, base, p.env.slots[0])
	return argc
}

// A valid builtin operation retains priority. Integer and real procedures
// expose their narrower argument domains to extension methods as well.
fn goops_numeric_primitive_accepts(p Primitive, value Value, count int) bool {
	return match p {
		.odd, .even, .quotient, .remainder, .modulo, .floor_quotient, .floor_divide,
		.truncate_divide, .gcd, .lcm { is_integer_number(value) }
		.abs, .less, .less_equal, .greater, .greater_equal, .floor, .ceiling, .round,
		.truncate, .maximum, .minimum, .negative, .positive, .numerator, .denominator {
			is_real_number(value)
		}
		.atan { if count == 2 { is_real_number(value) } else { is_number(value) } }
		else { is_number(value) }
	}
}
