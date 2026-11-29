module scheme

// Independent context-transfer regressions. Guile oracles are retained beside
// this file; this reviewer did not compile or execute these tests on Vile.
fn anchor_context_review_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_anchor_context_review_earlier_private_binding_and_mutation() {
	mut vm := new()
	vm.eval("(define (anchor-bool value) (if value #t #f))
(define x 100) (define y 200)
(define-syntax make-readers
 (lambda (stx)
  (syntax-case stx ()
   ((_ copied direct value change anchor)
    #'(begin
      (define y 42)
      (define (copied) (datum->syntax #'x 'y))
      (define (direct) #'y)
      (define (value) y)
      (define (change n) (set! y n))
      (define (anchor) #'x))))))
(make-readers copied direct private-value change-private get-anchor)
") or { panic(err.msg()) }
	assert anchor_context_review_text(mut vm, "(list (anchor-bool (free-identifier=? (copied) (direct)))
 (bound-identifier=? (copied) (direct))
 (anchor-bool (free-identifier=? (copied) #'y)) (private-value) x y)") == '(#t #t #f 42 100 200)'
	assert anchor_context_review_text(mut vm, '(change-private 77) (set! y 201)
(list (anchor-bool (free-identifier=? (copied) (direct))) (private-value) x y)') == '(#t 77 100 201)'
}

fn test_anchor_context_review_forward_private_from_bound_anchor() {
	mut vm := new()
	vm.eval("(define (anchor-bool value) (if value #t #f))
(define x 100) (define y 200)
(define-syntax make-forward
 (lambda (stx)
  (syntax-case stx ()
   ((_ copied direct)
    #'(begin
      (define (copied) (datum->syntax #'x 'y))
      (define y 42)
      (define (direct) #'y))))))
(make-forward copied direct)
") or { panic(err.msg()) }
	assert anchor_context_review_text(mut vm, "(list (anchor-bool (free-identifier=? (copied) (direct))) (bound-identifier=? (copied) (direct)) (anchor-bool (free-identifier=? (copied) #'y)) x y)") == '(#t #t #f 100 200)'
}

fn test_anchor_context_review_forward_private_from_unbound_anchor() {
	mut vm := new()
	vm.eval("(define (anchor-bool value) (if value #t #f))
(define x 100) (define y 200)
(define-syntax make-forward
 (lambda (stx)
  (syntax-case stx ()
   ((_ copied direct)
    #'(begin
      (define (copied) (datum->syntax #'not-y 'y))
      (define y 42)
      (define (direct) #'y))))))
(make-forward copied direct)
") or { panic(err.msg()) }
	assert anchor_context_review_text(mut vm, "(list (anchor-bool (free-identifier=? (copied) (direct))) (bound-identifier=? (copied) (direct)) (anchor-bool (free-identifier=? (copied) #'y)) x y)") == '(#t #t #f 100 200)'
}

fn test_anchor_context_review_private_variable_over_public_transformer() {
	mut vm := new()
	vm.eval("(define (anchor-bool value) (if value #t #f))
(define (anchor-bool x) (if x #t #f))
(define x 100) (define-syntax y (syntax-rules () ((_) 200)))
(define-syntax make-readers
 (lambda (stx)
  (syntax-case stx ()
   ((_ copied direct value change)
    #'(begin
      (define y 42)
      (define (copied) (datum->syntax #'x 'y))
      (define (direct) #'y)
      (define (value) y)
      (define (change n) (set! y n)))))))
(make-readers copied direct private-value change-private)
") or { panic(err.msg()) }
	assert anchor_context_review_text(mut vm, "(list (anchor-bool (free-identifier=? (copied) (direct))) (bound-identifier=? (copied) (direct)) (anchor-bool (free-identifier=? (copied) #'y)) (private-value) (y))") == '(#t #t #f 42 200)'
}

fn test_anchor_context_review_private_transformer_over_public_variable() {
	mut vm := new()
	vm.eval("(define (anchor-bool value) (if value #t #f))
(define (anchor-bool x) (if x #t #f))
(define x 100) (define y 200)
(define-syntax make-keyword
 (lambda (stx)
  (syntax-case stx ()
   ((_ copied direct invoke)
    #'(begin
      (define-syntax y (syntax-rules () ((_) 42)))
      (define (copied) (datum->syntax #'x 'y))
      (define (direct) #'y)
      (define-syntax invoke
       (lambda (stx) (list (datum->syntax #'x 'y)))))))))
(make-keyword copied direct invoke-private)
") or { panic(err.msg()) }
	assert anchor_context_review_text(mut vm, "(list (anchor-bool (free-identifier=? (copied) (direct))) (bound-identifier=? (copied) (direct)) (anchor-bool (free-identifier=? (copied) #'y)) (invoke-private) y)") == '(#t #t #f 42 200)'
}

fn test_anchor_context_review_lexical_definition_context() {
	mut vm := new()
	vm.eval('(define (anchor-bool value) (if value #t #f))
(define y 200)') or { panic(err.msg()) }
	assert anchor_context_review_text(mut vm, "(let ((x 10) (y 42))
 (let-syntax ((choose (lambda (stx) (datum->syntax #'x 'y))))
  (let ((x 20) (y 99)) (list (choose) y))))") == '(42 99)'
}

fn test_anchor_context_review_saved_lexical_context() {
	mut vm := new()
	vm.eval('(define (anchor-bool value) (if value #t #f))
(define y 200)') or { panic(err.msg()) }
	assert anchor_context_review_text(mut vm, "(let ((x 10) (y 42))
 (let ((anchor #'x) (original #'y))
  (let ((x 20) (y 99))
   (let ((copy (datum->syntax anchor 'y)))
    (list (anchor-bool (free-identifier=? copy original))
     (bound-identifier=? copy original)
     (anchor-bool (free-identifier=? copy #'y))
     (syntax->datum copy) y)))))") == '(#t #t #f y 99)'
}

fn test_anchor_context_review_list_vector_identifier_context() {
	mut vm := new()
	vm.eval("(define (anchor-bool value) (if value #t #f))
(define x 100) (define y 200)
(define-syntax make-readers
 (lambda (stx)
  (syntax-case stx ()
   ((_ copied direct value change anchor)
    #'(begin
      (define y 42)
      (define (copied) (datum->syntax #'x 'y))
      (define (direct) #'y)
      (define (value) y)
      (define (change n) (set! y n))
      (define (anchor) #'x))))))
(make-readers copied direct private-value change-private get-anchor)
") or { panic(err.msg()) }
	assert anchor_context_review_text(mut vm, "(syntax-case (datum->syntax (get-anchor) '(y #(y y))) ()
 ((a #(b c))
  (list (anchor-bool (free-identifier=? #'a (direct)))
        (anchor-bool (free-identifier=? #'b (direct)))
        (anchor-bool (free-identifier=? #'c (direct)))
        (bound-identifier=? #'a #'b)
        (syntax->datum #'(a #(b c))))))") == '(#t #t #t #t (y #(y y)))'
}

fn test_anchor_context_review_temporary_roundtrip_resists_public_globals() {
	mut vm := new()
	vm.eval("(define (anchor-bool value) (if value #t #f))
(define t 99) (define y 200)
(define temporaries (generate-temporaries '(first second)))
(define a (car temporaries)) (define b (cadr temporaries))
(define a-copy (datum->syntax a (syntax->datum a)))
") or { panic(err.msg()) }
	assert anchor_context_review_text(mut vm, "(list (anchor-bool (free-identifier=? a a-copy))
 (bound-identifier=? a a-copy)
 (anchor-bool (free-identifier=? a b))
 (anchor-bool (free-identifier=? a #'t))
 (anchor-bool (free-identifier=? a-copy #'t))
 (anchor-bool (free-identifier=? a-copy #'y)))") == '(#t #t #f #f #f #f)'
	assert anchor_context_review_text(mut vm, "(set! t 100) (set! y 201)
(list (anchor-bool (free-identifier=? a a-copy))
 (bound-identifier=? a a-copy)
 (anchor-bool (free-identifier=? a b))
 (anchor-bool (free-identifier=? a #'t))
 (anchor-bool (free-identifier=? a-copy #'t))
 (anchor-bool (free-identifier=? a-copy #'y)))") == '(#t #t #f #f #f #f)'
}

// These public host-API tests invoke the manufacturer in a different current
// namespace. Imports provide only datum->syntax; the anchor supplies identity.
fn anchor_context_review_spaces(mut vm VM) (Value, Value) {
	origin := vm.new_environment() or { panic(err.msg()) }
	active := vm.new_environment() or { panic(err.msg()) }
	vm.import_bindings(active, vm.interaction_environment() or { panic(err.msg()) }, {
		'datum->syntax': 'datum->syntax'
	}) or { panic(err.msg()) }
	vm.eval('(define y 800)') or { panic(err.msg()) }
	vm.eval_in('(define x 100) (define y 42)', origin) or { panic(err.msg()) }
	vm.eval_in('(define x 300) (define y 200)', active) or { panic(err.msg()) }
	return origin, active
}

fn test_anchor_context_review_original_public_namespace() {
	mut vm := new()
	origin, active := anchor_context_review_spaces(mut vm)
	anchor := vm.eval_in('(syntax x)', origin) or { panic(err.msg()) }
	manufacture := vm.eval_in("(lambda (id) (datum->syntax id 'y))", active) or { panic(err.msg()) }
	copied := vm.call(manufacture, [anchor]) or { panic(err.msg()) }
	direct := vm.eval_in('(syntax y)', origin) or { panic(err.msg()) }
	public_active := vm.eval_in('(syntax y)', active) or { panic(err.msg()) }
	public_root := vm.eval('(syntax y)') or { panic(err.msg()) }
	assert free_syntax_identifier_equal(copied, direct) or { panic(err.msg()) }
	assert bound_syntax_identifier_equal(copied, direct) or { panic(err.msg()) }
	assert !(free_syntax_identifier_equal(copied, public_active) or { panic(err.msg()) })
	assert !(free_syntax_identifier_equal(copied, public_root) or { panic(err.msg()) })
}

fn test_anchor_context_review_original_private_namespace() {
	mut vm := new()
	origin, active := anchor_context_review_spaces(mut vm)
	vm.eval_in("(define-syntax export-context
 (lambda (stx)
  (syntax-case stx ()
   ((_ anchor direct)
    #'(begin
        (define y 42)
        (define (anchor) #'x)
        (define (direct) #'y))))))
(export-context private-anchor private-direct)
", origin) or { panic(err.msg()) }
	anchor := vm.eval_in('(private-anchor)', origin) or { panic(err.msg()) }
	manufacture := vm.eval_in("(lambda (id) (datum->syntax id 'y))", active) or { panic(err.msg()) }
	copied := vm.call(manufacture, [anchor]) or { panic(err.msg()) }
	direct := vm.eval_in('(private-direct)', origin) or { panic(err.msg()) }
	public_origin := vm.eval_in('(syntax y)', origin) or { panic(err.msg()) }
	public_active := vm.eval_in('(syntax y)', active) or { panic(err.msg()) }
	public_root := vm.eval('(syntax y)') or { panic(err.msg()) }
	assert free_syntax_identifier_equal(copied, direct) or { panic(err.msg()) }
	assert bound_syntax_identifier_equal(copied, direct) or { panic(err.msg()) }
	assert !(free_syntax_identifier_equal(copied, public_origin) or { panic(err.msg()) })
	assert !(free_syntax_identifier_equal(copied, public_active) or { panic(err.msg()) })
	assert !(free_syntax_identifier_equal(copied, public_root) or { panic(err.msg()) })
}
