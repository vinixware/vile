module scheme

import reader

// Read-only review's independent oracles. These intentionally use the private
// location API to isolate birth-time rules from macro expansion's alias naming.
fn review_birth_builder(mut vm VM) &Builder {
	code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), unsafe { nil }, '')
	return &Builder{ code: code, function: &Function{ code: code } }
}

fn review_birth_pending(mut builder Builder, fallback SyntaxBinding, key string) SyntaxBinding {
	return SyntaxBinding{
		...fallback
		introduced:            key
		introduced_namespace:  builder.code.namespace
		introduced_globals:    builder.syntax_global_count()
		introduced_generation: builder.code.syntax_global_generation_floor() or { panic(err.msg()) }
	}
}

fn review_birth_identifier(mut vm VM, binding SyntaxBinding, context &SyntaxLookupContext, wrap &SyntaxWrap) Value {
	data := &SyntaxObjectData{
		owner:   vm.owner
		context: context
		tree:    &SyntaxTree{
			context:     context
			nodes:       [SyntaxTreeNode{ kind: .symbol, car: 0 }]
			identifiers: [SyntaxIdentifier{ name: 'x', raw_name: 'x', binding: binding, wrap: wrap, context: context }]
		}
	}
	return wrapped_syntax(data, 0) or { panic(err.msg()) }
}

fn test_independent_private_birth_transport_does_not_discard_either_fence() {
	mut vm := new()
	public_slot := vm.bind_global('x', integer(1))
	key := '\x00~h-birth-transport/x'
	older_slot := vm.bind_global(key, integer(99))
	mut builder := review_birth_builder(mut vm)
	pending := review_birth_pending(mut builder, SyntaxBinding{
		kind:        .global
		name:        'x'
		global_slot: public_slot
		assignable:  true
	}, key)
	assert runtime_syntax_binding(vm.owner, pending).binding.global_slot == public_slot
	once := builder.current_syntax_binding(pending)
	assert once.introduced == pending.introduced
	assert once.introduced_globals == pending.introduced_globals
	assert once.introduced_generation == pending.introduced_generation
	twice := builder.current_syntax_binding(once)
	assert twice.global_slot == public_slot
	assert twice.global_slot != older_slot
	assert runtime_syntax_binding(vm.owner, once).binding.global_slot == public_slot
	builder.code.release_compile_borrows()
}

fn test_independent_private_birth_set_does_not_redeclare_but_same_slot_definition_does() {
	mut vm := new()
	public_slot := vm.bind_global('x', integer(1))
	key := '\x00~h-birth-redeclare/x'
	old_private_slot := vm.bind_global(key, integer(99))
	mut builder := review_birth_builder(mut vm)
	pending := review_birth_pending(mut builder, SyntaxBinding{
		kind:        .global
		name:        'x'
		global_slot: public_slot
		assignable:  true
	}, key)
	before := vm.owner.syntax_generation
	// This mirrors resolved-global set!: value storage, no declaration effect.
	container_store(mut vm.globals, old_private_slot, integer(100))
	assert vm.owner.syntax_generation == before
	assert runtime_syntax_binding(vm.owner, pending).binding.global_slot == public_slot
	// A real declaration may reuse an existing slot but has a new birth event.
	assert vm.bind_global(key, integer(42)) == old_private_slot
	assert vm.owner.syntax_generation >= pending.introduced_generation
	assert runtime_syntax_binding(vm.owner, pending).binding.global_slot == old_private_slot
	assert builder.current_syntax_binding(pending).global_slot == old_private_slot
	builder.code.release_compile_borrows()
}

fn test_independent_private_birth_new_syntax_alias_can_point_to_an_older_provider() {
	mut vm := new()
	provider := vm.new_environment() or { panic(err.msg()) }
	vm.eval_in('(define-syntax old-provider (syntax-rules () ((_) 42)))', provider) or { panic(err.msg()) }
	provider_space := vm.environment_space(provider) or { panic(err.msg()) }
	original := vm.namespace_binding(provider_space, 'old-provider')
	provider_location := syntax_global_location(vm.owner, provider_space, 'old-provider') or { panic('missing provider location') }
	public_slot := vm.bind_global('x', integer(1))
	mut builder := review_birth_builder(mut vm)
	key := '\x00~h-birth-import/x'
	pending := review_birth_pending(mut builder, SyntaxBinding{
		kind:        .global
		name:        'x'
		global_slot: public_slot
	}, key)
	assert provider_location.generation < pending.introduced_generation
	vm.install_import(unsafe { nil }, NamespaceImport{ name: key, binding: original })
	destination := syntax_global_location(vm.owner, unsafe { nil }, key) or { panic('missing destination location') }
	assert destination.generation >= pending.introduced_generation
	assert destination.canonical().generation < pending.introduced_generation
	assert runtime_syntax_binding_equal(pending, original, vm.owner, vm.owner)
	assert same_syntax_binding(builder.current_syntax_binding(pending), original)
	builder.code.release_compile_borrows()
}

fn test_independent_private_birth_owner_generation_is_not_borrowed_from_another_vm() {
	mut a := new()
	mut b := new()
	original_a := a.bind_global('x', integer(1))
	original_b := b.bind_global('x', integer(1))
	key := '\x00~h-birth-owner/x'
	mut ab := review_birth_builder(mut a)
	mut bb := review_birth_builder(mut b)
	left := review_birth_pending(mut ab, SyntaxBinding{ kind: .global, name: 'x', global_slot: original_a }, key)
	right := review_birth_pending(mut bb, SyntaxBinding{ kind: .global, name: 'x', global_slot: original_b }, key)
	private_a := a.bind_global(key, integer(42))
	assert runtime_syntax_binding(a.owner, left).binding.global_slot == private_a
	assert runtime_syntax_binding(b.owner, right).binding.global_slot == original_b
	assert !runtime_syntax_binding_equal(left, right, a.owner, b.owner)
	assert !runtime_syntax_binding_equal(left, a.namespace_binding(unsafe { nil }, key), b.owner, a.owner)
	ab.code.release_compile_borrows()
	bb.code.release_compile_borrows()
}

fn test_independent_private_birth_datum_to_syntax_keeps_pending_binding_identity() {
	mut vm := new()
	public_slot := vm.bind_global('x', integer(1))
	mut builder := review_birth_builder(mut vm)
	mut expansion := SyntaxExpansion{ domain: builder.syntax_mark_domain() }
	wrap := expansion.transcription_wrap(unsafe { nil })
	key := '\x00~h-birth-datum/x'
	pending := review_birth_pending(mut builder, SyntaxBinding{
		kind:        .global
		name:        'x'
		global_slot: public_slot
	}, key)
	// The anchor's complete context has only the public x. Manufacturing x must
	// preserve the anchor's controlled-capture identity and pending private fence.
	context := builder.capture_syntax_lookup_context() or { panic(err.msg()) }
	anchor := review_birth_identifier(mut vm, pending, context, wrap)
	copy := datum_to_syntax(anchor, text_value(.symbol, 'x')) or { panic(err.msg()) }
	assert bound_syntax_identifier_equal(anchor, copy) or { panic(err.msg()) }
	assert free_syntax_identifier_equal(anchor, copy) or { panic(err.msg()) }
	private_slot := vm.bind_global(key, integer(42))
	assert private_slot != public_slot
	assert free_syntax_identifier_equal(anchor, copy) or { panic(err.msg()) }
	assert runtime_syntax_binding(vm.owner, (syntax_identifier_info(copy) or { panic(err.msg()) }).binding).binding.global_slot == private_slot
	builder.code.release_compile_borrows()
}

fn test_independent_private_birth_real_set_preserves_location_and_declaration_generation() {
	mut vm := new()
	vm.eval('(define x 1)') or { panic(err.msg()) }
	before := vm.eval('(syntax x)') or { panic(err.msg()) }
	// Ensure location recording is active; normal public comparisons need no
	// private generation fence, but writes still must not create new locations.
	mut builder := review_birth_builder(mut vm)
	builder.code.syntax_global_generation_floor() or { panic(err.msg()) }
	vm.eval('(define y 0)') or { panic(err.msg()) }
	generation := vm.owner.syntax_generation
	vm.eval('(set! x 42)') or { panic(err.msg()) }
	assert vm.owner.syntax_generation == generation
	after := vm.eval('(syntax x)') or { panic(err.msg()) }
	assert free_syntax_identifier_equal(before, after) or { panic(err.msg()) }
	assert (vm.lookup('x') or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	builder.code.release_compile_borrows()
}

fn test_independent_private_birth_datum_to_syntax_from_real_forward_anchor() {
	mut vm := new()
	vm.eval("(define x 100)
  (define-syntax private-copy
   (lambda (stx)
    (syntax-case stx ()
     ((_ first copied second)
      #'(begin
          (define (first) #'x)
          (define (copied) (datum->syntax #'x 'x))
          (define x 42)
          (define (second) #'x))))))
  (private-copy before-private copied-private after-private)") or { panic(err.msg()) }
	before := vm.eval('(before-private)') or { panic(err.msg()) }
	copied := vm.eval('(copied-private)') or { panic(err.msg()) }
	after := vm.eval('(after-private)') or { panic(err.msg()) }
	public := vm.eval('(syntax x)') or { panic(err.msg()) }
	assert free_syntax_identifier_equal(before, after) or { panic(err.msg()) }
	assert bound_syntax_identifier_equal(before, copied) or { panic(err.msg()) }
	assert free_syntax_identifier_equal(before, copied) or { panic(err.msg()) }
	assert !(free_syntax_identifier_equal(copied, public) or { panic(err.msg()) })
}
