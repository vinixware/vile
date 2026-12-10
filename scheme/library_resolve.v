module scheme

import os
import reader
import strings

fn vile_base_name(name LibraryName) bool {
	return name.parts.len == 2 && !name.parts[0].number && !name.parts[1].number && name.parts[0].text == 'vile' && name.parts[1].text == 'base'
}

fn library_file_error(code &Code, id reader.NodeId, cause IError) IError {
	return code.source_failure(id, cause)
}

pub fn (mut vm VM) add_library_path(path string) ! {
	vm.ready()!
	resolved := source_path(path, '')!
	mut registry := vm.library_registry()
	if resolved !in registry.paths { registry.paths << resolved }
}

fn (mut vm VM) resolve_library(name LibraryName, caller string, search_root string) !&Library {
	mut registry := vm.library_registry()
	if library := registry.entries[name.key] { return library }
	if library := vm.standard_library(name) { return library }
	if path, root := vm.find_library_file(name, caller, search_root) {
		declarations := vm.library_file_declarations(path, root)!
		mut found := false
		for declaration in declarations { if declaration.name.key == name.key { found = true } }
		if !found { return failure('${path} does not declare library ${name.display}') }
		for declaration in declarations { vm.register_library(declaration)! }
		registry.source_roots[path] = root
		return unsafe { registry.entries[name.key] }
	}
	return failure('library not found: ${name.display}')
}

fn library_path_component(part LibraryNamePart) string {
	name := part.text
	if name == '' { return '%00' }
	mut result := strings.new_builder(name.len)
	defer { unsafe { result.free() } }
	for i, value in name {
		if (value >= `a` && value <= `z`) || (value >= `A` && value <= `Z`)
			|| (value >= `0` && value <= `9` && (i > 0 || part.number)) || value in [
			`-`,
			`_`,
		] {
			result.write_u8(value)
		} else {
			result.write_u8(`%`)
			result.write_u8('0123456789abcdef'[value >> 4])
			result.write_u8('0123456789abcdef'[value & 15])
		}
	}
	return result.str()
}

fn (mut vm VM) register_library_file(path string) ! {
	for declaration in vm.library_file_declarations(path, os.dir(path))! {
		vm.register_library(declaration)!
	}
}

fn (mut vm VM) library_file_declarations(path string, root string) ![]&LibraryDeclaration {
	doc := read_source_input(vm, path: path) or { return source_error(path, err) }
	mut code := vm.new_code(doc, vm.next_context(), unsafe { nil }, path)
	code.sources = source_documents(doc, path, root, code.syntax_seed)
	mut current := unsafe { &Machine(nil) }
	if vm.active.len > 0 {
		current = vm.active.last()
		code.expansions = current.expansions
	}
	defer { if !isnil(current) { current.expansions = code.expansions } }
	mut b := Builder{ code: code, function: &Function{ code: code } }
	mut declarations := []&LibraryDeclaration{cap: doc.forms.len}
	mut names := map[string]bool{}
	registry := vm.library_registry()
	for form in doc.forms {
		nodes := code.nodes(form) or { return library_file_error(code, form, err) }
		if nodes.len == 0 || code.node(nodes[0])!.kind != .symbol || code.datum_name(nodes[0])! != 'define-library' {
			return library_file_error(code, form, failure('library source may contain only define-library declarations'))
		}
		declaration := b.library_declaration(nodes) or { return library_file_error(code, form, err) }
		if declaration.name.key in names || declaration.name.key in registry.entries {
			return library_file_error(code, form, failure('duplicate library ${declaration.name.display}'))
		}
		if declaration.name.parts[0].text == 'scheme' && !declaration.name.parts[0].number {
			return library_file_error(code, form, failure('the scheme library namespace is reserved'))
		}
		if vile_base_name(declaration.name) {
			return library_file_error(code, form, failure('the vile base library is reserved'))
		}
		names[declaration.name.key] = true
		declarations << declaration
	}
	return declarations
}

fn (mut vm VM) standard_library(name LibraryName) ?&Library {
	if name.parts.len == 3 && !name.parts[0].number && !name.parts[1].number && !name.parts[2].number && name.parts[0].text in [
		'rnrs',
		'vile',
	] && name.parts[1].text == 'io' && name.parts[2].text == 'ports' {
		return vm.selected_transcoder_library(name)
	}

	if name.parts.len == 3 && !name.parts[0].number && !name.parts[1].number && !name.parts[2].number
		&& name.parts[0].text in ['rnrs', 'vile'] && name.parts[1].text == 'arithmetic'
		&& name.parts[2].text in ['fixnums', 'flonums', 'bitwise'] {
		return vm.selected_arithmetic_library(name)
	}
	if name.parts.len == 3 && !name.parts[0].number && !name.parts[1].number && !name.parts[2].number
		&& name.parts[0].text in ['rnrs', 'vile'] && name.parts[1].text == 'records'
		&& name.parts[2].text in ['procedural', 'inspection', 'syntactic'] {
		return vm.selected_record_library(name)
	}
	if name.parts.len != 2 || name.parts[0].number || name.parts[1].number { return none }
	full := name.parts[0].text == 'vile' && name.parts[1].text == 'base'
	selected := (name.parts[0].text in ['vile', 'rnrs'] && name.parts[1].text in [
		'lists',
		'sorting',
		'enums',
		'hashtables',
		'unicode',
		'bytevectors',
		'syntax-case',
		'eval',
	]) || (name.parts[0].text == 'vile' && name.parts[1].text in ['fixnums', 'flonums', 'bitwise',
		'keywords', 'setters', 'optargs', 'goops'])
	if !full && !selected && name.parts[0].text != 'scheme' { return none }
	mut names := []string{}
	if full {
		// This list includes the shared dialect's additional forms, not modes.
		names = 'quote if begin lambda lambda* delay delay-force define define* set! let let* letrec and or cond case do quasiquote unquote unquote-splicing else => when unless letrec* case-lambda let-values let*-values define-values parameterize define-record-type define-class standard-define-class class define-accessor define-extended-generic define-extended-generics define-generic define-method define-method* method method* record-type-descriptor record-constructor-descriptor define-enumeration endianness eol-style error-handling-mode file-options buffer-mode include include-ci cond-expand define-syntax let-syntax letrec-syntax syntax-rules syntax-case syntax with-syntax quasisyntax unsyntax unsyntax-splicing define-library import return break continue vile:statement'.split(' ')
	} else {
		catalog := if selected {
			selected_library_export_names(name.parts[1].text) or { return none }
		} else {
			standard_library_export_names(name.parts[1].text) or { return none }
		}
		names = catalog.split(' ')
	}
	environment := vm.report_environment(5) or { return none }
	space := vm.environment_space(environment) or { return none }
	if full {
		for key, _ in space.bindings { names << key }
	}
	mut exports := []LibraryBinding{cap: names.len}
	for key in names {
		binding := vm.namespace_binding(space, key)
		if binding.kind != .global || binding.global_slot >= 0 || report_slot(binding.namespace, binding.global_slot) {
			exports << compact_library_export(key, binding)
		}
	}
	if exports.len == 0 { return none }
	library := &Library{ name: name, space: space, status: .ready, exports: exports }
	mut registry := vm.library_registry()
	registry.entries[name.key] = library
	return library
}

fn (vm &VM) find_library_file(name LibraryName, caller string, search_root string) ?(string, string) {
	mut roots := []string{}
	if caller != '' { roots << os.dir(caller) }
	if search_root != '' { roots << search_root }
	if !isnil(vm.libraries) {
		if source_root := vm.libraries.source_roots[caller] { roots << source_root }
		roots << vm.libraries.paths
	}
	roots << os.getwd()
	mut components := []string{len: name.parts.len}
	for i, part in name.parts { components[i] = library_path_component(part) }
	relative := components.join(os.path_separator)
	mut seen := map[string]bool{}
	for root in roots {
		if root in seen { continue }
		seen[root] = true
		for suffix in ['.sld', '.scm', '.vile'] {
			path := os.join_path(root, relative + suffix)
			if os.is_file(path) { return path, root }
		}
	}
	return none
}

fn (mut vm VM) library_available(name LibraryName, caller string, search_root string) !bool {
	if !isnil(vm.libraries) {
		if library := vm.libraries.entries[name.key] {
			return library.status in [.registered, .ready]
		}
	}
	if _ := vm.standard_library(name) { return true }
	if !name.parts[0].number && name.parts[0].text == 'scheme' { return false }
	path, _ := vm.find_library_file(name, caller, search_root) or { return false }
	doc := read_source_input(vm, path: path) or {
		if is_control_transfer(err) { return err }
		return false
	}
	mut code := &Code{ doc: doc, source_path: path }
	if doc.arena.has_labels() { code.enable_datum_graphs() }
	mut b := Builder{ code: code, function: &Function{ code: code } }
	mut found := false
	for form in doc.forms {
		nodes := code.nodes(form) or { return false }
		if nodes.len < 2 || code.node(nodes[0]) or { return false }.kind != .symbol { return false }
		if code.datum_name(nodes[0]) or { return false } != 'define-library' { return false }
		candidate := b.library_name(nodes[1]) or { return false }
		if candidate.key == name.key { found = true }
	}
	return found
}

fn (mut vm VM) selected_arithmetic_library(name LibraryName) ?&Library {
	catalog := selected_library_export_names(name.parts[2].text) or { return none }
	environment := vm.report_environment(5) or { return none }
	space := vm.environment_space(environment) or { return none }
	keys := catalog.split(' ')
	mut exports := []LibraryBinding{cap: keys.len}
	for key in keys {
		binding := vm.namespace_binding(space, key)
		exports << compact_library_export(key, binding)
	}
	library := &Library{ name: name, space: space, status: .ready, exports: exports }
	mut registry := vm.library_registry()
	registry.entries[name.key] = library
	return library
}

fn (mut vm VM) selected_record_library(name LibraryName) ?&Library {
	catalog := record_library_exports(name.parts[2].text)
	environment := vm.report_environment(5) or { return none }
	space := vm.environment_space(environment) or { return none }
	keys := catalog.split(' ')
	mut exports := []LibraryBinding{cap: keys.len}
	for key in keys {
		binding := if key in ['fields', 'mutable', 'immutable', 'parent', 'protocol', 'sealed',
			'opaque', 'nongenerative', 'parent-rtd'] {
			SyntaxBinding{ kind: .keyword, name: 'record-aux:${key}' }
		} else {
			vm.namespace_binding(space, key)
		}
		exports << compact_library_export(key, binding)
	}
	library := &Library{ name: name, space: space, status: .ready, exports: exports }
	mut registry := vm.library_registry()
	registry.entries[name.key] = library
	return library
}
