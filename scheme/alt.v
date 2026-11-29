module scheme

// eval_alt selects the independent alt reader, then uses the ordinary compiler
// and VM. Definitions, globals and closures are shared with eval/call entries.
pub fn (mut vm VM) eval_alt(source string) !Value {
	vm.ready()!
	vm.check_entry_control()!
	// As in eval, escaped closures retain source independently of the caller.
	doc := read_source_input(vm, text: source, syntax: .vile)!
	return vm.eval_document(doc, unsafe { nil }, '')
}

// eval_alt_in selects the alt frontend for an isolated namespace.
pub fn (mut vm VM) eval_alt_in(source string, environment Value) !Value {
	vm.ready()!
	vm.check_entry_control()!
	space := vm.environment_space(environment)!
	doc := read_source_input(vm, text: source, syntax: .vile)!
	return vm.eval_document(doc, space, '')
}
