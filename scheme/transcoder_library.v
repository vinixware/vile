module scheme

const transcoder_library_names = 'latin-1-codec utf-8-codec utf-16-codec native-eol-style native-transcoder eol-style error-handling-mode make-transcoder transcoder-codec transcoder-eol-style transcoder-error-handling-mode bytevector->string string->bytevector transcoded-port port-transcoder'

// Existing procedures retain pristine identities and the shared dialect's
// behavior; these exports add no wrappers or alternate compatibility runtime.
const selected_common_port_names = 'port? input-port? output-port? binary-port? textual-port? input-port-open? output-port-open? close-input-port close-output-port close-port call-with-port current-input-port current-output-port current-error-port eof-object eof-object? flush-output-port'

// Selected I/O procedures use the shared runtime and R7RS-small imports. The
// R6RS condition hierarchy and versioned library references remain excluded.
fn (mut vm VM) selected_transcoder_library(name LibraryName) ?&Library {
	environment := vm.report_environment(5) or { return none }
	space := vm.environment_space(environment) or { return none }
	names := (transcoder_library_names + ' ' + get_put_port_names + ' ' + position_port_names + ' ' + memory_port_names + ' ' + selected_file_port_names + ' ' + standard_binary_port_names + ' ' + selected_common_port_names + ' ' + custom_port_names).split(' ')
	mut exports := []LibraryBinding{cap: names.len}
	for key in names {
		binding := vm.namespace_binding(space, key)
		if binding.kind == .global && binding.global_slot < 0 && !report_slot(binding.namespace, binding.global_slot) {
			return none
		}
		exports << compact_library_export(key, binding)
	}
	library := &Library{ name: name, space: space, status: .ready, exports: exports }
	mut registry := vm.library_registry()
	registry.entries[name.key] = library
	return library
}
