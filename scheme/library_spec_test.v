module scheme

import reader

fn parsed_library_import(source string) ImportSet {
	code := &Code{ doc: reader.read_all(source) or { panic(err) } }
	mut b := Builder{ code: code, function: &Function{ code: code } }
	return b.import_set(code.doc.forms[0]) or { panic('${source}: ${err}') }
}

fn library_import_names(items []NamespaceImport) []string {
	mut names := []string{len: items.len}
	for i, item in items { names[i] = item.name }
	return names
}

fn test_library_names_preserve_component_types_boundaries_and_case_folding() {
	assert parsed_library_import('(EXAMPLE utility 1)').library.display == '(example utility 1)'
	assert parsed_library_import('(example 01)').library.key == parsed_library_import('(example 1)').library.key
	assert parsed_library_import('(a/b c)').library.key != parsed_library_import('(a b/c)').library.key
	assert parsed_library_import('(42)').library.parts[0].number
	assert parsed_library_import('(example 9223372036854775807)').library.parts[1].text == '9223372036854775807'
	for source in ['()', '(example -1)', '(example 1.0)', '(example 1/2)', '(example "x")',
		'(example #t)', '(example . x)'] {
		code := &Code{ doc: reader.read_all(source) or { panic(err) } }
		mut b := Builder{ code: code, function: &Function{ code: code } }
		if _ := b.import_set(code.doc.forms[0]) {
			assert false, source
		}
	}
}

fn test_import_transformations_apply_inside_out_and_preserve_binding_identity() {
	x := SyntaxBinding{ kind: .global, name: 'private-x', global_slot: 1 }
	y := SyntaxBinding{ kind: .global, name: 'private-y', global_slot: 2 }
	base := [NamespaceImport{'x', x}, NamespaceImport{'y', y}]
	for source, expected in {
		'(example)':                                         ['x', 'y']
		'(only (example) x)':                                ['x']
		'(only (example))':                                  []string{}
		'(except (example) x)':                              ['y']
		'(except (example))':                                ['x', 'y']
		'(prefix (example) p-)':                             ['p-x', 'p-y']
		'(rename (example) (x y) (y x))':                    ['y', 'x']
		'(only (prefix (rename (example) (x a)) p-) p-a)':   ['p-a']
		'(rename (only (prefix (example) p-) p-x) (p-x a))': ['a']
	} {
		mut selected := transformed_imports(parsed_library_import(source), base) or { panic('${source}: ${err}') }
		defer { selected.release() }
		items := selected.items
		assert library_import_names(items) == expected, source
		if items.len > 0 {
			assert same_syntax_binding(items[0].binding, if source == '(except (example) x)' {
				y
			} else {
				x
			})
		}
	}
	assert library_import_names(base) == ['x', 'y']
	assert same_syntax_binding(base[0].binding, x)
}

fn test_import_transformations_validate_missing_names_and_collisions_in_parallel() {
	x := SyntaxBinding{ kind: .global, name: 'x', global_slot: 1 }
	y := SyntaxBinding{ kind: .global, name: 'y', global_slot: 2 }
	base := [NamespaceImport{'x', x}, NamespaceImport{'y', y}]
	for source in ['(only (example) absent)', '(except (example) absent)',
		'(rename (example) (absent x))', '(rename (example) (x y))', '(only (prefix (example) p-) x)'] {
		if _ := transformed_imports(parsed_library_import(source), base) {
			assert false, source
		}
	}
	aliases := [NamespaceImport{'x', x}, NamespaceImport{'y', x}]
	mut renamed := transformed_imports(parsed_library_import('(rename (example) (x y))'), aliases) or { panic(err) }
	defer { renamed.release() }
	assert library_import_names(renamed.items) == [
		'y',
		'y',
	]
	mut selected := transformed_imports(parsed_library_import('(only (example) x x)'), base) or { panic(err) }
	defer { selected.release() }
	assert library_import_names(selected.items) == ['x']
}

fn test_import_set_parser_rejects_malformed_modifiers() {
	// Selector words are legal library-name components (R7RS §§5.2,5.6.1).
	// These cases use an invalid empty import-set operand, not a valid name.
	for source in ['(only ())', '(except ())', '(prefix ())', '(rename ())', '(only (example) 1)',
		'(except (example) #t)', '(prefix (example))', '(prefix (example) 1)',
		'(prefix (example) p- extra)', '(rename (example) x)', '(rename (example) (x))',
		'(rename (example) (x y extra))', '(rename (example) (x 1))', '(rename (example) (x y) (x z))',
		'(only #t y)'] {
		code := &Code{ doc: reader.read_all(source) or { panic(err) } }
		mut b := Builder{ code: code, function: &Function{ code: code } }
		if _ := b.import_set(code.doc.forms[0]) {
			assert false, source
		}
	}
}

fn test_selector_names_are_parsed_as_libraries_when_they_have_name_components() {
	for source in ['(only)', '(except)', '(prefix part)', '(rename one two)', '(only x y)'] {
		parsed := parsed_library_import(source)
		assert parsed.transforms.len == 0
		assert parsed.library.display == source
	}
}

fn test_deeply_nested_import_sets_use_flat_transform_storage() {
	mut source := '(example)'
	for _ in 0 .. 200 { source = '(prefix ${source} p-)' }
	parsed := parsed_library_import(source)
	assert parsed.transforms.len == 200
	base := [NamespaceImport{'x', SyntaxBinding{ kind: .global, name: 'x', global_slot: 1 }}]
	mut selected := transformed_imports(parsed, base) or { panic(err) }
	defer { selected.release() }
	items := selected.items
	assert items.len == 1
	assert items[0].name == 'p-'.repeat(200) + 'x'
}
