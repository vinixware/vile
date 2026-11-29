module scheme

fn (mut vm VM) install_arithmetic_primitives() {
	for index in 0 .. fixnum_native_descriptors.len {
		entry := &fixnum_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .native, name: entry.name, owner: vm.owner, native: entry.callback }))
	}
	for index in 0 .. flonum_native_descriptors.len {
		entry := &flonum_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .native, name: entry.name, owner: vm.owner, native: entry.callback }))
	}
	for index in 0 .. bitwise_native_descriptors.len {
		entry := &bitwise_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .native, name: entry.name, owner: vm.owner, native: entry.callback }))
	}
}
