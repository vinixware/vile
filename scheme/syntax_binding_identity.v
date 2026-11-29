module scheme

// Domain tokens have no compiler/VM/source backreferences. A function's small
// lazy ID fits its existing alignment padding, so freezing a lexical binding
// can release the Function->Code path while preserving exact location identity.
// Strings, domains and mark histories remain VM-owned metadata. This is not an
// arena-promotion API: their owner must outlive every published syntax handle.
@[heap]
struct SyntaxLexicalDomain {
mut:
	next      u32
	next_mark u64
}

fn freeze_syntax_binding(binding SyntaxBinding) !SyntaxBinding {
	if binding.kind != .lexical { return SyntaxBinding{ ...binding, function: unsafe { nil } } }
	if isnil(binding.function) {
		if binding.lexical_id == 0 || isnil(binding.lexical_domain) {
			return failure('invalid detached lexical syntax binding')
		}
		return binding
	}
	mut function := unsafe { &Function(binding.function) }
	if isnil(function.code) { return failure('lexical syntax binding has no compiler domain') }
	mut code := function.code
	mut domain := code.syntax_identity_domain()
	if function.syntax_identity == 0 {
		if domain.next == u32(0xffffffff) {
			return failure('lexical syntax identity limit exceeded')
		}
		domain.next++
		function.syntax_identity = domain.next
	}
	return SyntaxBinding{
		...binding
		function:              unsafe { nil }
		lexical_domain:        domain
		lexical_id:            function.syntax_identity
		transformer:           unsafe { nil }
		namespace:             unsafe { nil }
		introduced_namespace:  unsafe { nil }
		introduced:            ''
		introduced_key:        ''
		introduced_globals:    -1
		introduced_generation: 0
	}
}

fn same_lexical_syntax_function(left &SyntaxBinding, right &SyntaxBinding) bool {
	if !isnil(left.function) && !isnil(right.function) {
		return voidptr(left.function) == voidptr(right.function)
	}
	if !isnil(left.function) { return syntax_binding_function_matches(right, left.function) }
	if !isnil(right.function) { return syntax_binding_function_matches(left, right.function) }
	return left.lexical_id != 0 && left.lexical_id == right.lexical_id
		&& !isnil(left.lexical_domain) && voidptr(left.lexical_domain) == voidptr(right.lexical_domain)
}

fn syntax_binding_function_matches(binding &SyntaxBinding, function &Function) bool {
	if !isnil(binding.function) { return voidptr(binding.function) == voidptr(function) }
	return binding.lexical_id != 0 && !isnil(binding.lexical_domain)
		&& function.syntax_identity == binding.lexical_id
		&& !isnil(function.code) && !isnil(function.code.generated)
		&& voidptr(function.code.generated.lexical_domain) == voidptr(binding.lexical_domain)
}

fn (b &Builder) syntax_binding_depth(binding SyntaxBinding) !int {
	if !isnil(binding.function) { return b.binding_depth(binding.function) }
	mut cursor := ScopeRef{b.scope}
	mut depth := 0
	for !isnil(cursor.value) {
		if syntax_binding_function_matches(binding, cursor.value.function) { return depth }
		parent := cursor.value.parent
		if !isnil(parent) && voidptr(parent.function) != voidptr(cursor.value.function) { depth++ }
		cursor = ScopeRef{parent}
	}
	return failure('lexical identifier is outside its binding region')
}

fn (mut code Code) syntax_identity_domain() &SyntaxLexicalDomain {
	mut generated := code.syntax_arena()
	if isnil(generated.lexical_domain) { generated.lexical_domain = &SyntaxLexicalDomain{} }
	return generated.lexical_domain
}
