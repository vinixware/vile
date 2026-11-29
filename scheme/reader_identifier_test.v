module scheme

import arena

fn identifier_diagnostic_eval(mut vm VM, source string, space Value, namespace bool) !Value {
	if namespace { return vm.eval_in(source, space) }
	return vm.eval(source)
}

fn test_external_identifier_failures_display_public_spelling_without_encoded_keys() {
	mut vm := new()
	space := vm.new_environment() or { panic(err.msg()) }
	for source, expected in {
		'||':                 'unbound variable ||'
		r'|\x0;missing|':     r'unbound variable |\x0;missing|'
		r'|\x0;source/name|': r'unbound variable |\x0;source/name|'
		'|name with spaces|': 'unbound variable |name with spaces|'
	} {
		for namespace in [false, true] {
			if _ := identifier_diagnostic_eval(mut vm, source, space, namespace) {
				assert false, source
			} else {
				assert err is EvalError
				if err is EvalError {
					assert err.message == expected, err.message
					assert !err.message.contains('\x00source/'), err.message
				}
			}
		}
	}
}

fn test_external_nul_identifiers_do_not_resolve_or_overwrite_private_bindings() {
	mut vm := new()
	space := vm.interaction_environment() or { panic(err.msg()) }
	for raw in ['\x00123.4/temporary', '\x00source/\x00123.4/temporary', '\x00'] {
		vm.bind_global(raw, integer(99))
		name := text_value(.symbol, raw)
		if _ := vm.eval_value(name, space) {
			assert false, 'external identifier resolved a private key'
		}
		definition := list([text_value(.symbol, 'define'), name, integer(42)])
		vm.eval_value(definition, space) or { panic(err.msg()) }
		assert vm.eval_value(name, space) or { panic(err.msg()) }.whole() == 42
		assert vm.global_lookup(raw) or { panic(err.msg()) }.whole() == 99
		literal := vm.eval_value(list([text_value(.symbol, 'quote'), name]), space) or { panic(err.msg()) }
		assert literal.tag == .symbol && literal.text() == raw
	}
	assert vm.active.len == 0
}

fn check_identifier_views(raw string, encoded string) {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	before := region.used()
	for _ in 0 .. 1000 {
		normal := 'normal-name'
		assert external_identifier_key(normal).str == normal.str
		spelling := external_identifier_spelling(encoded)
		assert spelling == raw
		assert spelling.str == unsafe { encoded.str + external_identifier_prefix.len }
	}
	assert region.used() == before
	region.pop()
}

fn test_frozen_macro_spelling_and_normal_identifier_views_do_not_copy() {
	raw := '\x0051.2/name'
	encoded := external_identifier_key(raw)
	check_identifier_views(raw, encoded)
	// The owning key survives the allocation region used by the probe.
	assert external_identifier_spelling(encoded) == raw
}
