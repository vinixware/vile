module scheme

fn test_nested_macro_freezing_keeps_same_spelled_private_names_in_distinct_libraries() {
	mut vm := new()
	value := vm.eval('(define-library (edge a) (export emit-a) (import (scheme base))
 (begin (define x 10)
  (define-syntax emit-a (syntax-rules () ((_ k out) (k out x))))))
(define-library (edge b) (export emit-b) (import (scheme base))
 (begin (define x 20)
  (define-syntax emit-b (syntax-rules () ((_ k out a) (k out a x))))))
(import (edge a) (edge b))
(define-syntax build (syntax-rules () ((_ out a b)
 (define-syntax out (syntax-rules () ((_ ) (list a b)))))))
(define-syntax step (syntax-rules () ((_ out a) (emit-b build out a))))
(emit-a step output) (output)') or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(10 20)'
	gc_collect()
	assert write(vm.eval('(output)') or { panic(err.msg()) }) or { panic(err.msg()) } == '(10 20)'
}
