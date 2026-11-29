module scheme

fn syntax_text(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_lexical_variables_can_shadow_every_expression_keyword() {
	for keyword in ['quote', 'if', 'begin', 'lambda', 'define', 'set!', 'let', 'let*', 'letrec',
		'and', 'or', 'cond', 'case', 'do', 'delay', 'quasiquote', 'unquote', 'unquote-splicing'] {
		assert syntax_text('((lambda (${keyword}) (${keyword} 20 22)) +)') == '42', keyword
		assert syntax_text('(let ((${keyword} +)) (${keyword} 20 22))') == '42', keyword
	}
	assert syntax_text('((lambda (if) (set! if +) (if 20 22)) #f)') == '42'
	assert syntax_text('(let () (define if +) (if 20 22))') == '42'
	assert syntax_text('(let ((quote (lambda (x) (+ 1 x)))) (quote 41))') == '42'
	assert syntax_text('(let ((if +)) (if))') == '0'
	assert syntax_text('(list (let ((if +)) (if 20 22)) (if #t 42 0))') == '(42 42)'
}

fn test_cond_auxiliary_identifiers_respect_lexical_binding_identity() {
	assert syntax_text('(let ((else #f)) (cond (else 1) (#t 42)))') == '42'
	assert syntax_text('(let ((else 41)) (cond (else (+ else 1)) (#t 0)))') == '42'
	assert syntax_text('(let ((=> #f)) (cond (#t => (quote ok))))') == 'ok'
	assert syntax_text('(let ((=> 1)) (cond (41 => (+ => 41))))') == '42'
	assert syntax_text('(cond ((+ 20 21) => (lambda (x) (+ x 1))))') == '42'
	assert syntax_text('((lambda (begin) (begin 20 22)) +)') == '42'
}

fn test_quasiquote_markers_respect_lexical_bindings_and_preserve_literal_names() {
	assert syntax_text('(let ((unquote 1)) (quasiquote (unquote (+ 1 2))))') == '(unquote (+ 1 2))'
	assert syntax_text('(let ((unquote 1)) (quasiquote (a (unquote (+ 1 2)) b)))') == '(a (unquote (+ 1 2)) b)'
	assert syntax_text('(let ((unquote-splicing 1)) (quasiquote (a (unquote-splicing (list 1 2)) b)))') == '(a (unquote-splicing (list 1 2)) b)'
	assert syntax_text('(let ((quasiquote +)) (quasiquote 20 22))') == '42'
}

fn test_top_level_and_host_bindings_can_shadow_syntax_across_evaluations() {
	mut vm := new()
	assert vm.eval('(define if +) (if 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval('(if 1 2 3)') or { panic(err) }.as_integer() or { panic(err) } == 6
	assert vm.eval('(define else #f) (cond (else 1) (#t 42))') or { panic(err) }.as_integer() or { panic(err) } == 42
	mut other := new()
	plus := other.lookup('+') or { panic(err) }
	other.define('if', plus) or { panic(err) }
	assert other.eval('(if 20 22)') or { panic(err) }.as_integer() or { panic(err) } == 42
	other.register('quote', fn (mut _vm VM, args []Value) !Value {
		return integer(args[0].as_integer()! + 1)
	}) or { panic(err) }
	assert other.eval('(quote 41)') or { panic(err) }.as_integer() or { panic(err) } == 42
}

fn test_body_definition_regions_are_distinct_from_parameters_and_initializer_regions() {
	assert syntax_text('(define x 1)
		(letrec ((f (lambda () x))) (define x 42) (list (f) x))') == '(1 42)'
	assert syntax_text('(define x 1)
		(let* ((f (lambda () x))) (define x 42) (list (f) x))') == '(1 42)'
	assert syntax_text('((lambda (x) (define x 42) x) 1)') == '42'
	assert syntax_text('((lambda (x) (define x 42) (define (get) x) (get)) 1)') == '42'
	mut vm := new()
	if _ := vm.eval('((lambda (x) (define x x) x) 42)') {
		assert false
	} else {
		assert err is EvalError
		assert err.msg().contains('initialization')
	}
}
