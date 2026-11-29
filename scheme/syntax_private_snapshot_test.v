module scheme

import arena
import reader

fn test_private_snapshot_carries_keep_newest_updates_reversions_and_deletions() {
	mut runs := []&SyntaxPrivateRun{}
	mut snapshots := []&SyntaxPrivateSnapshot{}
	for value in [7, 8, 7, -1, 9] {
		runs = runs.clone()
		row := &SyntaxPrivateRow{ name: 'x', binding: SyntaxBinding{ kind: .global, name: 'x', global_slot: value }, deleted: value < 0 }
		append_syntax_private_row(mut runs, row)
		snapshots << &SyntaxPrivateSnapshot{ runs: runs }
	}
	for i, expected in [7, 8, 7, -1, 9] {
		if expected < 0 {
			assert snapshots[i].binding('x') == none
		} else {
			assert (snapshots[i].binding('x') or { panic('missing x') }).global_slot == expected
		}
	}
	assert snapshots[0].binding('future') == none
}

fn test_private_context_direct_removal_and_same_size_replacement_keep_prior_snapshots() {
	mut vm := new()
	mut code := vm.new_code(reader.read_all('') or { panic(err) }, vm.next_context(), unsafe { nil }, '')
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	name := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'x', global_slot: 7 } }) or { panic(err) }
	first := builder.capture_syntax_lookup_context() or { panic(err) }
	mut generated := code.generated
	generated.aliases.delete(name)
	generated.aliases['replacement'] = IdentifierAlias{ binding: SyntaxBinding{ kind: .global, name: 'y', global_slot: 8 } }
	second := builder.capture_syntax_lookup_context() or { panic(err) }
	assert first.binding(name).global_slot == 7
	assert first.binding('replacement').unbound
	assert second.binding(name).unbound
	assert second.binding('replacement').global_slot == 8
	generated.globals['replacement'] = SyntaxBinding{ kind: .global, name: 'z', global_slot: 9 }
	third := builder.capture_syntax_lookup_context() or { panic(err) }
	assert third.binding('replacement').global_slot == 9
	assert second.binding('replacement').global_slot == 8
	generated.globals.delete('replacement')
	fourth := builder.capture_syntax_lookup_context() or { panic(err) }
	assert fourth.binding('replacement').global_slot == 8
	assert third.binding('replacement').global_slot == 9
	code.release_compile_borrows()
	assert isnil(code.procedural.private_cache)
}

fn introduced_macro_retained(count int) int {
	mut vm := new_with_options(Options{ max_expansions: 1024 }) or { panic(err) }
	vm.eval('(define-syntax pass (lambda (stx) (syntax-case stx () ((_ e) (syntax (+ e 0)))))) (pass 0)') or { panic(err) }
	source := '(list ' + '(pass 1) '.repeat(count) + ')'
	mut publication := arena.new(chunk_size: 1048576)
	publication.push()
	result := vm.eval(source) or { panic(err) }
	used := publication.used()
	publication.pop()
	mut cursor := result
	for _ in 0 .. count {
		assert cursor.pair_pointer().car.as_integer() or { panic(err) } == 1
		cursor = cursor.pair_pointer().cdr
	}
	assert cursor.tag == .nil
	publication.free()
	return used
}

fn test_introducing_macro_allocation_avoids_quadratic_alias_snapshot_copies() {
	small := introduced_macro_retained(128)
	large := introduced_macro_retained(512)
	assert large - small < 8 * 1048576, '128:${small},512:${large}'
}
