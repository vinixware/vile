module scheme

import os
import time

fn record_control_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn test_continuations_after_record_definitions_share_field_locations_and_type_identity() {
	mut vm := new()
	first := record_control_eval(mut vm, '(define-record-type cell (make-cell x) cell? (x cell-value set-cell-value!))
	 (define c (make-cell 0)) (define saved #f)
	 (call/cc (lambda (k) (set! saved k) 0))
	 (set-cell-value! c (+ 1 (cell-value c))) c')
	type_value := first.record_type() or { panic(err) }
	for i in 2 .. 6 {
		gc_collect()
		result := vm.call(vm.lookup('saved') or { panic(err) }, [integer(0)]) or { panic(err) }
		assert eqv(first, result)
		assert eqv(type_value, result.record_type() or { panic(err) })
		assert record_control_eval(mut vm, '(cell-value c)').whole() == i
	}
}

fn test_continuations_before_record_definitions_create_distinct_types_on_reentry() {
	mut vm := new()
	first := record_control_eval(mut vm, '(define saved #f)
	 (let ((initial (call/cc (lambda (k) (set! saved k) 1))))
	  (define-record-type cell (make-cell x) cell? (x cell-value))
	  (list cell (make-cell initial) cell? cell-value))').list_items() or { panic(err) }
	gc_collect()
	second := vm.call(vm.lookup('saved') or { panic(err) }, [integer(2)]) or { panic(err) }.list_items() or { panic(err) }
	assert !eqv(first[0], second[0])
	assert vm.call(first[2], [first[1]]) or { panic(err) }.is_true()
	assert !(vm.call(first[2], [second[1]]) or { panic(err) }).is_true()
	assert vm.call(second[2], [second[1]]) or { panic(err) }.is_true()
	assert vm.call(first[3], [first[1]]) or { panic(err) }.whole() == 1
	assert vm.call(second[3], [second[1]]) or { panic(err) }.whole() == 2
}

fn test_record_fields_keep_distinct_captured_closures_live_through_gc() {
	mut vm := new()
	record_control_eval(mut vm, '(define-record-type box (make-box x) box? (x box-value))
	 (define boxes
	  (let loop ((i 0) (result (list)))
	   (if (= i 1000) result
	    (loop (+ i 1) (cons (make-box (lambda () i)) result)))))')
	gc_collect()
	assert record_control_eval(mut vm, '((box-value (list-ref boxes 0)))').whole() == 999
	assert record_control_eval(mut vm, '((box-value (list-ref boxes 500)))').whole() == 499
	assert record_control_eval(mut vm, '((box-value (list-ref boxes 999)))').whole() == 0
}

fn test_record_accessors_mutators_and_predicates_run_in_bounded_tail_space() {
	mut vm := new_with_options(Options{ max_frames: 4, max_steps: 0 }) or { panic(err) }
	assert record_control_eval(mut vm, '(define-record-type counter (make-counter x) counter? (x counter-value set-counter-value!))
	 (define c (make-counter 0))
	 (define (loop n) (if (= n 0) (counter-value c)
	  (begin (set-counter-value! c (+ 1 (counter-value c))) (loop (- n 1)))))
	 (loop 100000)').whole() == 100000
	mut limited := new_with_options(Options{ max_steps: 150 }) or { panic(err) }
	record_control_eval(mut limited, '(define-record-type cell (make-cell x) cell? (x cell-value set-cell-value!)) (define c (make-cell 0))')
	if _ := limited.eval('(let loop () (set-cell-value! c (+ 1 (cell-value c))) (loop))') {
		assert false
	} else {
		assert err.msg().contains('step limit'), err.msg()
	}
	assert record_control_eval(mut limited, '(+ 20 22)').whole() == 42
}

fn test_record_metadata_supports_many_fields_and_arbitrary_constructor_order() {
	mut vm := new()
	count := 300
	mut constructor := []string{cap: count}
	mut clauses := []string{cap: count}
	for i := count - 1; i >= 0; i-- { constructor << 'f${i}' }
	for i in 0 .. count { clauses << '(f${i} field-${i} set-field-${i}!)' }
	record_control_eval(mut vm, '(define-record-type large (make-large ${constructor.join(' ')}) large? ${clauses.join(' ')})')
	args := []Value{len: count, init: integer(index)}
	value := vm.call(vm.lookup('make-large') or { panic(err) }, args) or { panic(err) }
	vm.define('value', value) or { panic(err) }
	assert record_control_eval(mut vm, '(field-299 value)').whole() == 0
	assert record_control_eval(mut vm, '(field-0 value)').whole() == 299
	assert record_control_eval(mut vm, '(set-field-299! value 42) (field-299 value)').whole() == 42
	assert value.record_type() or { panic(err) }.record_field_names() or { panic(err) }.len == count
}

fn test_record_procedures_preserve_vm_ownership_and_plain_records_are_shareable() {
	mut left := new()
	mut right := new()
	value := record_control_eval(mut left, '(define-record-type cell (make-cell x) cell? (x cell-value set-cell-value!)) (make-cell 42)')
	right.define('foreign', value) or { panic(err) }
	record_control_eval(mut right, '(define-record-type cell (make-cell x) cell? (x cell-value set-cell-value!))')
	assert !record_control_eval(mut right, '(cell? foreign)').is_true()
	for name in ['make-cell', 'cell?', 'cell-value', 'set-cell-value!'] {
		right.define('procedure', left.lookup(name) or { panic(err) }) or { panic(err) }
		if _ := right.call(left.lookup(name) or { panic(err) }, []) {
			assert false
		} else {
			assert err.msg().contains('another VM')
		}
		if _ := right.eval('(procedure foreign)') {
			assert false
		} else {
			assert err.msg().contains('another VM')
		}
	}
	assert value.record_type() or { panic(err) }.record_type_name() or { panic(err) } == 'cell'
	left.define('value', value) or { panic(err) }
	left.register('host-update', fn (mut vm VM, args []Value) !Value {
		vm.call(vm.lookup('set-cell-value!')!, [args[0], integer(43)])!
		gc_collect()
		return vm.eval('(cell-value value)')
	}) or { panic(err) }
	assert record_control_eval(mut left, '(host-update value)').whole() == 43
}

fn test_record_definitions_work_in_vile_files_and_keep_caller_source_diagnostics() {
	root := os.join_path(os.temp_dir(), 'vile-records-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'point.vile')
	os.write_file(path, 'define-record-type(point,make-point(x,y),point?,x(point-x,set-point-x!),y(point-y))\np:=make-point(20,22)\npoint-x(p)+point-y(p)') or { panic(err) }
	mut vm := new()
	assert vm.eval_file(path) or { panic(err) }.whole() == 42
	assert vm.eval_alt('set-point-x!(p,21)\npoint-x(p)+point-y(p)') or { panic(err) }.whole() == 43
	caller := os.join_path(root, 'caller.scm')
	os.write_file(caller, '(define x 0)\n(point-x 42)') or { panic(err) }
	if _ := vm.eval_file(caller) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.source_path == caller
		}
	}
	if _ := vm.eval_alt('x:=1\npoint-x(42)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2
		}
	}
}
