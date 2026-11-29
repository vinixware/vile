module scheme

import os

// These flags describe this implementation, not standards modes. In particular,
// bounded exact arithmetic and selected libraries do not imply full R7RS/R6RS.
fn feature_names() []string {
	mut names := ['vile', 'vile-0.0.0', 'ieee-float', 'exact-complex']
	match os.user_os() {
		'linux' { names << ['posix', 'unix', 'gnu-linux'] }
		'macos' { names << ['posix', 'unix', 'darwin'] }
		'freebsd', 'openbsd', 'netbsd', 'dragonfly' {
			names << ['posix', 'unix', 'bsd', os.user_os()]
		}
		'windows' { names << 'windows' }
		else {}
	}
	$if amd64 {
		names << 'x86-64'
	}
	$if i386 {
		names << 'i386'
	}
	$if arm64 {
		names << 'aarch64'
	}
	$if arm32 {
		names << 'arm'
	}
	return names
}

fn (mut vm VM) install_features() {
	names := feature_names()
	mut result := nil_value()
	for i := names.len - 1; i >= 0; i-- {
		result = literal_value(cons(text_value(.symbol, names[i]), result))
	}
	vm.feature_list = result
	vm.bind_global('features', procedure_value(&Procedure{ owner: vm.owner, mode: .native, name: 'features', native: builtin_features }))
}

fn builtin_features(mut vm VM, args []Value) !Value {
	check_arity('features', args.len, 0, 0)!
	return vm.feature_list
}

fn (code &Code) feature_present(name string) bool {
	if isnil(code.compiler_vm) { return name in feature_names() }
	vm := unsafe { &VM(code.compiler_vm) }
	mut current := vm.feature_list
	for current.tag == .pair {
		pair := current.pair_pointer()
		if pair.car.text() == name { return true }
		current = pair.cdr
	}
	return false
}
