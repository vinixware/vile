module scheme

const procedural_syntax_native_descriptors = [
	NativeDescriptor{'identifier?', syntax_native_identifier},
	NativeDescriptor{'bound-identifier=?', syntax_native_bound_equal},
	NativeDescriptor{'free-identifier=?', syntax_native_free_equal},
	NativeDescriptor{'syntax->datum', syntax_native_to_datum},
	NativeDescriptor{'datum->syntax', syntax_native_from_datum},
	NativeDescriptor{'generate-temporaries', syntax_native_temporaries},
]!

fn (mut vm VM) install_procedural_syntax_primitives() {
	for index in 0 .. procedural_syntax_native_descriptors.len {
		entry := &procedural_syntax_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ mode: .native, owner: vm.owner, name: entry.name, native: entry.callback }))
	}
}

fn syntax_native_identifier(mut _vm VM, args []Value) !Value {
	check_arity('identifier?', args.len, 1, 1)!
	return boolean(syntax_identifier(args[0]))
}

fn syntax_native_bound_equal(mut _vm VM, args []Value) !Value {
	check_arity('bound-identifier=?', args.len, 2, 2)!
	return boolean(bound_syntax_identifier_equal(args[0], args[1])!)
}

fn syntax_native_free_equal(mut _vm VM, args []Value) !Value {
	check_arity('free-identifier=?', args.len, 2, 2)!
	return boolean(free_syntax_identifier_equal(args[0], args[1])!)
}

fn syntax_native_to_datum(mut _vm VM, args []Value) !Value {
	check_arity('syntax->datum', args.len, 1, 1)!
	return syntax_to_datum(args[0])
}

fn syntax_native_from_datum(mut _vm VM, args []Value) !Value {
	check_arity('datum->syntax', args.len, 2, 2)!
	return datum_to_syntax(args[0], args[1])
}
