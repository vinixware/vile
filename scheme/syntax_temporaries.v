module scheme

// Count only the spine. Contents are ignored, including arbitrary nonsyntax
// leaves; wrapped and raw pairs can share a spine without graph materialization.
fn syntax_spine_empty(value Value) bool {
	if value.tag == .nil { return true }
	if value.tag != .syntax { return false }
	data := unsafe { &SyntaxObjectData(value.pointer()) }
	return data.tree.nodes[value.syntax_index].kind == .empty_list
}

fn syntax_spine_next(value Value) !Value {
	if value.tag == .pair { return value.pair_pointer().cdr }
	if value.tag == .syntax {
		return syntax_cdr(value) or { return failure('generate-temporaries expects a proper list or list-structured syntax') }
	}
	return failure('generate-temporaries expects a proper list or list-structured syntax')
}

fn syntax_spine_length(input Value) !int {
	mut current := input
	mut slow := input
	mut count := 0
	for !syntax_spine_empty(current) {
		current = syntax_spine_next(current)!
		if count == 2147483647 { return failure('temporary count exceeds supported range') }
		count++
		if count % 2 == 0 {
			slow = syntax_spine_next(slow)!
			if !syntax_spine_empty(current) && eqv(current, slow) {
				return failure('generate-temporaries expects a finite proper list')
			}
		}
	}
	return count
}

fn syntax_native_temporaries(mut vm VM, args []Value) !Value {
	check_arity('generate-temporaries', args.len, 1, 1)!
	count := syntax_spine_length(args[0])!
	if count == 0 { return nil_value() }
	mut owner := vm.owner
	if isnil(owner.syntax_domain) { owner.syntax_domain = &owner.syntax_domain_storage }
	mut domain := owner.syntax_domain
	if u64(count) > ~u64(0) - domain.next_mark {
		return failure('syntax mark count exceeds supported range')
	}

	mut tree := &SyntaxTree{
		nodes:       []SyntaxTreeNode{len: count}
		identifiers: []SyntaxIdentifier{len: count}
	}
	context := &SyntaxLookupContext{
		temporaries: &SyntaxTemporaryContext{
			domain:      domain
			first:       domain.next_mark + 1
			identifiers: unsafe { tree.identifiers }
		}
	}
	tree.context = context
	data := &SyntaxObjectData{ tree: tree, owner: vm.owner, context: context }
	for i in 0 .. count {
		domain.next_mark++
		name := '\x00~t${u64(domain)}.${domain.next_mark}'
		wrap := &SyntaxWrap{ domain: domain, mark: domain.next_mark }
		tree.nodes[i] = SyntaxTreeNode{ kind: .symbol, car: i32(i) }
		tree.identifiers[i] = SyntaxIdentifier{
			name:     name
			raw_name: 't'
			binding:  SyntaxBinding{ kind: .global, name: name, unbound: true }
			wrap:     wrap
			context:  context
		}
	}
	mut result := nil_value()
	for i := count - 1; i >= 0; i-- {
		result = cons(wrapped_syntax(data, i)!, result)
	}
	return result
}

// Share the already exact, immutable identifier table. A temporary's context
// can recover its unique free identity without an extra map or per-name copy.
struct SyntaxTemporaryContext {
	domain      &SyntaxLexicalDomain
	first       u64
	identifiers []SyntaxIdentifier
}

fn (context &SyntaxTemporaryContext) binding(name string, history &SyntaxWrap) ?SyntaxBinding {
	if external_identifier_spelling(name) != 't' { return none }
	mut cursor := SyntaxWrapRef{history}
	for !isnil(cursor.value) {
		wrap := cursor.value
		if !wrap.antimark && voidptr(wrap.domain) == voidptr(context.domain) && wrap.mark >= context.first && wrap.mark - context.first < u64(context.identifiers.len) {
			return context.identifiers[int(wrap.mark - context.first)].binding
		}
		cursor = SyntaxWrapRef{wrap.parent}
	}
	return none
}
