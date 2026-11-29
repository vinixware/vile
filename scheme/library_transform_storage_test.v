module scheme

import arena

fn test_direct_import_selection_borrows_its_catalog_and_release_preserves_it() {
	base := [LibraryBinding{ name: 'x', slot: 7 }]
	mut selected := transformed_imports(ImportSet{}, base)!
	assert !selected.owned
	assert selected.items.data == base.data
	selected.release()
	selected.release()
	assert base[0].name == 'x' && base[0].slot == 7
	for transform in [ImportTransform{ kind: .prefix }, ImportTransform{ kind: .only }] {
		mut result := transformed_imports(ImportSet{ transforms: [transform] }, base)!
		if transform.kind == .only {
			assert result.owned && result.items.len == 0
		} else {
			assert !result.owned && result.items.data == base.data
		}
		result.release()
		result.release()
		assert base[0].name == 'x'
	}
}

fn test_transformed_names_preserve_encoded_spelling_and_borrow_explicit_renames() {
	base := [LibraryBinding{ name: external_identifier_key('\x00x'), slot: 7 }]
	prefix := '\x00p:'
	mut selected := transformed_imports(ImportSet{ transforms: [ImportTransform{ kind: .prefix, prefix: prefix }] }, base)!
	defer { selected.release() }
	gc_collect()
	assert external_identifier_spelling(selected.items[0].name) == prefix + '\x00x'
	assert selected.items[0].slot == 7
	final_name := 'durable-rename'.clone()
	spec := ImportSet{ transforms: [
		ImportTransform{ kind: .rename, renames: [ImportRename{ selected.items[0].name, final_name }] },
		ImportTransform{ kind: .prefix, prefix: prefix },
	] }
	mut renamed := transformed_imports(spec, base)!
	defer { renamed.release() }
	assert renamed.items[0].name == final_name
	assert renamed.items[0].name.str == final_name.str
	assert base[0].name == external_identifier_key('\x00x')
}

fn test_deep_import_transform_storage_does_not_accumulate_in_the_callers_arena() {
	base := [NamespaceImport{ 'x', SyntaxBinding{ kind: .global, global_slot: 7 } }]
	spec := ImportSet{ transforms: []ImportTransform{ len: 100, init: ImportTransform{ kind: .prefix, prefix: 'p-' } } }
	mut owner := arena.new()
	owner.push()
	mut selected := transformed_imports(spec, base)!
	used := owner.used()
	owner.pop()
	assert used < 8192, 'intermediate transforms retained ${used} bytes'
	gc_collect()
	assert selected.items[0].name == 'p-'.repeat(100) + 'x'
	assert selected.items[0].binding.global_slot == 7
	selected.release()
	owner.free()
}

fn test_transform_errors_outlive_scratch_and_preserve_the_active_allocator() {
	base := [NamespaceImport{ 'x', SyntaxBinding{ kind: .global, global_slot: 7 } },
		NamespaceImport{ 'y', SyntaxBinding{ kind: .global, global_slot: 8 } }]
	specs := [ImportSet{ transforms: [
		ImportTransform{ kind: .only, names: ['missing'] },
		ImportTransform{ kind: .prefix, prefix: 'p:' },
	] }, ImportSet{ transforms: [
		ImportTransform{ kind: .rename, renames: [ImportRename{ 'p:x', 'p:y' }] },
		ImportTransform{ kind: .prefix, prefix: 'p:' },
	] }]
	for spec in specs {
		mut owner := arena.new()
		owner.push()
		mut message := ''
		if _ := transformed_imports(spec, base) { panic('invalid imports accepted') } else {
			assert err is EvalError
			message = err.msg()
		}
		assert owner.is_current()
		owner.pop()
		gc_collect()
		assert message.contains('missing') || message.contains('conflicting imports for p:y'), message
		owner.free()
	}
	assert base[0].name == 'x' && base[1].name == 'y'
}

fn attempt_denied_import_transform(spec ImportSet, base []LibraryBinding, mut result BoundedResult) {
	defer {
		if message := recover() {
			result.exhausted = arena.allocation_failure() or { panic(message) }
		}
	}
	mut selected := transformed_imports(spec, base) or { panic(err) }
	selected.release()
}

fn test_denied_import_scratch_restores_the_callers_allocator() {
	base := [LibraryBinding{ name: 'x', slot: 7 }]
	spec := ImportSet{ transforms: [ImportTransform{ kind: .prefix, prefix: 'p:' }] }
	mut owner := arena.new(limits: arena.ChunkLimits{ max_live_bytes: 0 })
	owner.push()
	mut result := BoundedResult{}
	attempt_denied_import_transform(spec, base, mut result)
	restored := owner.is_current()
	if !restored {
		child := v_arena_current()
		unsafe { v_arena_pop(child); v_arena_free(child) }
	}
	owner.pop()
	assert restored
	reason := result.exhausted or { panic('expected import scratch denial') }
	assert reason == .chunk_limit
	assert owner.used() == 0
	owner.free()
}
