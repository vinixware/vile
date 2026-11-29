module scheme

import arena
import reader

// Independent source58 lazy-key resolution/fence oracles. Not executed here.
fn test_independent_lazy_alias_key_preserves_transport_and_global_birth_fence() {
	mark := &SyntaxWrap{ domain: &SyntaxLexicalDomain{}, mark: 1 }
	mut scratch := arena.new(chunk_size: 1024)
	key := syntax_capture_family(mark, scratch) + '/x'
	scratch.free()
	mut known := {
		key: 1
	}
	mut code := &Code{ doc: reader.read_all('') or { panic(err.msg()) }, known_globals: &known }
	function := &Function{ code: code }
	mut builder := Builder{ code: code, function: function }
	namespace := &Namespace{ writable: false }
	context := &SyntaxLookupContext{}
	frozen := SyntaxBinding{ kind: .global, name: 'x', namespace: namespace, global_slot: 7, assignable: false }
	name := code.identifier_alias(IdentifierAlias{ context: context, binding: frozen, wrap: mark, capture_globals: 10, use_name: 'x' }) or { panic(err.msg()) }
	assert code.generated.aliases[name].capture_key == ''
	old := builder.resolve_binding(name)
	assert old.global_slot == 7 && voidptr(old.namespace) == voidptr(namespace)
	assert !old.assignable
	retained := code.generated.aliases[name]
	assert retained.capture_key == key
	assert same_syntax_transport(retained.binding, frozen)
	assert voidptr(retained.context) == voidptr(context)
	assert retained.capture_globals == 10 && retained.use_name == 'x'
	known[key] = 11
	fresh := builder.resolve_binding(name)
	assert fresh.kind == .global && fresh.global_slot == 11
	assert same_syntax_transport(code.generated.aliases[name].binding, frozen)
}

fn test_independent_lazy_alias_key_respects_existing_scope_cutoff_and_new_child_binding() {
	mark := &SyntaxWrap{ domain: &SyntaxLexicalDomain{}, mark: 1 }
	mut scratch := arena.new(chunk_size: 1024)
	key := syntax_capture_family(mark, scratch) + '/x'
	scratch.free()
	mut code := &Code{ doc: reader.read_all('') or { panic(err.msg()) } }
	function := &Function{ code: code }
	old_function := &Function{ code: code }
	mut boundary := &Scope{ function: function }
	stale_slot := boundary.declare(key)
	mut builder := Builder{ code: code, function: function, scope: boundary }
	name := code.identifier_alias(IdentifierAlias{ binding: SyntaxBinding{ kind: .lexical, name: 'x', function: old_function, slot: 7 }, wrap: mark, capture_scope: boundary, capture_slots: function.slot_count }) or { panic(err.msg()) }
	old := builder.resolve_binding(name)
	assert old.kind == .lexical && old.slot == 7
	assert voidptr(old.function) == voidptr(old_function)
	assert stale_slot == 0
	mut child := &Scope{ parent: boundary, function: function }
	new_slot := child.declare(key)
	builder.scope = child
	fresh := builder.resolve_binding(name)
	assert fresh.kind == .lexical && fresh.slot == new_slot
	assert voidptr(fresh.function) == voidptr(function)
}

fn test_independent_imported_legacy_records_resolve_staged_sibling_helpers_without_public_capture() {
	mut vm := new_with_options(Options{ max_steps: 1000000, max_frames: 32, max_expansions: 128 }) or { panic(err.msg()) }
	result := vm.eval('
 (define-library (edge staged-records)
  (export make-reader)
  (import (scheme base))
  (begin
   (define-syntax make-reader
    (syntax-rules ()
     ((_ getter)
      (begin
       (define-record-type private (make-private x) private? (x private-x))
       (define (getter n) (private-x (make-private n)))))))))
 (import (prefix (edge staged-records) p:))
 (define private-x 99)
 (define-syntax forward (syntax-rules () ((_ getter) (p:make-reader getter))))
 (forward first-reader)
 (p:make-reader second-reader)
 (list (first-reader 42) (second-reader 11) private-x)') or { panic(err.msg()) }
	assert write(result) or { panic(err.msg()) } == '(42 11 99)'
}
