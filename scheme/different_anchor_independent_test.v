module scheme

// Corroborated by /tmp/vile-different-anchor-guile-probe.scm and R6RS12.6:
// datum->syntax transfers the complete context, not just the anchor's spelling.
fn test_independent_datum_to_syntax_different_anchor_recovers_private_forward_binding() {
	mut vm := new()
	vm.eval("(define x 100)
  (define y 200)
  (define-syntax private-different-copy
   (lambda (stx)
    (syntax-case stx ()
     ((_ first second)
      #'(begin
          (define (first) (datum->syntax #'x 'y))
          (define y 42)
          (define (second) #'y))))))
  (private-different-copy first-private second-private)") or { panic(err.msg()) }
	first := vm.eval('(first-private)') or { panic(err.msg()) }
	second := vm.eval('(second-private)') or { panic(err.msg()) }
	public := vm.eval('(syntax y)') or { panic(err.msg()) }
	assert free_syntax_identifier_equal(first, second) or { panic(err.msg()) }
	assert bound_syntax_identifier_equal(first, second) or { panic(err.msg()) }
	assert !(free_syntax_identifier_equal(first, public) or { panic(err.msg()) })
	assert write(vm.eval('(list x y)') or { panic(err.msg()) }) or { panic(err.msg()) } == '(100 200)'
	vm.eval('(set! y 201)') or { panic(err.msg()) }
	assert free_syntax_identifier_equal(first, second) or { panic(err.msg()) }
	assert !(free_syntax_identifier_equal(first, vm.eval('(syntax y)') or { panic(err.msg()) }) or { panic(err.msg()) })
}
