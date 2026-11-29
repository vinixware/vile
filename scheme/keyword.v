module scheme

import encoding.utf8

// keyword owns a case-sensitive name, including empty, numeric, or escaped
// names. It accepts name bytes, not Scheme source spelling. Like other values,
// its storage belongs to the allocator active when it is constructed.
pub fn keyword(name string) !Value {
	if !utf8.validate_str(name) { return failure('keyword name must be valid UTF-8') }
	return text_value(.keyword, name.clone())
}

// keyword_name returns an independent host string, as symbol_name does.
pub fn (value Value) keyword_name() !string {
	if value.tag != .keyword { return failure('expected a keyword, got ${value.tag}') }
	return value.text().clone()
}

const keyword_native_descriptors = [
	NativeDescriptor{'keyword?', keyword_predicate}
	NativeDescriptor{'symbol->keyword', symbol_to_keyword}
	NativeDescriptor{'keyword->symbol', keyword_to_symbol},
]!

fn (mut vm VM) install_keyword_primitives() {
	for index in 0 .. keyword_native_descriptors.len {
		entry := &keyword_native_descriptors[index]
		vm.bind_global(entry.name, procedure_value(&Procedure{ owner: vm.owner, mode: .native, name: entry.name, native: entry.callback }))
	}
}

fn keyword_predicate(mut _vm VM, args []Value) !Value {
	check_arity('keyword?', args.len, 1, 1)!
	return boolean(args[0].tag == .keyword)
}

// Both tags use immutable Text. Retagging retains the existing payload: no
// name copy, intern table, or VM ownership is needed in either direction.
fn symbol_to_keyword(mut _vm VM, args []Value) !Value {
	check_arity('symbol->keyword', args.len, 1, 1)!
	if args[0].tag != .symbol { return failure('symbol->keyword needs a symbol') }
	return payload_value(.keyword, args[0].pointer())
}

fn keyword_to_symbol(mut _vm VM, args []Value) !Value {
	check_arity('keyword->symbol', args.len, 1, 1)!
	if args[0].tag != .keyword { return failure('keyword->symbol needs a keyword') }
	return payload_value(.symbol, args[0].pointer())
}
