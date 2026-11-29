module scheme

import arena
import hash.fnv
import math
import math.big

fn numeric_table_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_big_component_hash_stream_matches_every_small_exact_boundary() {
	for number in [i64(0), 1, -1, 2147483647, -2147483648, 4294967295, 4294967296, -4294967296,
		9223372036854775807, -9223372036854775807 - 1] {
		value := big.integer_from_i64(number)
		before := value.signum
		assert hash_big_component(fnv.offset64, value) == hash_small_component(fnv.offset64, number), '${number}'
		assert value.signum == before
		assert value == big.integer_from_i64(number)
	}
}

fn test_big_numeric_keys_update_copy_and_retrieve_by_value_in_both_table_modes() {
	for constructor in ['(make-eqv-hashtable)', '(make-hashtable equal-hash equal?)',
		'(make-hashtable (lambda (x) (expt 2 200)) =)'] {
		mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
		assert numeric_table_text(mut vm, '(define h ${constructor})
		 (define n (+ (expt 2 130) 17)) (define r (/ n (+ (expt 2 91) 3)))
		 (hashtable-set! h n 10) (hashtable-set! h r 20) (hashtable-set! h (- n) 30)
		 (hashtable-update! h (+ n 0) (lambda (v) (+ v 1)) 0)
		 (define copied (hashtable-copy h)) (hashtable-delete! h n)
		 (list (hashtable-ref copied (+ (expt 2 130) 17) 0)
		  (hashtable-ref copied (/ (* 2 (+ (expt 2 130) 17)) (* 2 (+ (expt 2 91) 3))) 0)
		  (hashtable-ref copied (- (+ (expt 2 130) 17)) 0)
		  (hashtable-size h) (hashtable-size copied))') == '(11 20 30 2 3)'
		assert vm.active.len == 0
	}
	mut vm := new()
	assert write(vm.eval_alt('h:=make-eqv-hashtable()\nn:=expt(2,130)+17\nr:=n/(expt(2,91)+3)\n' +
		'hashtable-set!(h,n,41)\nhashtable-set!(h,r,99)\nhashtable-update!(h,n,fn(x){x+1},0)\n' +
		'[hashtable-ref(h,n+0,0),hashtable-ref(h,n/(expt(2,91)+3),0)]') or { panic(err) }) or { panic(err) } == '#(42 99)'
}

fn test_nonnegative_big_hash_callback_results_reduce_without_lossy_host_conversion() {
	mut vm := new()
	for source, expected in {
		'(expt 2 200)':                    u64(0)
		'(+ (expt 2 200) 17)':             u64(17)
		'(expt 2 63)':                     u64(0x8000000000000000)
		'(- (expt 2 64) 1)':               u64(0xffffffffffffffff)
		'(+ (expt 2 200) (expt 2 63) 17)': u64(0x8000000000000011)
	} {
		value := vm.eval(source) or { panic(err) }
		assert value.tag == .big_integer
		assert hashtable_callback_hash(value) or { panic(err) } == expected, source
	}
	for source in ['(- (expt 2 200))', '(/ (+ (expt 2 130) 1) 3)', '1/3', '1.0',
		'(string->number "+inf.0")', '(string->number "+nan.0")'] {
		if _ := vm.eval('(hashtable-ref (make-hashtable (lambda (x) ${source}) =) 1 #f)') {
			assert false, source
		} else {
			assert err.msg().contains('non-negative exact integer'), '${source}: ${err}'
		}
		assert vm.active.len == 0
		assert numeric_table_text(mut vm, '42') == '42'
	}
}

fn test_signed_zeros_and_nan_hashes_preserve_existing_equivalence_semantics() {
	positive := real(0.0)
	negative := real(-0.0)
	assert eqv(positive, negative)
	assert identity_key_hash(positive) == identity_key_hash(negative)
	nan_value := real(math.nan())
	for number in [math.nan(), -math.nan()] {
		candidate := real(number)
		assert !eqv(candidate, candidate)
		assert identity_key_hash(candidate) == identity_key_hash(candidate)
	}
	mut vm := new()
	vm.define('nan-key', nan_value) or { panic(err) }
	assert numeric_table_text(mut vm, '(define h (make-eqv-hashtable))
	 (hashtable-set! h 0.0 42) (hashtable-set! h nan-key 99)
	 (list (hashtable-ref h -0.0 0) (hashtable-contains? h nan-key)
	  (integer? (equal-hash nan-key)))') == '(42 #f #t)'
}

fn test_big_hash_cutoff_is_bounded_and_collisions_are_resolved_by_equivalence() {
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	bits := big_hash_word_limit * 32
	assert numeric_table_text(mut vm, '(define a (expt 2 ${bits + 128}))
	 (define b (+ a (expt 2 ${bits + 64})))
	 (define h (make-hashtable equal-hash equal?))
	 (hashtable-set! h a 11) (hashtable-set! h b 22)
	 (list (= (equal-hash a) (equal-hash b)) (eqv? a b)
	  (hashtable-ref h a 0) (hashtable-ref h b 0))') == '(#t #f 11 22)'
	// The public get_bit API takes u32. No operand bit length is narrowed;
	// loop indices come only from the fixed observation limit.
	assert big_hash_word_limit * 32 - 1 < int(u32(0xffffffff))
}

fn test_small_and_big_numeric_hashes_read_immutable_headers_without_allocating() {
	$if gcboehm ? {
		mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
		large := vm.eval('(+ (expt 2 200) 17)') or { panic(err) }
		negative := vm.eval('(- (+ (expt 2 200) 17))') or { panic(err) }
		ratio := vm.eval('(/ (+ (expt 2 130) 17) (+ (expt 2 91) 3))') or { panic(err) }
		small_ratio := vm.eval('-2/3') or { panic(err) }
		inputs := [integer(1), integer(-9223372036854775807 - 1), small_ratio, real(-0.0), large,
			negative, ratio]
		before_negative := negative.big_integer_pointer().value
		gc_collect()
		before := gc_heap_usage().total_bytes
		mut total := u64(0)
		for _ in 0 .. 17 {
			for value in inputs { total ^= identity_key_hash(value) }
			total ^= hashtable_callback_hash(large) or { panic(err) }
		}
		assert gc_heap_usage().total_bytes == before
		assert total != 0
		assert before_negative.signum == -1
		assert negative.big_integer_pointer().value == before_negative
	}
}

fn numeric_table_region(region &arena.Arena) string {
	region.push()
	defer { region.pop() }
	mut vm := new()
	value := vm.eval('(define h (make-hashtable equal-hash equal?))
	 (define n (+ (expt 2 130) 17)) (define r (/ n (+ (expt 2 91) 3)))
	 (hashtable-set! h n 42) (hashtable-set! h r 99)
	 (define frozen (hashtable-copy h)) (hashtable-clear! h)
	 (list (hashtable-ref frozen (+ n 0) 0) (hashtable-ref frozen (/ n (+ (expt 2 91) 3)) 0))') or { panic(err) }
	return write(value) or { panic(err) }
}

fn test_big_numeric_table_keys_survive_source_release_gc_and_owned_region_resets() {
	mut vm := new()
	mut source := '(define h (make-hashtable equal-hash equal?))
	 (hashtable-set! h 1361129467683753853853498429727072845841 42)'.clone()
	vm.eval(source) or { panic(err) }
	unsafe { source.free() }
	gc_collect()
	assert numeric_table_text(mut vm, '(hashtable-ref h (+ (expt 2 130) 17) 0)') == '42'
	mut region := arena.new(chunk_size: 1024)
	defer { region.free() }
	for _ in 0 .. 4 {
		borrowed := numeric_table_region(&region)
		assert !region.is_current()
		exported := borrowed.clone()
		region.reset()
		assert exported == '(42 99)'
		unsafe { exported.free() }
	}
}

fn test_numeric_table_bindings_keep_pristine_identity_after_root_shadowing() {
	mut vm := new()
	report := vm.report_environment(5) or { panic(err) }
	original_ref := vm.lookup('hashtable-ref') or { panic(err) }
	original_hash := vm.lookup('equal-hash') or { panic(err) }
	vm.define('hashtable-ref', integer(0)) or { panic(err) }
	vm.define('equal-hash', integer(0)) or { panic(err) }
	assert eqv(vm.eval_value(symbol('hashtable-ref') or { panic(err) }, report) or { panic(err) }, original_ref)
	assert eqv(vm.eval_value(symbol('equal-hash') or { panic(err) }, report) or { panic(err) }, original_hash)
	vm.eval('(import (prefix (rnrs hashtables) t:))') or { panic(err) }
	assert eqv(vm.lookup('t:hashtable-ref') or { panic(err) }, original_ref)
	assert eqv(vm.lookup('t:equal-hash') or { panic(err) }, original_hash)
	assert numeric_table_text(mut vm, '(define h (t:make-hashtable t:equal-hash equal?))
	 (t:hashtable-set! h (+ (expt 2 130) 17) 42)
	 (t:hashtable-ref h (+ (expt 2 130) 17) 0)') == '42'
}
