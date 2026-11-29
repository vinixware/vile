module scheme

// A scope can be retained by a generated identifier alias until syntax is
// detached. Register only this scope, never its borrowed parent chain.
fn new_compile_scope(initial Scope) &Scope {
	mut code := initial.function.code
	mut scope := &Scope{ ...initial, scratch_next: code.compile_scopes }
	code.compile_scopes = scope
	return scope
}

// Run only after all compilation borrows and generated aliases are detached.
// Emitted names and frozen lookup frames do not borrow the map's cloned keys.
fn (mut code Code) release_compile_names() {
	mut table := code.compile_tables
	code.compile_tables = unsafe { nil }
	for !isnil(table) {
		next := table.scratch_next
		unsafe {
			table.indices.free()
			free(table)
		}
		table = next
	}
	mut scope := code.compile_scopes
	code.compile_scopes = unsafe { nil }
	for !isnil(scope) {
		next := scope.scratch_next
		unsafe {
			scope.names.free()
			free(scope)
		}
		scope = next
	}
}
