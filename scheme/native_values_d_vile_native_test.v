module scheme

fn native_values_root_enabled(vm &VM, name string) !bool {
 scope := unsafe { &NativeScope(vm.native_execution_scope) }
 root := vm.lookup(name)!.procedure_pointer().function
 return scope.plans.any(voidptr(it.root) == voidptr(root) && !it.disabled)
}

fn test_native_values_fixed_arities_and_scalar_producer() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define (zero)(call-with-values (lambda()(values)) (lambda()42)))
  (define (one n)(call-with-values (lambda()(values n)) (lambda(a)(+ a 1))))
  (define (many n)(call-with-values (lambda()(values n 2 3 4 5 6 7 8)) (lambda(a b c d e f g h)(+ a b c d e f g h))))
  (define (scalar n)(call-with-values (lambda() (+ n 1)) (lambda(a)(+ a 1))))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('zero')!,[])!.whole() == 42
  assert vm.call(vm.lookup('one')!,[integer(40)])!.whole() == 41
  assert vm.call(vm.lookup('many')!,[integer(7)])!.whole() == 42
  assert vm.call(vm.lookup('scalar')!,[integer(40)])!.whole() == 42
  for name in ['zero','one','many','scalar'] { assert native_values_root_enabled(vm,name)! }
  hits,deopts := vm.native_execution_stats()
  assert hits == 4 && deopts == 0
  return unspecified()
 })!
}

fn test_native_values_order_and_shared_parent_locations() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define (work n)
  (call-with-values
   (lambda()(values (begin (set! n (+ n 1)) n) (begin (set! n (* n 10)) n)))
   (lambda(a b)(+ (* a 100) b n))))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('work')!,[integer(3)])!.whole() == 480
  assert native_values_root_enabled(vm,'work')!
  return unspecified()
 })!
}

fn test_native_values_nested_and_pending_operand_work() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define (work n)(+ 100 (* 2
  (call-with-values
   (lambda()(call-with-values (lambda()(values n 3)) (lambda(a b)(values (+ a b) (* a b)))))
   (lambda(a b)(+ a b)))) 7))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('work')!,[integer(5)])!.whole() == 153
  assert native_values_root_enabled(vm,'work')!
  return unspecified()
 })!
}

fn test_native_values_tail_loop_and_private_helpers() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define (work n)(let loop ((i n)(acc 0)) (if (= i 0) acc
  (loop (- i 1) (+ acc (call-with-values
   (lambda() (let ((x (+ i 1))) (values i x)))
   (lambda(a b)(let ((c (+ a b))) c))))))))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('work')!,[integer(1000)])!.whole() == 1002000
  hits,deopts := vm.native_execution_stats()
  assert hits == 1 && deopts == 0
  return unspecified()
 })!
}

fn test_native_values_same_code_capture_providers_refresh_after_gc() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define (make offset)(lambda(n)(call-with-values (lambda()(values n offset)) (lambda(a b)(+ a b)))))
  (define a (make 10)) (define b (make 100))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('a')!,[integer(2)])!.whole() == 12
  assert vm.call(vm.lookup('b')!,[integer(3)])!.whole() == 103
  vm.eval('(set! a (make 1000))')!
  $if gcboehm ? { gc_collect() }
  assert vm.call(vm.lookup('a')!,[integer(4)])!.whole() == 1004
  assert native_values_root_enabled(vm,'a')!
  _,deopts := vm.native_execution_stats()
  assert deopts == 0
  return unspecified()
 })!
}

fn test_native_values_aliases_and_builtin_rebinding_guards() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define bridge call-with-values) (define pack values)
  (define (work n)(bridge (lambda()(pack n)) (lambda(a)(+ a 1))))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('work')!,[integer(4)])!.whole() == 5
  assert native_values_root_enabled(vm,'work')!
  vm.eval('(set! pack (lambda(n)(+ n 10)))')!
  assert vm.call(vm.lookup('work')!,[integer(4)])!.whole() == 15
  vm.eval('(set! bridge (lambda(p c)99))')!
  assert vm.call(vm.lookup('work')!,[integer(4)])!.whole() == 99
  return unspecified()
 })!
}

fn test_native_values_lexical_shadowing_keeps_user_procedures() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define (work n)(let ((call-with-values (lambda(p c)77)) (values (lambda(x)(+ x 10))))
  (call-with-values (lambda()(values n)) (lambda(a)a))))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('work')!,[integer(4)])!.whole() == 77
  return unspecified()
 })!
}

fn test_native_values_observable_control_procedures_do_not_become_markers() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define (get) (let ((x 1)) values))
  (define (truth)(let ((x 1))(if values 42 0)))
  (define (pass f) f) (define (observe)(let ((x 1))(pass call-with-values)))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('get')!,[])!.pointer() == vm.lookup('values')!.pointer()
  assert vm.call(vm.lookup('truth')!,[])!.whole() == 42
  assert vm.call(vm.lookup('observe')!,[])!.pointer() == vm.lookup('call-with-values')!.pointer()
  for name in ['get','truth','observe'] { assert !native_values_root_enabled(vm,name)! }
  return unspecified()
 })!
}

fn test_native_values_rest_and_escaping_callbacks_use_vm_protocol() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define (rest n)(call-with-values (lambda()(values n 2 3)) (lambda args (car args))))
  (define (escape n)(call-with-values (lambda()(values n)) (lambda(a)(lambda()a))))
  (define (external p c)(call-with-values p c))
  (define producer (lambda()(values 20 22))) (define consumer (lambda(a b)(+ a b)))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('rest')!,[integer(42)])!.whole() == 42
  escaped := vm.call(vm.lookup('escape')!,[integer(42)])!
  assert vm.call(escaped,[])!.whole() == 42
  assert vm.call(vm.lookup('external')!,[vm.lookup('producer')!,vm.lookup('consumer')!])!.whole() == 42
  for name in ['rest','escape','external'] { assert !native_values_root_enabled(vm,name)! }
  return unspecified()
 })!
}

fn test_native_values_arity_errors_and_source_match_vm() {
 for expression in [
  '(define (work)(call-with-values (lambda()(values 1 2)) (lambda(a)a)))',
  '(define (work)(call-with-values (lambda()1) (lambda(a b)(+ a b))))',
  '(define (work)(call-with-values (lambda(x)x) (lambda(a)a)))',
 ] {
  mut plain := new_with_options(Options{max_steps: 0,max_frames: 0})!
  plain.eval(expression)!
  mut expected := ''
  plain.call(plain.lookup('work')!,[]) or { expected = err.msg(); unspecified() }
  assert expected != ''
  mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
  vm.eval(expression)!
  vm.with_native_execution(fn [expected] (mut vm VM) !Value {
   mut actual := ''
   vm.call(vm.lookup('work')!,[]) or { actual = err.msg(); unspecified() }
   assert actual == expected
   return unspecified()
  })!
 }
}

fn test_native_values_overflow_rolls_back_all_effects_before_replay() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define cells (let ((count 0)) (list
  (lambda(v b)(call-with-values (lambda()
   (set! count (+ count 1)) (vector-set! v 0 (+ (vector-ref v 0) 1))
   (bytevector-u8-set! b 0 (+ (bytevector-u8-ref b 0) 1)) (values count 9223372036854775807))
   (lambda(a c)(+ a c)))) (lambda()count))))
  (define work (car cells)) (define get (cadr cells))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  v := vector([integer(10)]); b := bytevector([u8(20)])
  assert vm.call(vm.lookup('work')!,[v,b])!.tag == .big_integer
  assert v.vector_pointer().items[0].whole() == 11
  assert b.bytevector_items()! == [u8(21)]
  assert vm.call(vm.lookup('get')!,[])!.whole() == 1
  _,deopts := vm.native_execution_stats()
  // The outer transaction fails, then its scalar consumer independently
  // declines the overflowing addition during ordinary VM replay.
  assert deopts == 2
  scope := unsafe { &NativeScope(vm.native_execution_scope) }
  root := vm.lookup('work')!.procedure_pointer().function
  assert scope.plans.any(voidptr(it.root) == voidptr(root) && it.disabled)
  return unspecified()
 })!
}

fn test_native_values_internal_definitions_reset_on_each_activation() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define (work n)(let loop ((i n)(sum 0)) (if (= i 0) sum
  (loop (- i 1) (+ sum (call-with-values (lambda()(define x (+ i 1))(values i x))
    (lambda(a b)(define x (+ a b)) x)))))))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('work')!,[integer(100)])!.whole() == 10200
  _,deopts := vm.native_execution_stats()
  assert deopts == 0
  return unspecified()
 })!
}

fn test_native_values_continuations_keep_vm_dynamic_extent() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define saved #f) (define (work n)(call-with-values
  (lambda()(call/cc (lambda(k)(set! saved k)(values n 2)))) (lambda(a b)(+ a b))))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('work')!,[integer(40)])!.whole() == 42
  assert vm.call(vm.lookup('saved')!,[integer(10),integer(20)])!.whole() == 30
  assert !native_values_root_enabled(vm,'work')!
  return unspecified()
 })!
}

fn test_native_values_steps_budget_stays_on_vm() {
 mut vm := new_with_options(Options{max_steps: 20,max_frames: 0})!
 vm.eval('(define (work n)(call-with-values (lambda()(values n 2)) (lambda(a b)(+ a b))))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  vm.call(vm.lookup('work')!,[integer(40)]) or {
   assert err.msg().contains('budget') || err.msg().contains('limit')
   hits,_ := vm.native_execution_stats()
   assert hits == 0
   return unspecified()
  }
  assert false
  return unspecified()
 })!
}

fn test_native_values_vile_callbacks_share_the_same_lowering() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval_alt('work := fn(n) { call-with-values(fn() { values(n, 2) }, fn(a,b) { a + b }) }')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('work')!,[integer(40)])!.whole() == 42
  assert native_values_root_enabled(vm,'work')!
  return unspecified()
 })!
}

fn test_native_values_producer_branches_scalar_and_explicit_values() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define (work n)(call-with-values (lambda()(if (= n 0) (values 41) (+ n 1))) (lambda(a)(+ a 1))))')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('work')!,[integer(0)])!.whole() == 42
  assert vm.call(vm.lookup('work')!,[integer(40)])!.whole() == 42
  assert native_values_root_enabled(vm,'work')!
  return unspecified()
 })!
}

fn test_native_values_hygienic_private_references_preserve_binding_identity() {
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval('(define-syntax build-work (syntax-rules () ((_ name)
  (define (name n)(call-with-values (lambda()(values n 2)) (lambda(a b)(+ a b)))))))
  (build-work work)')!
 vm.with_native_execution(fn (mut vm VM) !Value {
  assert vm.call(vm.lookup('work')!,[integer(40)])!.whole() == 42
  assert native_values_root_enabled(vm,'work')!
  vm.eval('(set! call-with-values (lambda(p c)99))')!
  assert vm.call(vm.lookup('work')!,[integer(40)])!.whole() == 99
  return unspecified()
 })!
}

fn test_native_values_early_local_read_does_not_reuse_previous_iteration() {
 source := '(define (work n)(let loop ((i n))(if (= i 0) 0
  (call-with-values (lambda() (if (= i 1) x 0) (define x i) (values x))
   (lambda(a)(loop (- a 1)))))))'
 mut plain := new_with_options(Options{max_steps: 0,max_frames: 0})!
 plain.eval(source)!
 mut expected := ''
 plain.call(plain.lookup('work')!,[integer(2)]) or { expected = err.msg(); unspecified() }
 assert expected.contains('initializ')
 mut vm := new_with_options(Options{max_steps: 0,max_frames: 0})!
 vm.eval(source)!
 vm.with_native_execution(fn [expected] (mut vm VM) !Value {
  mut actual := ''
  vm.call(vm.lookup('work')!,[integer(2)]) or { actual = err.msg(); unspecified() }
  assert actual == expected
  _,deopts := vm.native_execution_stats()
  assert deopts > 0
  return unspecified()
 })!
}
