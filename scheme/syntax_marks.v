module scheme

// One immutable mark history is shared by identifiers introduced together.
// Code-local counters live in a detached domain with no compiler/VM/source
// references. Mark identity never depends on record families or source names.
@[heap]
struct SyntaxWrap {
	domain   &SyntaxLexicalDomain
	mark     u64
	antimark bool
	parent   &SyntaxWrap = unsafe { nil }
}

fn fresh_syntax_mark(parent &SyntaxWrap) &SyntaxWrap {
	if !isnil(parent) && parent.antimark { return parent.parent }
	return &SyntaxWrap{ domain: &SyntaxLexicalDomain{ next_mark: 1 }, mark: 1, parent: parent }
}

@[heap]
struct SyntaxWrapApplications {
mut:
	by_parent map[voidptr]&SyntaxWrap
}

fn (mut state SyntaxExpansion) transcription_wrap(parent &SyntaxWrap) &SyntaxWrap {
	if !isnil(parent) && parent.antimark { return parent.parent }
	if isnil(state.wrap) {
		if isnil(state.domain) { state.domain = &SyntaxLexicalDomain{} }
		// An actual transcription creates generated nodes, whose count has a
		// checked i32 bound. Its u64 mark counter cannot exhaust first.
		state.domain.next_mark++
		state.wrap = &SyntaxWrap{ domain: state.domain, mark: state.domain.next_mark, parent: parent }
		return state.wrap
	}
	if voidptr(state.wrap.parent) == voidptr(parent) { return state.wrap }
	if isnil(state.other_wraps) { state.other_wraps = &SyntaxWrapApplications{} }
	if wrap := state.other_wraps.by_parent[voidptr(parent)] { return wrap }
	wrap := &SyntaxWrap{ domain: state.wrap.domain, mark: state.wrap.mark, parent: parent }
	state.other_wraps.by_parent[voidptr(parent)] = wrap
	return wrap
}

fn (b &Builder) identifier_wrap(name string) &SyntaxWrap {
	if !isnil(b.code.generated) {
		if alias := b.code.generated.aliases[name] { return alias.wrap }
	}
	return unsafe { nil }
}

struct SyntaxWrapRef {
	value &SyntaxWrap
}

// Positive mark sets compare without allocating temporary sets. The usual
// identical-history case is a pointer comparison; independent orders and
// duplicate entries still have ordinary set semantics.
fn same_syntax_marks(left &SyntaxWrap, right &SyntaxWrap) bool {
	if voidptr(left) == voidptr(right) { return true }
	if syntax_antimark_count(left) != syntax_antimark_count(right) { return false }
	mut a := SyntaxWrapRef{left}
	for !isnil(a.value) {
		if !a.value.antimark && !syntax_mark_present(right, a.value.domain, a.value.mark) {
			return false
		}
		a = SyntaxWrapRef{a.value.parent}
	}
	mut b := SyntaxWrapRef{right}
	for !isnil(b.value) {
		if !b.value.antimark && !syntax_mark_present(left, b.value.domain, b.value.mark) {
			return false
		}
		b = SyntaxWrapRef{b.value.parent}
	}
	return true
}

fn syntax_mark_present(history &SyntaxWrap, domain &SyntaxLexicalDomain, mark u64) bool {
	mut cursor := SyntaxWrapRef{history}
	for !isnil(cursor.value) {
		if !cursor.value.antimark && cursor.value.mark == mark && voidptr(cursor.value.domain) == voidptr(domain) {
			return true
		}
		cursor = SyntaxWrapRef{cursor.value.parent}
	}
	return false
}

fn syntax_antimark_count(history &SyntaxWrap) int {
	mut count := 0
	mut cursor := SyntaxWrapRef{history}
	for !isnil(cursor.value) {
		if cursor.value.antimark { count++ }
		cursor = SyntaxWrapRef{cursor.value.parent}
	}
	return count
}
