module scheme

// A complete lexical lookup frame supports names absent from a macro input.
// It owns its name maps and retains detached binding identities, never Scope,
// Function or Code. Transformer/namespace metadata retain their VM owner.
@[heap]
struct SyntaxLexicalFrame {
	names       map[string]int
	syntax      map[string]SyntaxBinding
	domain      &SyntaxLexicalDomain = unsafe { nil }
	function_id u32
mut:
	parent &SyntaxLexicalFrame = unsafe { nil }
}

struct SyntaxLexicalFrameRef {
	value &SyntaxLexicalFrame
}

fn capture_lexical_syntax_context(scope &Scope) !&SyntaxLexicalFrame {
	mut cursor := ScopeRef{scope}
	mut first := SyntaxLexicalFrameRef{unsafe { nil }}
	mut last := SyntaxLexicalFrameRef{unsafe { nil }}
	for !isnil(cursor.value) {
		current := cursor.value
		if current.names.len == 0 && (isnil(current.syntax) || current.syntax.entries.len == 0) {
			cursor = ScopeRef{current.parent}
			continue
		}
		identity := if current.names.len > 0 {
			freeze_syntax_binding(SyntaxBinding{ kind: .lexical, function: current.function })!
		} else {
			SyntaxBinding{}
		}
		mut syntax := if isnil(current.syntax) {
			map[string]SyntaxBinding{}
		} else {
			current.syntax.entries.clone()
		}
		// Clone keys once through the stdlib. Mutable value iteration avoids a
		// second authored string-key iteration/copy while detaching the values.
		for _, mut binding in syntax {
			detached := freeze_syntax_binding(binding)!
			binding = SyntaxBinding{
				...detached
				name:       if detached.name.len > 0 { detached.name.clone() } else { '' }
				introduced: if detached.introduced.len > 0 {
					detached.introduced.clone()
				} else {
					''
				}
			}
		}
		frame := &SyntaxLexicalFrame{
			names:       current.names.clone()
			syntax:      syntax
			domain:      identity.lexical_domain
			function_id: identity.lexical_id
		}
		if isnil(first.value) {
			first = SyntaxLexicalFrameRef{frame}
		} else {
			mut previous := last.value
			previous.parent = frame
		}
		last = SyntaxLexicalFrameRef{frame}
		cursor = ScopeRef{current.parent}
	}
	return first.value
}

fn lexical_syntax_context_binding(context &SyntaxLexicalFrame, name string) ?SyntaxBinding {
	mut cursor := SyntaxLexicalFrameRef{context}
	for !isnil(cursor.value) {
		frame := cursor.value
		if slot := frame.names[name] {
			return SyntaxBinding{ kind: .lexical, name: name, slot: slot, lexical_domain: frame.domain, lexical_id: frame.function_id }
		}
		if binding := frame.syntax[name] { return binding }
		cursor = SyntaxLexicalFrameRef{frame.parent}
	}
	return none
}
