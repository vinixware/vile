module scheme

const setter_native_descriptors = [
	NativeDescriptor{'make-procedure-with-setter', make_procedure_with_setter}
	NativeDescriptor{'setter', procedure_setter},
]!

fn (mut vm VM) install_setter_primitives() {
	for index in 0 .. setter_native_descriptors.len {
		entry := &setter_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ owner: vm.owner, mode: .native, name: entry.name, native: entry.callback }))
	}
}

fn make_procedure_with_setter(mut vm VM, args []Value) !Value {
	check_arity('make-procedure-with-setter', args.len, 2, 2)!
	for value in args {
		if !value.is_callable() { return failure('make-procedure-with-setter needs procedures') }
		vm.check_callable_owner(value)!
	}
	return procedure_value(&Procedure{
		mode:  .with_setter
		name:  'procedure-with-setter'
		owner: vm.owner
		env:   &Environment{ slots: [args[0], args[1]] }
	})
}

fn procedure_setter(mut vm VM, args []Value) !Value {
	check_arity('setter', args.len, 1, 1)!
	return vm.setter_for(args[0])
}

fn (vm &VM) setter_for(value Value) !Value {
	if value.tag != .procedure || value.procedure_pointer().mode !in [.with_setter,
		.goops_generic_setter, .goops_accessor] {
		return failure('procedure has no setter')
	}
	if voidptr(value.procedure_pointer().owner) != voidptr(vm.owner) {
		return failure('procedure belongs to another VM')
	}
	return value.procedure_pointer().env.slots[1]
}
