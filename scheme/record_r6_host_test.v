module scheme

import arena
import reader

fn record_host_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_r6_host_callbacks_reenter_same_machine_with_parameters_and_protocol_order() {
	mut vm := new()
	vm.register('host-protocol', fn (mut vm VM, args []Value) !Value {
		assert vm.eval('(parameter)')!.whole() == 42
		gc_collect()
		return vm.call(vm.lookup('inner-protocol')!, args)
	}) or { panic(err) }
	assert record_host_text(mut vm, '(define parameter (make-parameter 0))
  (define inner-protocol (lambda(p)(lambda(x)(p (+ x 1)))))
  (define rtd (make-record-type-descriptor (quote host) #f #f #f #f (quote #((mutable x)))))
  (define cd (make-record-constructor-descriptor rtd #f host-protocol))
  (define ctor (parameterize ((parameter 42)) (record-constructor cd)))
  ((record-accessor rtd 0) (ctor 41))') == '42'
	assert vm.active.len == 0
}

fn test_r6_portable_rtd_and_records_but_owned_cds_and_callbacks() {
	mut first := new()
	first.eval('(define-record-type t (fields (mutable x))) (define r (make-t 42))') or { panic(err) }
	rtd := first.lookup('t') or { panic(err) }
	record := first.lookup('r') or { panic(err) }
	cd := first.eval('(record-constructor-descriptor t)') or { panic(err) }
	mut second := new()
	second.define('t', rtd) or { panic(err) }
	second.define('r', record) or { panic(err) }
	second.define('foreign-cd', cd) or { panic(err) }
	second.define('foreign-protocol', first.eval('(lambda(p)p)') or { panic(err) }) or { panic(err) }
	assert record_host_text(mut second, '(define getter (record-accessor t 0))
  ((record-mutator t 0) r 43)
  (define local (record-constructor (make-record-constructor-descriptor t #f #f)))
  (list (getter r) ((record-predicate t) r) (getter (local 44)))') == '(43 #t 44)'
	for source in ['(record-constructor foreign-cd)',
		'(make-record-constructor-descriptor t #f foreign-protocol)',
		'(make-record-constructor-descriptor t foreign-cd #f)'] {
		if _ := second.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains('another VM'), err.msg()
		}
	}
	assert first.eval('(t-x r)') or { panic(err) }.whole() == 43
}

fn record_owned_region(region &arena.Arena) string {
	region.push()
	defer { region.pop() }
	mut vm := new()
	result := vm.eval('(define saved #f)
  (define-record-type base (fields (mutable x))
   (protocol (lambda(p)(lambda(x)(call/cc(lambda(k)(set! saved k)(p x)))))))
  (define-record-type child (parent base) (fields (mutable y))
   (protocol (lambda(n)(lambda(x y)((n x)y)))))
  (define r (make-child 20 22)) (child-y-set! r 23)
  (list (base-x r) (child-y r) (record-type-name (record-type-descriptor child)))') or { panic(err) }
	record := vm.lookup('r') or { panic(err) }
	assert region.owns(record.pointer())
	assert region.owns(record.record_pointer().fields)
	assert region.owns(record.record_pointer().record_type)
	gc_collect()
	return write(result) or { panic(err) }
}

fn test_r6_owned_regions_release_protocol_segments_and_source_names() {
	mut region := arena.new(chunk_size: 1024 * 1024)
	defer { region.free() }
	mut capacity := 0
	for index in 0 .. 4 {
		borrowed := record_owned_region(&region)
		owned := borrowed.clone()
		assert !region.is_current()
		if index > 0 {
			assert region.capacity() == capacity
		}
		capacity = region.capacity()
		region.reset()
		assert owned == '(20 23 child)'
		unsafe { owned.free() }
	}
}

fn test_r6_access_mutation_predicate_and_cached_inspection_allocate_no_temporaries() {
	mut vm := new()
	vm.eval('(define-record-type base (fields (mutable x)))
  (define-record-type child (parent base) (fields y)) (define r (make-child 20 22))') or { panic(err) }
	record := vm.lookup('r') or { panic(err) }
	getter := vm.lookup('base-x') or { panic(err) }.procedure_pointer()
	setter := vm.lookup('base-x-set!') or { panic(err) }.procedure_pointer()
	predicate := vm.lookup('base?') or { panic(err) }.procedure_pointer()
	rtd := vm.lookup('child') or { panic(err) }
	args := [record]
	update := [record, integer(42)]
	descriptor := [rtd]
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	before := region.used()
	for _ in 0 .. 1001 {
		record_call(setter, update) or { panic(err) }
		assert record_call(getter, args) or { panic(err) }.whole() == 42
		assert record_call(predicate, args) or { panic(err) }.is_true()
		assert record_inspection(descriptor, 6) or { panic(err) }.tag == .vector
	}
	assert region.used() == before
	assert sizeof(Value) == 16
	assert sizeof(Record) == 16
}

fn test_record_candidate_source_metadata_is_unallocated_for_ordinary_and_r7_forms() {
	mut code := &Code{ doc: reader.read_all('(ordinary x y) (DEFINE-RECORD-TYPE p (make-p x) p? (x get-x)) (quote (nongenerative))') or { panic(err) } }
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	before := region.used()
	for _ in 0 .. 1001 {
		for id in code.doc.forms {
			assert code.record_source_uid(id) or { panic(err) }.tag == .unspecified
		}
	}
	assert region.used() == before
	assert isnil(code.record_uids)
	assert code.names.len == 0
}

fn test_r6_flat_constructor_uses_only_its_scanned_inline_record_allocation() {
	mut vm := new()
	rtd := vm.eval('(define-record-type t(fields x y)) (record-type-descriptor t)') or { panic(err) }.record_type_pointer()
	fields := [integer(20), integer(22)]
	empty := []Value{}
	mut region := arena.new(chunk_size: 1024 * 1024)
	defer { region.free() }
	region.push()
	defer { region.pop() }
	before := region.used()
	for _ in 0 .. 1001 {
		value := new_r6_record(rtd, fields, unsafe { nil }, empty, unsafe { nil }) or { panic(err) }
		assert unsafe { value.record_pointer().fields[1].whole() } == 22
	}
	assert region.used() - before == 1001 * (record_field_offset() + fields.len * int(sizeof(Value)))
}
