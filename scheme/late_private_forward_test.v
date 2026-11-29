module scheme

fn check_late_private_forward(initial string, procedural bool) {
	mut vm := new()
	if initial != '' { vm.eval(initial) or { panic(err) } }
	transformer := if procedural {
		"(lambda (stx) (syntax-case stx () ((_ first second)
    #'(begin (define (first) (syntax private-token))
             (define private-token 42)
             (define (second) (syntax private-token))))))"
	} else {
		'(syntax-rules () ((_ first second)
    (begin (define (first) (syntax private-token))
           (define private-token 42)
           (define (second) (syntax private-token)))))'
	}
	vm.eval('(define-syntax private-forward ' + transformer + ')
  (private-forward first-private second-private)') or { panic(err) }
	first := vm.eval('(first-private)') or { panic(err) }
	second := vm.eval('(second-private)') or { panic(err) }
	assert free_syntax_identifier_equal(first, second) or { panic(err) }, 'initial=${initial} procedural=${procedural}'
	vm.eval('(define private-token 99)') or { panic(err) }
	public := vm.eval('(syntax private-token)') or { panic(err) }
	assert free_syntax_identifier_equal(first, second) or { panic(err) }, 'initial=${initial} procedural=${procedural}'
	assert !(free_syntax_identifier_equal(first, public) or { panic(err) })
}

fn test_procedural_private_forward_captures_a_previously_unbound_identifier() {
	check_late_private_forward('', true)
}

fn test_procedural_private_forward_shadows_an_existing_definition_site_variable() {
	check_late_private_forward('(define private-token 100)', true)
}

fn test_procedural_private_forward_shadows_an_existing_definition_site_transformer() {
	check_late_private_forward('(define-syntax private-token (syntax-rules () ((_) 100)))', true)
}

fn test_legacy_private_forward_shadows_an_existing_definition_site_transformer() {
	check_late_private_forward('(define-syntax private-token (syntax-rules () ((_) 100)))', false)
}
