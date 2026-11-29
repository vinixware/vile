module scheme

fn test_heap_prefix_filter_rename_chains_preserve_borrowed_and_returned_names() {
	x := 'x'.clone()
	y := 'y'.clone()
	z := 'z'.clone()
	base := [LibraryBinding{ name: x, slot: 7 }, LibraryBinding{ name: y, slot: 8 },
		LibraryBinding{ name: z, slot: 9 }]
	spec := ImportSet{ transforms: [
		ImportTransform{ kind: .only, names: ['q:p:y'] },
		ImportTransform{ kind: .prefix, prefix: 'q:' },
		ImportTransform{ kind: .except, names: [x] },
		ImportTransform{ kind: .rename, renames: [ImportRename{ 'p:x', x }] },
		ImportTransform{ kind: .prefix, prefix: 'p:' },
	] }
	mut selected := transformed_imports(spec, base)!
	assert selected.items.len == 1 && selected.items[0].slot == 8
	retained := selected.items[0].name
	selected.release()
	gc_collect()
	assert retained == 'q:p:y'
	assert x == 'x' && y == 'y' && z == 'z'
	assert base[0].name.str == x.str && base[1].name.str == y.str
}

fn test_equal_spelling_rename_uses_its_borrowed_identity_through_later_prefixes() {
	x := 'x'.clone()
	rename := 'p:x'.clone()
	base := [NamespaceImport{ x, SyntaxBinding{ kind: .global, name: x, global_slot: 7 } }]
	spec := ImportSet{ transforms: [
		ImportTransform{ kind: .prefix, prefix: 'q:' },
		ImportTransform{ kind: .rename, renames: [ImportRename{ 'p:x', rename }] },
		ImportTransform{ kind: .prefix, prefix: 'p:' },
	] }
	mut selected := transformed_imports(spec, base)!
	defer { selected.release() }
	gc_collect()
	assert selected.items[0].name == 'q:p:x'
	assert selected.items[0].binding.name == 'x'
	assert selected.items[0].binding.name.str == x.str
	assert rename == 'p:x' && x == 'x'
}

fn test_heap_transform_diagnostics_survive_generated_name_cleanup_and_retry() {
	x := 'x'.clone()
	y := 'y'.clone()
	base := [LibraryBinding{ name: x, slot: 7 }, LibraryBinding{ name: y, slot: 8 }]
	for spec in [ImportSet{ transforms: [
		ImportTransform{ kind: .only, names: ['missing'] },
		ImportTransform{ kind: .prefix, prefix: '\x00p:' },
	] }, ImportSet{ transforms: [
		ImportTransform{ kind: .rename, renames: [ImportRename{ 'p:x', 'p:y' }] },
		ImportTransform{ kind: .prefix, prefix: 'p:' },
	] }] {
		mut message := ''
		if _ := transformed_imports(spec, base) { panic('invalid imports accepted') } else {
			assert err is EvalError
			message = err.msg()
		}
		gc_collect()
		assert message.contains('missing') || message.contains('conflicting imports for p:y'), message
		assert x == 'x' && y == 'y'
	}
	mut empty := transformed_imports(ImportSet{ transforms: [
		ImportTransform{ kind: .only }, ImportTransform{ kind: .prefix, prefix: 'p:' },
	] }, base)!
	assert empty.items.len == 0
	empty.release()
	mut valid := transformed_imports(ImportSet{ transforms: [ImportTransform{ kind: .prefix, prefix: 'ok:' }] }, base)!
	defer { valid.release() }
	assert valid.items[0].name == 'ok:x' && valid.items[1].name == 'ok:y'
}

fn test_composed_prefix_cleanup_preserves_imported_macro_and_callback_providers() {
	mut vm := new()
	vm.eval('(define-library (name lifetimes)
	 (export make-counter invoke unused) (import (scheme base))
	 (begin (define unused 99)
	  (define (make-counter n) (lambda () (set! n (+ n 1)) n))
	  (define-syntax invoke (syntax-rules () ((_ p) (p))))))
	 (import (prefix (rename (except (prefix (name lifetimes) p:) p:unused)
	  (p:make-counter make-saved) (p:invoke invoke-saved)) q:))
	 (define saved (q:make-saved 40))')!
	callback := vm.lookup('saved')!
	gc_collect()
	assert vm.eval('(q:invoke-saved saved)')!.whole() == 41
	assert vm.call(callback, [])!.whole() == 42
	vm.eval('(define saved (q:make-saved 100))')!
	gc_collect()
	assert vm.call(callback, [])!.whole() == 43
	assert vm.eval('(q:invoke-saved saved)')!.whole() == 101
}
