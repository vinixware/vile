module scheme

import reader

// Independent read-only review oracles, deliberately not compiled or executed.
fn record_forward98_install(mut vm VM, provider Value, consumer Value, macro_name string, source string) {
	vm.eval_in(source, provider) or { panic(err.msg()) }
	vm.import_bindings(consumer, provider, {
		macro_name: 'generate'
	}) or { panic(err.msg()) }
}

fn test_record_forward98_unresolved_template_reference_keeps_canonical_key_and_birth_fences() {
	mut vm := new()
	provider := vm.new_environment() or { panic(err.msg()) }
	consumer := vm.new_environment() or { panic(err.msg()) }
	provider_space := vm.environment_space(provider) or { panic(err.msg()) }
	consumer_space := vm.environment_space(consumer) or { panic(err.msg()) }
	mut code := vm.new_code(reader.read_all('') or { panic(err.msg()) }, vm.next_context(), consumer_space, '')
	mut builder := Builder{ code: code, function: &Function{ code: code } }
	mut state := SyntaxExpansion{ origin: reader.no_node }
	label := builder.template_record_identifier(SyntaxIdentifier{
		name:     'private-x'
		raw_name: 'private-x'
		binding:  SyntaxBinding{ kind: .global, name: 'private-x', namespace: provider_space, unbound: true }
	}, 0, mut state) or { panic(err.msg()) }
	key := code.binding_key(label)
	alias := code.generated.aliases[label] or { panic('missing template alias') }
	resolved := builder.resolve_binding(label)
	assert key != label
	assert resolved.introduced == label
	assert resolved.introduced_key == key
	assert resolved.introduced_globals == alias.capture_globals
	assert resolved.introduced_generation == alias.capture_generation
	assert resolved.introduced_generation > 0
	assert resolved.name == 'private-x'
	assert voidptr(resolved.namespace) == voidptr(provider_space)
	assert voidptr(resolved.introduced_namespace) == voidptr(consumer_space)
}

fn test_record_forward98_imported_explicit_helpers_ignore_consumer_traps_and_later_redefinitions() {
	mut vm := new()
	provider := vm.new_environment() or { panic(err.msg()) }
	consumer := vm.new_environment() or { panic(err.msg()) }
	record_forward98_install(mut vm, provider, consumer, 'make-reader', '(define-syntax make-reader
	 (syntax-rules () ((_ exported)
	  (begin (define (exported n) (private-x (make-private n)))
	   (define-record-type private (make-private x) private? (x private-x))))))')
	vm.eval_in('(define (private-x n) -100) (define (make-private n) n)', consumer) or { panic(err.msg()) }
	assert (vm.eval_in('(generate get) (get 42)', consumer) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	vm.eval_in('(define private-x 999) (define make-private 888)', consumer) or { panic(err.msg()) }
	assert (vm.eval_in('(get 43)', consumer) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 43
}

fn test_record_forward98_separate_expansions_keep_distinct_record_types_and_private_locations() {
	mut vm := new()
	provider := vm.new_environment() or { panic(err.msg()) }
	consumer := vm.new_environment() or { panic(err.msg()) }
	record_forward98_install(mut vm, provider, consumer, 'make-family', '(define-syntax make-family
	 (syntax-rules () ((_ exported-make exported-get exported-pred)
	  (begin
	   (define (exported-make n) (make-private n))
	   (define (exported-get r) (private-x r))
	   (define (exported-pred r) (private? r))
	   (define-record-type private (make-private x) private? (x private-x))))))')
	vm.eval_in('(generate make-a get-a a?) (generate make-b get-b b?)', consumer) or { panic(err.msg()) }
	a := vm.eval_in('(make-a 42)', consumer) or { panic(err.msg()) }
	get_a := vm.lookup_in(consumer, 'get-a') or { panic(err.msg()) }
	get_b := vm.lookup_in(consumer, 'get-b') or { panic(err.msg()) }
	pred_a := vm.lookup_in(consumer, 'a?') or { panic(err.msg()) }
	pred_b := vm.lookup_in(consumer, 'b?') or { panic(err.msg()) }
	assert (vm.call(get_a, [a]) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	assert (vm.call(pred_a, [a]) or { panic(err.msg()) }).as_boolean() or { panic(err.msg()) }
	assert !(vm.call(pred_b, [a]) or { panic(err.msg()) }).as_boolean() or { panic(err.msg()) }
	if _ := vm.call(get_b, [a]) {
		assert false
	} else {
		assert err is EvalError
	}
	assert vm.active.len == 0
}

fn test_record_forward98_nested_staged_begin_preserves_canonical_explicit_record_helpers() {
	mut vm := new()
	provider := vm.new_environment() or { panic(err.msg()) }
	consumer := vm.new_environment() or { panic(err.msg()) }
	record_forward98_install(mut vm, provider, consumer, 'make-reader', '(define-syntax make-reader
	 (syntax-rules () ((_ exported)
	  (begin
	   (begin (define (exported n) (private-x (make-private n))))
	   (begin (begin (define-record-type private (make-private x) private? (x private-x))))))))')
	assert (vm.eval_in('(generate get) (get 42)', consumer) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 42
	for name in ['private-x', 'make-private', 'private?'] {
		if _ := vm.lookup_in(consumer, name) {
			assert false, name
		} else {
			assert err.msg().contains('unbound'), err.msg()
		}
	}
}
