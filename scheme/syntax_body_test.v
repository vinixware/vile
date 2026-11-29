module scheme

fn body_syntax_eval(source string) string {
	mut vm := new()
	return write(vm.eval(source) or { panic('${source}\n${err}') }) or { panic(err) }
}

fn test_generated_definitions_bind_the_entire_body_before_closures_are_compiled() {
	assert body_syntax_eval('(define-syntax def (syntax-rules () ((_ name value) (define name value))))
		(let () (define (get) x) (def x 42) (get))') == '42'
	assert body_syntax_eval('(define-syntax def (syntax-rules () ((_ name value) (define name value))))
		(let () (def get (lambda () x)) (def x 42) (get))') == '42'
	assert body_syntax_eval('(define-syntax defs (syntax-rules () ((_ x y) (begin (define x (lambda () (y))) (define y (lambda () 42))))))
		(let () (defs f g) (f))') == '42'
	assert body_syntax_eval('(define-syntax def (syntax-rules () ((_ name value) (define name value))))
		(let-syntax ((wrapped (syntax-rules () ((_ name) (begin (def name 42))))))
			(define (get) x) (wrapped x) (get))') == '42'
}

fn test_generated_definitions_keep_private_introduced_bindings_and_export_captured_names() {
	assert body_syntax_eval('(define-syntax private (syntax-rules () ((_ name) (begin (define temporary 42) (define name (lambda () temporary))))))
		(let ((temporary 1)) (let () (private get) (list temporary (get))))') == '(1 42)'
	assert body_syntax_eval('(define-syntax def (syntax-rules () ((_ name) (define name 42))))
		(define-syntax wrapped (syntax-rules () ((_ name) (def name))))
		(let () (wrapped x) x)') == '42'
	assert body_syntax_eval('(define-syntax def (syntax-rules () ((_ name) (define name 42)))) (def x) x') == '42'
}

fn test_duplicate_definitions_and_definitions_inside_expression_operands_are_rejected() {
	for source in ['(let () (define x 1) (define x 2) x)', '(+ 1 (define x 2))',
		'(if #t (define x 2) #f)', '(list (begin (define x 2) x))',
		'(if #t (define-syntax x (syntax-rules () ((_) 42))) #f)'] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
		}
	}
	assert body_syntax_eval('(if #t 42 (define x 1))') == '42'
	assert body_syntax_eval('(begin (define x 1) (define y 41) (+ x y))') == '42'
}

fn test_definition_discovery_expands_left_to_right_and_defers_initializers() {
	check := '(define-syntax check (syntax-rules (x) ((_ target x) (define target 1)) ((_ target arg) (define target 2)))) '
	def := '(define-syntax def (syntax-rules () ((_ name value) (define name value)))) '
	assert body_syntax_eval(check + '(let () (check result x) (define x 42) result)') == '1'
	assert body_syntax_eval(check + def + '(let () (check result x) (def x 42) result)') == '1'
	assert body_syntax_eval(check + '(let () (define x 42) (check result x) result)') == '2'
	assert body_syntax_eval(check + def + '(let () (def x 42) (check result x) result)') == '2'
}

fn test_definitions_cannot_shadow_keywords_needed_to_discover_their_group() {
	for source in ['(let () (define define 3) define)', '(let () (begin (define begin list)) begin)',
		'(let-syntax ((foo (syntax-rules () ((_ (proc args ...) body ...) (define proc (lambda (args ...) body ...))))))
			(let ((x 3)) (foo (plus x y) (+ x y)) (define foo x) (plus foo x)))'] {
		mut vm := new()
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('shadows a keyword'), '${source}: ${err}'
		}
	}
}
