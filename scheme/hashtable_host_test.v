module scheme

import arena

fn test_public_v_host_calls_enter_custom_table_and_update_drivers() {
	mut vm := new()
	hash_function := vm.lookup('equal-hash') or { panic(err) }
	equivalence := vm.lookup('equal?') or { panic(err) }
	table := vm.call(vm.lookup('make-hashtable') or { panic(err) }, [hash_function, equivalence]) or { panic(err) }
	key := list([integer(1), integer(2)])
	assert vm.call(vm.lookup('hashtable-set!') or { panic(err) }, [table, key, integer(41)]) or { panic(err) }.tag == .unspecified
	gc_collect()
	other_key := list([integer(1), integer(2)])
	assert vm.call(vm.lookup('hashtable-ref') or { panic(err) }, [table, other_key, integer(0)]) or { panic(err) }.as_integer() or { panic(err) } == 41
	updater := vm.eval('(lambda (x) (+ x 1))') or { panic(err) }
	vm.call(vm.lookup('hashtable-update!') or { panic(err) }, [table, other_key, updater, integer(0)]) or { panic(err) }
	assert vm.call(vm.lookup('hashtable-ref') or { panic(err) }, [table, key, integer(0)]) or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.active.len == 0
}

fn test_hashtables_and_their_callbacks_enforce_vm_ownership() {
	mut first := new()
	table := first.eval('(make-eqv-hashtable)') or { panic(err) }
	mut second := new()
	second.define('foreign', table) or { panic(err) }
	second.define('foreign-hash', first.lookup('equal-hash') or { panic(err) }) or { panic(err) }
	for source in ['(hashtable-size foreign)', '(hashtable-ref foreign 1 #f)',
		'(hashtable-clear! foreign)', '(make-hashtable foreign-hash equal?)',
		'(hashtable-update! (make-eqv-hashtable) 1 foreign-hash 0)'] {
		if _ := second.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('another VM'), '${source}: ${err}'
		}
	}
}

fn table_region_borrowed(region &arena.Arena, source string) string {
	region.push()
	defer { region.pop() }
	mut vm := new_with_options(Options{ max_steps: 0 }) or { panic(err) }
	value := vm.eval(source) or { return err.msg() }
	if table := vm.lookup('h') {
		if table.tag == .hashtable {
			assert region.owns(table.pointer())
			if table.hashtable_pointer().entries.len > 0 {
				assert region.owns(table.hashtable_pointer().entries.data)
			}
		}
	}
	return write(value) or { panic(err) }
}

fn test_owned_host_regions_release_table_graphs_callbacks_and_captured_continuations() {
	mut region := arena.new(chunk_size: 1024)
	defer { region.free() }
	for _ in 0 .. 4 {
		borrowed := table_region_borrowed(&region, '(define saved #f)
		 (define h (make-hashtable (lambda (x) 0) equal?))
		 (hashtable-set! h (list 1 2) (vector 42))
		 (hashtable-update! h (list 1 2) (lambda (x) (call/cc (lambda (k) (set! saved k) x))) #f)
		 (define copied (hashtable-copy h)) (hashtable-clear! h)
		 (hashtable-ref copied (list 1 2) #f)')
		assert !region.is_current()
		exported := borrowed.clone()
		region.reset()
		assert exported == '#(42)'
		unsafe { exported.free() }
	}
	for source in [
		'(define h (make-hashtable (lambda (x) (exit 7)) =)) (hashtable-ref h 1 #f)',
		'(define h (make-hashtable (lambda (x) (emergency-exit 7)) =)) (hashtable-ref h 1 #f)',
		'(define h (make-hashtable (lambda (x) (/ 1 0)) =)) (hashtable-ref h 1 #f)',
	] {
		borrowed := table_region_borrowed(&region, source)
		exported := borrowed.clone()
		region.reset()
		assert exported.len > 0
		unsafe { exported.free() }
	}
}
