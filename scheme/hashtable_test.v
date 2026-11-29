module scheme

fn table_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_hashtable_basic_operations_inspection_and_binding_collections() {
	for mode in ['make-eq-hashtable', 'make-eqv-hashtable',
		'(lambda () (make-hashtable (lambda (x) 0) =))'] {
		mut vm := new()
		assert table_text(mut vm, '(define h (${mode}))
		 (list (hashtable? h) (hashtable-mutable? h) (hashtable-size h)
		  (hashtable-ref h 1 99) (hashtable-contains? h 1))') == '(#t #t 0 99 #f)'
		assert table_text(mut vm, '(hashtable-set! h 1 10) (hashtable-set! h 2 20)
		 (hashtable-set! h 1 11) (hashtable-update! h 2 (lambda (v) (+ v 1)) 100)
		 (hashtable-update! h 3 (lambda (v) (+ v 1)) 100)
		 (list (hashtable-size h) (hashtable-ref h 1 #f) (hashtable-ref h 2 #f) (hashtable-ref h 3 #f))') == '(3 11 21 101)'
		assert table_text(mut vm, '(hashtable-delete! h 2) (hashtable-delete! h 999)
		 (list (hashtable-size h) (hashtable-contains? h 2) (hashtable-ref h 2 42))') == '(2 #f 42)'
		assert table_text(mut vm, '(call-with-values (lambda () (hashtable-entries h))
		 (lambda (keys vals) (for-all (lambda (i) (= (hashtable-ref h (vector-ref keys i) #f) (vector-ref vals i)))
		  (list 0 1))))') == '#t'
		assert table_text(mut vm, '(hashtable-clear! h 8) (list (hashtable-size h) (hashtable-keys h))') == '(0 #())'
	}
	mut vm := new()
	assert table_text(mut vm, '(define e (make-eq-hashtable)) (define v (make-eqv-hashtable))
	 (list (eq? (hashtable-equivalence-function e) eq?) (eq? (hashtable-equivalence-function v) eqv?)
	  (hashtable-hash-function e) (hashtable-hash-function v))') == '(#t #t #f #f)'
	assert table_text(mut vm, '(define hf (lambda (x) 0)) (define ef =)
	 (define h (make-hashtable hf ef 32))
	 (list (eq? hf (hashtable-hash-function h)) (eq? ef (hashtable-equivalence-function h)))') == '(#t #t)'
	for origin in ['vile', 'rnrs'] {
		assert table_text(mut vm, '(import (prefix (${origin} hashtables) ${origin}:))
		 (eq? ${origin}:hashtable-ref hashtable-ref)') == '#t'
	}
	assert write(vm.eval_alt('h:=make-eqv-hashtable()\nhashtable-set!(h,1,42)\nhashtable-ref(h,1,0)') or { panic(err) }) or { panic(err) } == '42'
}

fn test_hashtable_copies_are_shallow_independent_and_immutable_by_default() {
	mut vm := new()
	assert table_text(mut vm, '(define h (make-hashtable string-hash string=?)) (define key (string-copy "key"))
	 (define value (vector 42)) (hashtable-set! h key value)
	 (define frozen (hashtable-copy h)) (define writable (hashtable-copy frozen 42))
	 (hashtable-set! writable "other" 99) (hashtable-delete! h key)
	 (list (hashtable-size h) (hashtable-size frozen) (hashtable-size writable)
	  (hashtable-mutable? frozen) (hashtable-mutable? writable)
	  (eq? (vector-ref (hashtable-keys frozen) 0) key) (eq? (hashtable-ref frozen "key" #f) value))') == '(0 1 2 #f #t #t #t)'
	for source in ['(hashtable-set! frozen "x" 1)', '(hashtable-delete! frozen "key")',
		'(hashtable-clear! frozen)', '(hashtable-update! frozen "key" (lambda (x) (/ 1 0)) 0)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('immutable')
		}
	}
	assert table_text(mut vm, '(define snapshot (hashtable-keys frozen)) (vector-set! snapshot 0 "changed")
	 (list (hashtable-contains? frozen "key") (hashtable-contains? frozen "changed"))') == '(#t #f)'
	assert table_text(mut vm, '(vector-set! value 0 100) (hashtable-ref frozen "key" #f)') == '#(100)'
}

fn test_hashtable_deleted_slots_release_handles_and_storage_is_reused() {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	vm.eval('(define h (make-eqv-hashtable))
	 (let loop ((n 2000)) (if (= n 0) 0 (begin
	  (hashtable-set! h n (vector n)) (hashtable-delete! h n) (loop (- n 1)))))') or { panic(err) }
	table := vm.lookup('h') or { panic(err) }.hashtable_pointer()
	assert table.size == 0 && table.entries.len == 1 && table.buckets.len == 0
	assert !table.entries[0].live && table.entries[0].key.tag == .unspecified && table.entries[0].value.tag == .unspecified
	vm.eval('(hashtable-set! h 1 (vector 1)) (hashtable-clear! h)') or { panic(err) }
	assert table.entries.len == 0 && table.size == 0
}

fn test_hashtable_type_arity_capacity_and_callback_failures_are_recoverable() {
	mut vm := new()
	for source in ['(make-eq-hashtable -1)', '(make-eqv-hashtable 1.0)', '(make-hashtable 1 =)',
		'(make-hashtable (lambda (x) 0) 1)', '(make-hashtable (lambda (x) 0) = 9223372036854775807)',
		'(hashtable-ref 1 2 3)', '(hashtable-set! (make-eq-hashtable) 1)', '(hashtable-size)',
		'(hashtable-update! (make-eq-hashtable) 1 2 3)', '(hashtable-clear! (make-eq-hashtable) -1)',
		'(hashtable-copy (make-eq-hashtable) #t #f)', '(string-hash 1)', '(string-ci-hash 1)',
		'(symbol-hash "x")', '(hashtable-ref (make-hashtable (lambda (x) -1) =) 1 #f)',
		'(hashtable-ref (make-hashtable (lambda (x) 1.0) =) 1 #f)',
		'(hashtable-ref (make-hashtable (lambda (x) (values)) =) 1 #f)',
		'(hashtable-ref (make-hashtable (lambda () 0) =) 1 #f)',
		'(define bad (make-hashtable (lambda (x) 0) (lambda (x y) (values 1 2))))
	  (hashtable-set! bad 1 10) (hashtable-ref bad 1 #f)',
		'(hashtable-update! (make-eqv-hashtable) 1 (lambda (x) (values)) 0)'] {
		if _ := vm.eval('\n' + source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err}'
		}
		assert vm.active.len == 0
		assert table_text(mut vm, '42') == '42'
	}
}

fn test_builtin_table_predicate_inspection_uses_pristine_bindings_after_redefinition() {
	mut vm := new()
	assert table_text(mut vm, '(define original eq?) (set! eq? (lambda (a b) #f))
	 (define h (make-eq-hashtable)) (hashtable-set! h 1 42)
	 (list (original original (hashtable-equivalence-function h)) (hashtable-ref h 1 0))') == '(#t 42)'
}
