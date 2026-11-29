module scheme

import arena
import os

fn test_arena_finalizers_consume_failures_and_defer_new_registrations() {
	mut region := arena.new()
	defer { region.free() }
	region.push()
	defer { region.pop() }
	mut vm := new()
	vm.eval("(define-class <owned> () (id #:init-keyword #:id))
(define seen '())
(slot-set! <owned> 'instance-finalizer
 (lambda (obj)
  (let ((id (slot-ref obj 'id)))
   (set! seen (cons id seen))
   (cond ((= id 1) (make <owned> #:id 3) (car 9))))))
(make <owned> #:id 1) (make <owned> #:id 2)") or { panic(err) }
	mut failed := false
	vm.finalize_instances() or { failed = true }
	if !failed { panic('finalizer error lost') }
	actual := vm.eval('seen') or { panic(err) }
	if write(actual)! != '(1)' { panic('later callbacks lost their order') }
	vm.finalize_instances() or { panic(err) }
	vm.finalize_instances() or { panic(err) }
	result := vm.eval('seen') or { panic(err) }
	if write(result)! != '(3 2 1)' { panic('callbacks ran twice or lost registrations') }
}

fn test_class_hooks_reject_borrowed_callbacks_and_keep_previous_procedures() {
	mut vm := new()
	class := vm.eval("(make-class '() '())") or { panic(err) }
	setter := vm.lookup('slot-set!') or { panic(err) }
	getter := vm.lookup('slot-ref') or { panic(err) }
	factory := vm.eval('(lambda (x) (lambda args x))') or { panic(err) }
	original := vm.call(factory, [integer(1)]) or { panic(err) }
	mut region := arena.new()
	region.push()
	borrowed := vm.call(factory, [integer(2)]) or { panic(err) }
	region.pop()
	for name in ['print', 'instance-finalizer'] {
		slot := symbol(name) or { panic(err) }
		vm.call(setter, [class, slot, original]) or { panic(err) }
		if _ := vm.call(setter, [class, slot, borrowed]) {
			panic('class retained borrowed ${name} procedure')
		} else {
			if !err.msg().contains('arena boundary') { panic(err) }
		}
	}
	region.free()
	for name in ['print', 'instance-finalizer'] {
		slot := symbol(name) or { panic(err) }
		retained := vm.call(getter, [class, slot]) or { panic(err) }
		if !eqv(retained, original) { panic('rejection replaced the ${name} procedure') }
	}
}

fn test_released_borrowed_arena_finalizers_do_not_retain_instances() {
	mut vm := new()
	vm.eval("(define seen 0) (define-class <temp> ())
(slot-set! <temp> 'instance-finalizer (lambda (object) (set! seen (+ 1 seen))))") or { panic(err) }
	make := vm.lookup('make') or { panic(err) }
	class := vm.lookup('<temp>') or { panic(err) }
	mut region := arena.new()
	region.push()
	vm.call(make, [class]) or { panic(err) }
	region.pop()
	region.free()
	vm.finalize_instances() or { panic(err) }
	seen := vm.lookup('seen') or { panic(err) }
	if seen.whole() != 0 { panic('finalizer ran after region was released') }
}

$if gcboehm ?&& !gcboehm_leak ? {
	fn gc_finalizer_create_instances(mut vm VM) {
		vm.eval('(do ((i 0 (+ i 1))) ((= i 12)) (make <item>))') or { panic(err) }
	}
	fn C.GC_invoke_finalizers() int
}

fn test_collector_enqueues_instances_and_outer_evaluation_runs_scheme() {
	$if gcboehm ?&& !gcboehm_leak ? {
		mut vm := new()
		vm.eval("(define seen 0) (define-class <item> ())
(slot-set! <item> 'instance-finalizer (lambda (object) (set! seen (+ 1 seen))))") or { panic(err) }
		path := os.join_path(os.temp_dir(), 'vile-finalizer-${os.getpid()}.scm')
		os.write_file(path, 'seen')!
		defer { os.rm(path) or {} }
		environment := vm.interaction_environment()!
		name := symbol('seen')!
		for i, entry in ['eval', 'eval_file', 'eval_file_in', 'eval_value'] {
			worker := spawn gc_finalizer_create_instances(mut vm)
			worker.wait()
			for _ in 0 .. 12 {
				gc_collect()
				C.GC_invoke_finalizers()
			}
			before := vm.lookup('seen')!
			if before.whole() != 12 * i { panic('collector thread ran Scheme') }
			after := match entry {
				'eval' { vm.eval('seen')! }
				'eval_file' { vm.eval_file(path)! }
				'eval_file_in' { vm.eval_file_in(path, environment)! }
				else { vm.eval_value(name, environment)! }
			}
			if after.whole() != 12 * (i + 1) { panic('${entry} left finalizers pending') }
		}
	}
}
