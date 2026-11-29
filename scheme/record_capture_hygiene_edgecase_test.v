module scheme

import arena
import reader

fn test_derived_helpers_capture_inner_bindings_and_preserve_already_bound_outer_names() {
	for names in [['p', 'make-p', 'p?', 'p-x'], [r'|\x0;p|', r'make-\x0;p', r'|\x0;p?|', r'|\x0;p-x|'],
		['||', 'make-', '?', '-x'],
		[r'|\x0;source/p|', r'make-\x0;source/p', r'|\x0;source/p?|', r'|\x0;source/p-x|']] {
		mut vm := new()
		type_name, ctor, pred, getter := names[0], names[1], names[2], names[3]
		value := vm.eval('(define (${ctor} x) #f) (define (${pred} x) #f) (define (${getter} x) 99)
  (define-syntax wrap (syntax-rules () ((_ name ctor pred getter)
   (let () (define-record-type name (fields x))
    (list (pred (ctor 42)) (getter (ctor 42)))))))
  (list (wrap ${type_name} ${ctor} ${pred} ${getter}) (${pred} 0) (${getter} 0))') or { panic(err.msg()) }
		assert write(value) or { panic(err.msg()) } == '((#t 42) #f 99)'
	}
}

fn test_derived_helper_contexts_remain_distinct_in_lexical_siblings() {
	mut vm := new()
	value := vm.eval('(define-syntax wrap (syntax-rules () ((_ name ctor pred getter value)
  (let () (define-record-type name (fields x))
   (list (pred (ctor value)) (getter (ctor value)))))))
  (let ((make-p #f) (p? #f) (p-x 99))
   (list (wrap p make-p p? p-x 20) (wrap p make-p p? p-x 22) p? p-x))') or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '((#t 20) (#t 22) #f 99)'
}

fn test_derived_helpers_shadow_imported_names_only_inside_the_introduced_scope() {
	mut vm := new()
	value := vm.eval('(define-library (capture outer)
  (export make-p p? p-x) (import (vile base))
  (begin (define (make-p x) #f) (define (p? x) #f) (define (p-x x) 99)))
  (define-library (capture tools)
  (export wrap) (import (vile base))
  (begin (define-syntax wrap (syntax-rules () ((_ name ctor pred getter)
   (let () (define-record-type name (fields x))
    (list (pred (ctor 42)) (getter (ctor 42)))))))))
  (define-library (capture user)
  (export result unchanged) (import (vile base) (capture outer) (capture tools))
  (begin (define result (wrap p make-p p? p-x)) (define unchanged (p-x 0))))
  (import (capture user)) (list result unchanged)') or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '((#t 42) 99)'
}

fn test_staged_library_record_helpers_preserve_their_captured_namespace_context() {
	mut vm := new()
	value := vm.eval('(define (make-p x) #f) (define (p? x) #f) (define (p-x x) 99)
  (define-syntax library-maker (syntax-rules () ((_ library name ctor pred getter)
   (define-library library (export run) (import (vile base))
    (begin (define-record-type name (fields x))
     (define (run) (list (pred (ctor 42)) (getter (ctor 42)))))))))
  (library-maker (capture first) p make-p p? p-x)
  (library-maker (capture second) p make-p p? p-x)
  (import (prefix (capture first) a:) (prefix (capture second) b:))
  (list (a:run) (b:run) (p? 0) (p-x 0))') or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '((#t 42) (#t 42) #f 99)'
}

fn test_imported_use_contexts_grow_with_reachable_aliases_and_outlive_parent_generated_storage() {
	mut parent := &Code{ doc: reader.read_all('(type make-type type? type-x unrelated)') or { panic(err.msg()) }, syntax_seed: 123 }
	mut builder := Builder{ code: parent, function: &Function{ code: parent } }
	root := builder.rename_syntax(parent.doc.forms[0]) or { panic(err.msg()) }
	ids := parent.nodes(root) or { panic(err.msg()) }
	mut child := &Code{ doc: parent.doc, syntax_seed: 456 }
	mut importer := SourceImporter{ parent: parent, code: child }
	type_id := importer.import_form(ids[0]) or { panic(err.msg()) }
	type_key := child.name(type_id) or { panic(err.msg()) }
	context := child.syntax_use_context(type_key) or { panic('missing imported capture context') }
	assert context.names.len == 1
	mut helper_keys := []string{}
	for source in ids[1..4] {
		id := importer.import_form(source) or { panic(err.msg()) }
		helper_keys << child.name(id) or { panic(err.msg()) }
	}
	assert context.names.len == 4 && 'unrelated' !in context.names
	parent.freeze_syntax_locations()
	assert parent.generated.nodes.len == 0 && isnil(parent.generated.use_contexts)
	gc_collect()
	function := &Function{ code: child }
	mut local := Builder{ code: child, function: function, scope: &Scope{ function: function } }
	for index, raw in ['make-type', 'type?', 'type-x'] {
		assert local.derive_record_name(type_id, raw) or { panic(err.msg()) } == helper_keys[index]
	}
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	for _ in 0 .. 1001 {
		assert local.derive_record_name(type_id, 'type?') or { panic(err.msg()) } == helper_keys[1]
	}
	assert region.used() == before
}

fn test_cross_namespace_record_aliases_share_the_public_mutable_global_location() {
	mut vm := new()
	vm.eval('(define (p? x) #f)
  (define-syntax maker (syntax-rules () ((_ library name ctor pred getter)
   (define-library library (export read-predicate replace-predicate read-value)
    (import (vile base))
    (begin (define-record-type name (fields x))
     (define (read-predicate) pred)
     (define (replace-predicate value) (set! pred value))
     (define (read-value value) (getter (ctor value))))))))
  (maker (capture assignment) p make-p p? p-x)
  (import (capture assignment))') or { panic(err.msg()) }
	mut space := unsafe { &Namespace(nil) }
	for _, library in vm.library_registry().entries {
		if library.name.display == '(capture assignment)' { space = library.space }
	}
	assert !isnil(space)
	slot := space.bindings['p?'] or { panic('missing public predicate') }
	mut private_count := 0
	for name, index in space.bindings {
		if name.len > 0 && name[0] == 0 && !name.starts_with(external_identifier_prefix) && index == slot {
			private_count++
		}
	}
	assert private_count == 1
	vm.eval('(replace-predicate (lambda (value) #f))') or { panic(err.msg()) }
	assert !vm.call(vm.globals[slot], [integer(0)]) or { panic(err.msg()) }.is_true()
	environment := payload_value(.environment, &EvalEnvironment{ owner: vm.owner, space: space })
	vm.eval_in('(set! p? (lambda (value) #t))', environment) or { panic(err.msg()) }
	predicate := vm.eval('(read-predicate)') or { panic(err.msg()) }
	assert eqv(predicate, vm.globals[slot])
	assert vm.call(predicate, [integer(0)]) or { panic(err.msg()) }.is_true()
	assert !vm.eval('(p? 0)') or { panic(err.msg()) }.is_true()
	assert vm.eval('(read-value 42)') or { panic(err.msg()) }.whole() == 42
}

fn test_record_global_alias_operand_covers_the_complete_nonnegative_i32_domain() {
	for index in [int(0), 1, 2147483646, 2147483647] {
		operand := global_alias_operand(index) or { panic(err.msg()) }
		assert operand < 0
		assert global_alias_index(i32(operand)) == index
	}
	assert global_alias_operand(0) or { panic(err.msg()) } == -1
	assert global_alias_operand(2147483647) or { panic(err.msg()) } == -2147483648
	for index in [int(-1), 2147483648] {
		if _ := global_alias_operand(index) {
			assert false
		}
	}
}

fn test_ordinary_global_definitions_keep_zero_alias_operands_and_one_public_binding() {
	mut vm := new()
	vm.eval('(define-syntax def (syntax-rules () ((_ name value) (define name value))))') or { panic(err.msg()) }
	doc := reader.read_all('(def public-value 42)') or { panic(err.msg()) }
	mut code := vm.new_code(doc, vm.next_context(), unsafe { nil }, '')
	function := compile_program(code, doc.forms)
	mut definitions := 0
	for instruction in function.instructions {
		if instruction.op == .define_global {
			assert instruction.b == 0
			definitions++
		}
	}
	assert definitions == 1 && function.names == ['public-value']
}

fn test_staged_type_import_keeps_helper_aliases_before_their_sibling_nodes_are_imported() {
	mut parent := &Code{ doc: reader.read_all('(type make-type type? type-x unrelated)') or { panic(err.msg()) }, syntax_seed: 123 }
	mut b := Builder{ code: parent, function: &Function{ code: parent } }
	root := b.rename_syntax(parent.doc.forms[0]) or { panic(err.msg()) }
	ids := parent.nodes(root) or { panic(err.msg()) }
	mut detached := &Code{ doc: parent.doc, syntax_seed: 456 }
	mut detach := SourceImporter{ parent: parent, code: detached }
	mut owned := []reader.NodeId{}
	for source in ids[..4] { owned << detach.import_form(source) or { panic(err.msg()) } }
	owner_context := detached.syntax_use_context(detached.name(owned[0]) or { panic(err.msg()) }) or { panic('missing detached context') }
	assert owner_context.names.len == 4 && 'unrelated' !in owner_context.names
	parent.freeze_syntax_locations()
	mut stage := &Code{ doc: detached.doc, syntax_seed: 789, namespace: &Namespace{ writable: true } }
	mut import_stage := SourceImporter{ parent: detached, code: stage, share_use_contexts: true }
	type_id := import_stage.import_form(owned[0]) or { panic(err.msg()) }
	assert stage.generated.symbols.len == 1
	function := &Function{ code: stage }
	mut staged_builder := Builder{ code: stage, function: function }
	mut helper_names := []string{}
	for raw in ['make-type', 'type?', 'type-x'] {
		key := staged_builder.derive_record_name(type_id, raw) or { panic(err.msg()) }
		assert key == owner_context.names[raw] or { panic('lost sibling helper') }
		helper_names << key
	}
	// Later sibling imports retain those exact keys. They add syntax cells only
	// for nodes actually requested; their context contains four names, not five.
	for index, source in owned[1..] {
		id := import_stage.import_form(source) or { panic(err.msg()) }
		assert stage.name(id) or { panic(err.msg()) } == helper_names[index]
	}
	detached.freeze_syntax_locations()
	gc_collect()
	context := stage.syntax_use_context(stage.name(type_id) or { panic(err.msg()) }) or { panic('lost staged context') }
	assert context.names.len == 4 && 'unrelated' !in context.names
}

fn test_repeated_capture_context_registration_borrows_equal_maps_without_copying_keys() {
	mut code := &Code{ doc: reader.read_all('') or { panic(err.msg()) }, syntax_seed: 77 }
	context := code.keep_syntax_use_context(77, 1, 2, 0, {
		'type': '\x0077.1'
	})
	// Disjoint filtered entries still merge. Equivalent later registrations
	// must reuse their owned map without temporary copies of each string key.
	assert code.keep_syntax_use_context(77, 1, 2, 0, {
		'type?': '\x0077.2'
	}) == context
	assert context.names.len == 2
	names := {
		'type':  '\x0077.1'
		'type?': '\x0077.2'
	}
	empty := map[string]string{}
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	for _ in 0 .. 1001 {
		assert code.keep_syntax_use_context(77, 1, 2, 0, names) == context
		assert code.keep_syntax_use_context(77, 1, 2, 0, empty) == context
	}
	assert region.used() == before
}
