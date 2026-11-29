module scheme

fn namespace_syntax_eval(mut vm VM, environment Value, source string) Value {
	return vm.eval_in(source, environment) or { panic('${source}: ${err}') }
}

fn namespace_syntax_error(mut vm VM, environment Value, source string, message string) {
	if _ := vm.eval_in(source, environment) {
		assert false
	} else {
		assert err.msg().contains(message), '${source}: ${err}'
	}
}

fn namespace_syntax_import_root(mut vm VM, environment Value, names []string) {
	mut mapping := map[string]string{}
	for name in names { mapping[name] = name }
	vm.import_bindings(environment, vm.interaction_environment() or { panic(err) }, mapping) or { panic(err) }
}

fn test_exported_macros_keep_private_helpers_variables_and_mutation_in_their_source_namespace() {
	mut vm := new()
	source := vm.new_environment() or { panic(err) }
	consumer := vm.new_environment() or { panic(err) }
	namespace_syntax_import_root(mut vm, source, ['+'])
	namespace_syntax_import_root(mut vm, consumer, ['*', 'list'])
	namespace_syntax_eval(mut vm, source, '(define secret 40)
	 (define (private-helper x) (+ secret x))
	 (define-syntax read-private (syntax-rules () ((_ n) (private-helper n))))
	 (define-syntax bump-private (syntax-rules () ((_) (begin (set! secret (+ secret 1)) secret))))')
	vm.import_bindings(consumer, source, {
		'read-private': 'read'
		'bump-private': 'bump'
	}) or { panic(err) }
	namespace_syntax_eval(mut vm, consumer, '(define secret 999) (define private-helper *) (define + *)')
	assert namespace_syntax_eval(mut vm, consumer, '(read 2)').whole() == 42
	assert namespace_syntax_eval(mut vm, consumer, '(bump)').whole() == 41
	assert namespace_syntax_eval(mut vm, consumer, '(bump)').whole() == 42
	assert write(namespace_syntax_eval(mut vm, consumer, '(list secret (read 1))')) or { panic(err) } == '(999 43)'
	assert vm.lookup_in(source, 'secret') or { panic(err) }.whole() == 42
	assert namespace_syntax_eval(mut vm, source, '(define (private-helper x) (+ secret x 1))').tag == .unspecified
	assert namespace_syntax_eval(mut vm, consumer, '(read 1)').whole() == 44
	gc_collect()
	assert namespace_syntax_eval(mut vm, consumer, '(read 1)').whole() == 44
}

fn test_identically_spelled_globals_and_macros_in_different_namespaces_remain_distinct() {
	mut vm := new()
	a := vm.new_environment() or { panic(err) }
	b := vm.new_environment() or { panic(err) }
	c := vm.new_environment() or { panic(err) }
	namespace_syntax_eval(mut vm, a, '(define secret 20) (define-syntax answer (syntax-rules () ((_) secret)))')
	namespace_syntax_eval(mut vm, b, '(define secret 22) (define-syntax answer (syntax-rules () ((_) secret)))')
	vm.import_bindings(c, a, {
		'answer': 'first'
	}) or { panic(err) }
	vm.import_bindings(c, b, {
		'answer': 'second'
	}) or { panic(err) }
	namespace_syntax_import_root(mut vm, c, ['+'])
	assert namespace_syntax_eval(mut vm, c, '(+ (first) (second))').whole() == 42
	namespace_syntax_error(mut vm, c, 'secret', 'unbound variable secret')
}

fn test_imported_macro_literals_compare_binding_identity_through_renaming_and_reexport() {
	mut vm := new()
	a := vm.new_environment() or { panic(err) }
	b := vm.new_environment() or { panic(err) }
	c := vm.new_environment() or { panic(err) }
	namespace_syntax_eval(mut vm, a, "(define token 1)
	 (define-syntax keyword (syntax-rules () ((_) 1)))
	 (define-syntax variable-match (syntax-rules (token) ((_ token) 'yes) ((_ x) 'no)))
	 (define-syntax keyword-match (syntax-rules (keyword) ((_ keyword) 'yes) ((_ x) 'no)))")
	vm.import_bindings(b, a, {
		'token':          'renamed'
		'keyword':        'renamed-keyword'
		'variable-match': 'match-v'
		'keyword-match':  'match-k'
	}) or { panic(err) }
	vm.import_bindings(c, b, {
		'renamed':         'again'
		'renamed-keyword': 'again-keyword'
		'match-v':         'v'
		'match-k':         'k'
	}) or { panic(err) }
	namespace_syntax_import_root(mut vm, c, ['list'])
	assert write(namespace_syntax_eval(mut vm, c, '(define token 1) (list (v again) (v token) (k again-keyword) (k token))')) or { panic(err) } == '(yes no yes no)'
	assert write(namespace_syntax_eval(mut vm, c, '(let ((again 1) (again-keyword 1)) (list (v again) (k again-keyword)))')) or { panic(err) } == '(no no)'
}

fn test_forward_definition_site_globals_resolve_after_the_source_namespace_grows() {
	mut vm := new()
	a := vm.new_environment() or { panic(err) }
	b := vm.new_environment() or { panic(err) }
	namespace_syntax_eval(mut vm, a, '(define-syntax late (syntax-rules () ((_) hidden)))')
	vm.import_bindings(b, a, {
		'late': 'read-later'
	}) or { panic(err) }
	namespace_syntax_eval(mut vm, b, '(define hidden 999) (define (get) (read-later))')
	namespace_syntax_error(mut vm, b, '(get)', 'unbound variable hidden')
	vm.define_in(a, 'hidden', integer(42)) or { panic(err) }
	assert namespace_syntax_eval(mut vm, b, '(get)').whole() == 42
	vm.define_in(a, 'hidden', integer(43)) or { panic(err) }
	assert namespace_syntax_eval(mut vm, b, '(get)').whole() == 43
}

fn test_macro_generated_private_forward_bindings_survive_export_of_a_generated_macro() {
	mut vm := new()
	a := vm.new_environment() or { panic(err) }
	b := vm.new_environment() or { panic(err) }
	c := vm.new_environment() or { panic(err) }
	namespace_syntax_import_root(mut vm, a, ['+'])
	namespace_syntax_eval(mut vm, a, '(define-syntax make-counter
	 (syntax-rules () ((_ exported)
	  (begin
	   (define-syntax exported (syntax-rules () ((_) (begin (set! hidden (+ hidden 1)) hidden))))
	   (define hidden 40)))))')
	vm.import_bindings(b, a, {
		'make-counter': 'make-counter'
	}) or { panic(err) }
	namespace_syntax_eval(mut vm, b, '(make-counter next)')
	vm.import_bindings(c, b, {
		'next': 'next'
	}) or { panic(err) }
	namespace_syntax_eval(mut vm, c, '(define hidden 999) (define (get) (next))')
	assert namespace_syntax_eval(mut vm, c, '(get)').whole() == 41
	gc_collect()
	assert namespace_syntax_eval(mut vm, c, '(get)').whole() == 42
	assert namespace_syntax_eval(mut vm, c, 'hidden').whole() == 999
	namespace_syntax_error(mut vm, b, 'hidden', 'unbound variable hidden')
}

fn test_imported_macro_can_generate_hygienic_record_types_in_the_consumer_namespace() {
	mut vm := new()
	a := vm.new_environment() or { panic(err) }
	b := vm.new_environment() or { panic(err) }
	namespace_syntax_eval(mut vm, a, '(define-syntax make-reader
	 (syntax-rules () ((_ exported)
	  (begin (define (exported n) (private-x (make-private n)))
	   (define-record-type private (make-private x) private? (x private-x))))))')
	vm.import_bindings(b, a, {
		'make-reader': 'generate'
	}) or { panic(err) }
	assert namespace_syntax_eval(mut vm, b, '(generate get) (get 42)').whole() == 42
	namespace_syntax_error(mut vm, b, 'make-private', 'unbound variable make-private')
	assert namespace_syntax_eval(mut vm, b, '(define make-private 999) (get 43)').whole() == 43
}
