module scheme

import reader
import arena

struct LibraryNamePart {
	text   string
	number bool
}

struct LibraryName {
	key     string
	parts   []LibraryNamePart
	display string
}

enum ImportTransformKind as u8 {
	only
	except
	prefix
	rename
}

struct ImportRename {
	from string
	to   string
}

struct ImportTransform {
	kind    ImportTransformKind
	names   []string
	prefix  string
	renames []ImportRename
}

// Transformations are stored outside-in and applied in reverse order. Import
// nesting never consumes native stack space or creates a linked heap tree.
struct ImportSet {
	library     LibraryName
	source_path string
	search_root string
	transforms  []ImportTransform
}

struct ImportItems[T] {
mut:
	items []T
	owned bool
}

fn (mut selected ImportItems[T]) release() {
	if selected.owned {
		unsafe { selected.items.free() }
		selected.owned = false
	}
}

fn (mut selected ImportItems[T]) replace(items []T) {
	selected.release()
	selected.items = items
	selected.owned = true
}

fn (mut b Builder) library_identifier(id reader.NodeId) !string {
	if b.code.node(id)!.kind != .symbol { return failure('expected an import identifier') }
	return b.code.datum_name(id)
}

fn (mut b Builder) library_name(id reader.NodeId) !LibraryName {
	nodes := b.code.nodes(id)!
	if nodes.len == 0 { return failure('library name must be nonempty') }
	mut parts := filled_storage(nodes.len, LibraryNamePart{})
	mut keys := filled_storage(nodes.len, '')
	mut labels := filled_storage(nodes.len, '')
	for i, node in nodes {
		kind := b.code.node(node)!.kind
		if kind == .symbol {
			text := b.code.datum_name(node)!
			container_store_validated(mut parts, i, LibraryNamePart{text, false})
			container_store_validated(mut keys, i, 's${text.len}:${text}')
			container_store_validated(mut labels, i, binding_diagnostic_name(external_identifier_key(text)))
		} else if kind == .number {
			value := b.code.atom_datum(node)!
			if !is_exact_integer(value) || exact_sign(value) < 0 {
				return failure('library name numbers must be exact nonnegative integers')
			}
			text := number_notation(value, 10)!
			container_store_validated(mut parts, i, LibraryNamePart{text, true})
			container_store_validated(mut keys, i, 'n${text};')
			container_store_validated(mut labels, i, text)
		} else {
			return failure('library name parts must be identifiers or exact nonnegative integers')
		}
	}
	return LibraryName{ key: keys.join('/'), parts: parts, display: '(${labels.join(' ')})' }
}

fn (mut b Builder) import_set(id reader.NodeId) !ImportSet {
	group_base := if isnil(b.code.graphs) { 0 } else { b.code.graphs.groups.len }
	defer {
		if !isnil(b.code.graphs) { b.code.graphs.groups.trim(group_base) }
	}
	mut cursor := id
	mut transforms := []ImportTransform{}
	for {
		parts := b.code.nodes(cursor)!
		if parts.len == 0 { return failure('import set must be nonempty') }
		if b.code.node(parts[0])!.kind != .symbol { break }
		head := b.code.datum_name(parts[0])!
		if head !in ['only', 'except', 'prefix', 'rename'] { break }
		// These words are also legal library-name components. A selector's
		// operand is itself a list; (only) or (prefix part) names a library.
		if parts.len == 1 || b.code.node(parts[1])!.kind in [.symbol, .number] { break }
		b.code.enter_syntax_group(cursor)!
		match head {
			'only', 'except' {
				mut names := filled_storage(parts.len - 2, '')
				for i in 2 .. parts.len {
					container_store_validated(mut names, i - 2, external_identifier_key(b.library_identifier(parts[i])!))
				}
				transforms << ImportTransform{ kind: if head == 'only' { .only } else { .except }, names: names }
			}
			'prefix' {
				if parts.len != 3 { return failure('prefix import set needs exactly one prefix') }
				transforms << ImportTransform{ kind: .prefix, prefix: b.library_identifier(parts[2])! }
			}
			'rename' {
				mut names := map[string]bool{}
				mut renames := filled_storage(parts.len - 2, ImportRename{})
				for i in 2 .. parts.len {
					pair := b.code.nodes(parts[i])!
					if pair.len != 2 {
						return failure('import rename needs an old and new identifier')
					}
					from := external_identifier_key(b.library_identifier(pair[0])!)
					to := external_identifier_key(b.library_identifier(pair[1])!)
					if from in names {
						return failure('duplicate import rename for ${binding_diagnostic_name(from)}')
					}
					names[from] = true
					container_store_validated(mut renames, i - 2, ImportRename{from, to})
				}
				transforms << ImportTransform{ kind: .rename, renames: renames }
			}
			else {}
		}
		cursor = parts[1]
	}
	return ImportSet{ library: b.library_name(cursor)!, source_path: b.code.source_file(id), search_root: b.code.source_library_root(), transforms: transforms }
}

fn transformed_imports[T](spec ImportSet, exports []T) !ImportItems[T] {
	if spec.transforms.len == 0 { return ImportItems[T]{ items: exports } }
	// Heap maps already release storage between passes. Keep that reuse and
	// transfer the last array directly rather than retaining whole scratch chunks.
	if !arena.active() { return transform_import_passes(spec, exports) }
	mut storage := arena.new(chunk_size: 1024)
	defer { storage.free() }
	selected := transform_imports_in(spec, exports, storage) or {
		// This private pass produces only unlocated EvalError diagnostics.
		// Its allocator has already been popped; copy before releasing scratch.
		return failure(err.msg().clone())
	}
	items := selected.items
	// Empty prefixes leave the original catalog untouched and need no copy.
	if items.data == exports.data && items.len == exports.len {
		return ImportItems[T]{ items: exports }
	}
	mut result := filled_storage(items.len, T{})
	for i, item in items {
		// Selectors and explicit renames can still borrow persistent names.
		// Only names generated by a prefix in scratch require a durable copy.
		name := if storage.owns(item.name.str) { item.name.clone() } else { item.name }
		container_store_validated(mut result, i, renamed_import(item, name))
	}
	return ImportItems[T]{ items: result, owned: true }
}

fn transform_imports_in[T](spec ImportSet, exports []T, storage arena.Arena) !ImportItems[T] {
	storage.push()
	defer { storage.pop() }
	return transform_import_passes(spec, exports)
}

fn transform_import_passes[T](spec ImportSet, exports []T) !ImportItems[T] {
	mut current := ImportItems[T]{ items: exports }
	track_names := !arena.active()
	mut names := ImportNameOwnership{}
	mut transferred := false
	defer {
		if transferred {
			names.release_metadata()
		} else {
			names.release(current.items)
			current.release()
		}
	}
	for i := spec.transforms.len - 1; i >= 0; i-- {
		items := current.items
		transform := spec.transforms[i]
		match transform.kind {
			.only, .except {
				mut available := map[string]bool{}
				defer { unsafe { available.free() } }
				for item in items { available[item.name] = true }
				mut wanted := map[string]bool{}
				defer { unsafe { wanted.free() } }
				for name in transform.names {
					if name !in available {
						return failure('import set has no identifier ${binding_diagnostic_name(name)}')
					}
					wanted[name] = true
				}
				mut selected := []T{cap: if transform.kind == .only {
					wanted.len
				} else {
					items.len - wanted.len
				}}
				was_all := names.all
				was_mixed := names.flags.len > 0
				mut selected_names := import_selection_name_flags(if was_mixed { selected.cap } else { 0 })
				for j, item in items {
					if (item.name in wanted) == (transform.kind == .only) {
						selected << item
						if was_mixed { selected_names << names.owns(j) }
					} else {
						names.discard(j, item.name, items.len)
					}
				}
				names.release_metadata()
				current.replace(selected)
				names.all = was_all && selected.len > 0
				names.flags = selected_names
			}
			.prefix {
				if transform.prefix == '' { continue }
				mut renamed := filled_storage(items.len, T{})
				for j, item in items {
					name := prefixed_import_name(transform.prefix, item.name)
					container_store_validated(mut renamed, j, renamed_import(item, name))
				}
				names.release(items)
				current.replace(renamed)
				names.all = track_names && renamed.len > 0
			}
			.rename {
				mut available := map[string]bool{}
				defer { unsafe { available.free() } }
				for item in items { available[item.name] = true }
				mut replacements := map[string]string{}
				defer { unsafe { replacements.free() } }
				if u64(transform.renames.len) <= u64(~u32(0)) { replacements.reserve(u32(transform.renames.len)) }
				for rename in transform.renames {
					if rename.from !in available {
						return failure('import set has no identifier ${binding_diagnostic_name(rename.from)}')
					}
					replacements[rename.from] = rename.to
				}
				mut renamed := filled_storage(items.len, T{})
				for j, item in items {
					name := replacements[item.name] or { item.name }
					container_store_validated(mut renamed, j, renamed_import(item, name))
					if name.str != item.name.str { names.discard(j, item.name, items.len) }
				}
				current.replace(renamed)
			}
		}
		check_import_collisions(current.items)!
	}
	transferred = true
	return current
}

fn check_import_collisions[T](items []T) ! {
	// Keep only indices into the immutable input, not another full binding
	// table. Do not reserve by input length: duplicate aliases may be numerous.
	mut names := map[string]int{}
	defer { unsafe { names.free() } }
	for i, item in items {
		if index := names[item.name] {
			mut same := false
			$if T is LibraryBinding {
				same = same_compact_import_binding(items[index], item)
			} $else {
				same = same_syntax_binding(items[index].binding, item.binding)
			}
			if !same { return failure('conflicting imports for ${binding_diagnostic_name(item.name)}') }
		} else {
			names[item.name] = i
		}
	}
}

fn renamed_import[T](item T, name string) T {
	$if T is LibraryBinding {
		return LibraryBinding{ ...item, name: name }
	} $else {
		return NamespaceImport{name, item.binding}
	}
}

fn same_compact_import_binding(a LibraryBinding, b LibraryBinding) bool {
	// Compact comparisons occur within one catalog: encoded report slots
	// share its immutable report owner; user-library globals are absolute.
	if isnil(a.syntax) || isnil(b.syntax) {
		return isnil(a.syntax) && isnil(b.syntax) && a.slot == b.slot
	}
	return same_syntax_binding(
		SyntaxBinding{ kind: a.syntax.kind, name: a.syntax.name, namespace: a.syntax.namespace, transformer: a.syntax.transformer, top_level: a.syntax.kind == .transformer },
		SyntaxBinding{ kind: b.syntax.kind, name: b.syntax.name, namespace: b.syntax.namespace, transformer: b.syntax.transformer, top_level: b.syntax.kind == .transformer })
}

fn (spec &ImportSet) caller_path(fallback string) string {
	return if spec.source_path != '' { spec.source_path } else { fallback }
}
