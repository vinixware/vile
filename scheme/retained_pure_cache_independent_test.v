module scheme

import arena

// VM and configured source data predate this temporary caller allocation scope.
// Only an immediate integer is retained when the scope is released.
fn review_pure_cache_region(mut vm VM, source string) {
	assert (vm.eval('0') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 0
	mut temporary := arena.new(chunk_size: 1048576)
	temporary.push()
	answer := vm.eval(source) or { panic(err.msg()) }
	assert answer.as_integer() or { panic(err.msg()) } == 42
	temporary.pop()
	temporary.free()
	gc_collect()
}

fn test_independent_first_wind_transfer_bridge_use_in_borrowed_region() {
	mut vm := new()
	source := '(call/cc (lambda (escape)
  (dynamic-wind (lambda () #f)
                (lambda () (escape 42))
                (lambda () #f))))'
	assert isnil(vm.wind_transfer_function)
	review_pure_cache_region(mut vm, source)
	assert (vm.eval(source) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	assert vm.active.len == 0
}

fn test_independent_first_comparator_search_helpers_in_borrowed_region() {
	for source in ["(if (member 2 '(1 2 3) =) 42 0)", "(if (assoc 2 '((1 . 7) (2 . 8)) =) 42 0)"] {
		mut vm := new()
		review_pure_cache_region(mut vm, source)
		assert (vm.eval(source) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
		assert vm.active.len == 0
	}
}

fn test_independent_first_command_line_query_does_not_publish_region_owned_argument_values() {
	mut vm := new_with_options(Options{ arguments: ['program', 'λ two words', ''] }) or { panic(err.msg()) }
	assert !vm.system.arguments_ready
	review_pure_cache_region(mut vm, '(if (= (length (command-line)) 3) 42 0)')
	assert write(vm.eval('(command-line)') or { panic(err.msg()) }) or { panic(err.msg()) } == '("program" "λ two words" "")'
	// The cache must not borrow the old temporary spine or the decoded headers.
	assert write(vm.eval('(command-line)') or { panic(err.msg()) }) or { panic(err.msg()) } == '("program" "λ two words" "")'
}

fn test_independent_default_stdio_accessors_do_not_publish_borrowed_port_wrappers() {
	for index in 0 .. 3 {
		mut vm := new()
		// Isolate wrapper lifetime from PortState's separately lazy container.
		vm.port_state()
		source := if index == 0 {
			'(if (input-port? (current-input-port)) 42 0)'
		} else if index == 1 {
			'(if (output-port? (current-output-port)) 42 0)'
		} else {
			'(if (output-port? (current-error-port)) 42 0)'
		}
		review_pure_cache_region(mut vm, source)
		// Owner/closed checks dereference the actual cached wrapper, unlike tag-only
		// predicates. No stdin read, stdio write or descriptor close is performed.
		if index == 0 {
			port := vm.current_input_port() or { panic(err.msg()) }
			assert !(vm.checked_input(port) or { panic(err.msg()) }).closed
		} else {
			port := if index == 1 {
				vm.current_output_port() or { panic(err.msg()) }
			} else {
				vm.current_error_port() or { panic(err.msg()) }
			}
			assert !(vm.checked_output(port) or { panic(err.msg()) }).closed
		}
	}
}

fn test_independent_first_transcoder_symbol_cache_use_in_borrowed_region() {
	mut vm := new()
	// Isolate the cache from the PortState container's allocation.
	vm.port_state()
	assert isnil(vm.ports.transcoder_symbols)
	source := "(if (eq? (transcoder-error-handling-mode (make-transcoder (utf-8-codec))) 'replace) 42 0)"
	review_pure_cache_region(mut vm, source)
	assert (vm.eval(source) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	assert (vm.eval('(symbol? (native-eol-style))') or { panic(err.msg()) }).as_boolean() or { panic(err.msg()) }
}

fn test_independent_first_cached_environment_accessors_in_borrowed_region() {
	for environment in ['(interaction-environment)', '(null-environment 5)'] {
		mut vm := new()
		source := '(eval 42 ${environment})'
		assert isnil(vm.evaluation)
		review_pure_cache_region(mut vm, source)
		assert (vm.eval('(eval 43 ${environment})') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 43
		assert vm.active.len == 0
	}
}
