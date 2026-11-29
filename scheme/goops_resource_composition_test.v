module scheme

import arena
import os
import time

// Explicit checks are required here: this compiler omits assert statements
// under -prod, including any evaluations inside their conditions.
fn goops_resource_require(condition bool, message string) {
	if !condition { panic(message) }
}

fn goops_resource_directory() string {
	directory := os.join_path(os.vtmp_dir(), 'vile-goops-quota-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(directory) or { panic(err) }
	return directory
}

// Inspect the request in its allocation scope; callers never retain an IError
// borrowed from a child arena after that arena has been released.
fn goops_resource_request(err IError, used u64, limit u64) {
	goops_resource_require(is_control_transfer(err), 'GOOPS resource composition check at original line 16')
	if err is ResourceLimitRequest {
		goops_resource_require(err.kind == .open_files, 'GOOPS resource composition check at original line 18')
		goops_resource_require(err.used == used, 'GOOPS resource composition check at original line 19')
		goops_resource_require(err.limit == limit, 'GOOPS resource composition check at original line 20')
		goops_resource_require(err.requested == 1, 'GOOPS resource composition check at original line 21')
	} else {
		goops_resource_require(false, err.msg())
	}
}

fn goops_resource_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic(err) }) or { panic(err) }
}

fn goops_resource_setup_paths(mut vm VM, directory string) {
	vm.define('quota_path', string_value(os.join_path(directory, 'managed'))) or { panic(err) }
	vm.define('quota_denied', string_value(os.join_path(directory, 'denied'))) or { panic(err) }
	vm.eval('(define quota_before #f) (define quota_after #f) (define quota_held #f)') or { panic(err) }
}

fn goops_resource_managed_call(mut vm VM, alternate bool) !Value {
	if alternate {
		return vm.eval_alt('dynamic-wind(fn(){quota_before=#t},
 fn(){with-output-to-file(quota_path,fn(){quota_held=current-output-port()
 display("saved")
 quota_work()})},fn(){quota_after=#t})')
	}
	return vm.eval('(dynamic-wind (lambda () (set! quota_before #t))
 (lambda () (with-output-to-file quota_path
   (lambda () (set! quota_held (current-output-port)) (display "saved") (quota_work))))
 (lambda () (set! quota_after #t)))')
}

fn goops_resource_cleaned(mut vm VM, directory string) {
	goops_resource_require(vm.lookup('quota_before') or { panic(err) }.is_true(), 'GOOPS resource composition check at original line 51')
	goops_resource_require(!vm.lookup('quota_after') or { panic(err) }.is_true(), 'GOOPS resource composition check at original line 52')
	goops_resource_require(vm.lookup('quota_held') or { panic(err) }.output_pointer().closed, 'GOOPS resource composition check at original line 53')
	goops_resource_require(vm.active.len == 0, 'GOOPS resource composition check at original line 54')
	goops_resource_require(vm.owner.file_budget.used.load() == 0, 'GOOPS resource composition check at original line 55')
	goops_resource_require(os.read_file(os.join_path(directory, 'managed')) or { panic(err) } == 'saved', 'GOOPS resource composition check at original line 56')
	goops_resource_require(!os.exists(os.join_path(directory, 'denied')), 'GOOPS resource composition check at original line 57')
	available := vm.open_input_file(os.join_path(directory, 'managed')) or { panic(err) }
	vm.close_port(available) or { panic(err) }
}

fn test_goops_resource_zero_quota_bootstrap_preserves_caller_options_and_owner() {
	directory := goops_resource_directory()
	defer { os.rmdir_all(directory) or {} }
	mut vm := new_with_options(Options{
		max_steps:      0
		max_frames:     128
		max_expansions: 128
		max_open_files: 0
		arguments:      ['goops-quota']
		environment:    {
			'GOOPS_QUOTA': 'preserved'
		}
	}) or { panic(err) }
	owner := vm.owner
	budget := owner.file_budget
	goops_resource_require(!isnil(budget), 'GOOPS resource composition check at original line 77')
	goops_resource_require(vm.options.max_steps == 0, 'GOOPS resource composition check at original line 78')
	goops_resource_require(vm.options.max_frames == 128, 'GOOPS resource composition check at original line 79')
	goops_resource_require(vm.options.max_expansions == 128, 'GOOPS resource composition check at original line 80')
	goops_resource_require((vm.options.max_open_files or { -1 }) == 0, 'GOOPS resource composition check at original line 81')
	goops_resource_require(goops_resource_text(mut vm, '(define-class quota_box () (x #:init-value 42))
 (list (generic? initialize) (slot-ref (make quota_box) (quote x))
       (command-line) (get-environment-variable "GOOPS_QUOTA"))') ==
		'(#t 42 ("goops-quota") "preserved")', 'GOOPS resource composition check at original line 82')
	goops_resource_require(vm.eval_alt('slot-ref(make(quota_box),quote(x))') or { panic(err) }.whole() == 42, 'GOOPS resource composition check at original line 86')
	path := os.join_path(directory, 'forbidden')
	if _ := vm.open_output_file(path) {
		goops_resource_require(false, 'GOOPS resource composition check at original line 89')
	} else {
		goops_resource_request(err, 0, 0)
	}
	goops_resource_require(!os.exists(path), 'GOOPS resource composition check at original line 93')
	goops_resource_require(voidptr(vm.owner) == voidptr(owner), 'GOOPS resource composition check at original line 94')
	goops_resource_require(voidptr(vm.owner.file_budget) == voidptr(budget), 'GOOPS resource composition check at original line 95')
	goops_resource_require(budget.used.load() == 0, 'GOOPS resource composition check at original line 96')
	goops_resource_require(goops_resource_text(mut vm, '(slot-ref (make quota_box) (quote x))') == '42', 'GOOPS resource composition check at original line 97')
}

fn test_goops_resource_applicability_fault_preserves_type_cleanup_and_both_frontends() {
	for alternate in [false, true] {
		directory := goops_resource_directory()
		defer { os.rmdir_all(directory) or {} }
		mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
		goops_resource_setup_paths(mut vm, directory)
		vm.eval('(define-class quota_generic (<generic>))
 (define quota_fail #t) (define quota_hook_entered #f)
 (define-method (compute-applicable-methods (g quota_generic) args)
   (set! quota_hook_entered #t)
   (if quota_fail (open-output-file quota_denied)) (next-method))
 (define quota_g (make quota_generic))
 (add-method! quota_g (method ((x <integer>)) (+ x 1)))
 (define (quota_work) (quota_g 41))') or { panic(err) }
		if _ := goops_resource_managed_call(mut vm, alternate) {
			goops_resource_require(false, 'GOOPS resource composition check at original line 115')
		} else {
			goops_resource_request(err, 1, 1)
		}
		goops_resource_require(vm.lookup('quota_hook_entered') or { panic(err) }.is_true(), 'GOOPS resource composition check at original line 119')
		goops_resource_cleaned(mut vm, directory)
		goops_resource_require(goops_resource_text(mut vm, '(set! quota_fail #f)
 (list (quota_g 41) (quota_g 42) quota_after)') == '(42 43 #f)', 'GOOPS resource composition check at original line 121')
		goops_resource_require(vm.eval_alt('quota_g(41)') or { panic(err) }.whole() == 42, 'GOOPS resource composition check at original line 123')
	}
}

fn test_goops_resource_migration_fault_preserves_pre_and_post_commit_contract() {
	for after_commit in [false, true] {
		directory := goops_resource_directory()
		defer { os.rmdir_all(directory) or {} }
		mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
		goops_resource_setup_paths(mut vm, directory)
		vm.eval('(define quota_fail #t)
 (define quota_class (make-class (quote ()) (quote ((x #:init-value 1)))
   #:metaclass <redefinable-class>))
 (define quota_object (make quota_class))
 (define (quota_work) (slot-ref quota_object (quote added)))') or { panic(err) }
		if after_commit {
			vm.eval('(define-method (update-instance-for-different-class (old <object>) (new <object>))
   (if quota_fail (open-output-file quota_denied)) new)
 (class-redefinition quota_class (make-class (quote ())
   (quote ((x #:init-value 9) (added #:init-value 42))) #:metaclass <redefinable-class>))') or { panic(err) }
		} else {
			vm.eval('(class-redefinition quota_class (make-class (quote ())
   (list (quote (x #:init-value 9))
     (list (quote added) #:init-thunk
       (lambda () (if quota_fail (open-output-file quota_denied)) 42)))
   #:metaclass <redefinable-class>))') or { panic(err) }
		}
		if _ := goops_resource_managed_call(mut vm, false) {
			goops_resource_require(false, 'GOOPS resource composition check at original line 151')
		} else {
			goops_resource_request(err, 1, 1)
		}
		goops_resource_cleaned(mut vm, directory)
		object := vm.lookup('quota_object') or { panic(err) }.goops_instance_pointer()
		goops_resource_require(!object.migrating, 'GOOPS resource composition check at original line 157')
		goops_resource_require(isnil(object.class.live_class), 'GOOPS resource composition check at original line 158')
		goops_resource_require((object.layout_version == object.class.version) == after_commit, 'GOOPS resource composition check at original line 159')
		if after_commit {
			// Failure after commit keeps the new layout. Reading it must not rerun
			// the failing update callback or pretend the whole operation rolled back.
			goops_resource_require(goops_resource_text(mut vm, '(list (slot-ref quota_object (quote x))
   (slot-ref quota_object (quote added)))') == '(1 42)', 'GOOPS resource composition check at original line 163')
		} else {
			goops_resource_require(goops_resource_text(mut vm, '(set! quota_fail #f)
 (list (slot-ref quota_object (quote x)) (slot-ref quota_object (quote added)))') == '(1 42)', 'GOOPS resource composition check at original line 166')
		}
		goops_resource_require(!object.migrating, 'GOOPS resource composition check at original line 169')
		goops_resource_require(object.layout_version == object.class.version, 'GOOPS resource composition check at original line 170')
	}
}

fn test_goops_resource_source_reads_and_library_probes_keep_typed_quota() {
	directory := goops_resource_directory()
	defer { os.rmdir_all(directory) or {} }
	for alternate in [false, true] {
		extension := if alternate { 'vile' } else { 'scm' }
		root := os.join_path(directory, extension)
		os.mkdir_all(os.join_path(root, 'quota')) or { panic(err) }
		os.write_file(os.join_path(root, 'defs.scm'), '(define-class source_box () (x #:init-value 42))
 (define answer (slot-ref (make source_box) (quote x)))') or { panic(err) }
		entry := os.join_path(root, 'entry.${extension}')
		os.write_file(entry, if alternate {
			'include("defs.scm")\nanswer'
		} else {
			'(include "defs.scm") answer'
		}) or { panic(err) }
		library := os.join_path(root, 'quota', 'combined.scm')
		os.write_file(library, '(define-library (quota combined)
 (export observed) (import (scheme base) (vile goops))
 (begin (define-class library_box () (x #:init-value 42))
   (define (observed) (slot-ref (make library_box) (quote x)))))') or { panic(err) }
		mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
		vm.add_library_path(root) or { panic(err) }
		held := vm.open_input_file(entry) or { panic(err) }
		if _ := vm.eval_file(entry) {
			goops_resource_require(false, 'GOOPS resource composition check at original line 198')
		} else {
			goops_resource_request(err, 1, 1)
		}
		probe := if alternate {
			'cond-expand(((library,(quota,combined)),42),(else,17))'
		} else {
			'(cond-expand ((library (quota combined)) 42) (else 17))'
		}
		if alternate {
			if _ := vm.eval_alt(probe) {
				goops_resource_require(false, 'GOOPS resource composition check at original line 209')
			} else {
				goops_resource_request(err, 1, 1)
			}
		} else {
			if _ := vm.eval(probe) {
				goops_resource_require(false, 'GOOPS resource composition check at original line 215')
			} else {
				goops_resource_request(err, 1, 1)
			}
		}
		vm.close_port(held) or { panic(err) }
		// The entry and its include are read sequentially before GOOPS execution.
		goops_resource_require(vm.eval_file(entry) or { panic(err) }.whole() == 42, 'GOOPS resource composition check at original line 222')
		goops_resource_require(vm.owner.file_budget.used.load() == 0, 'GOOPS resource composition check at original line 223')
		value := if alternate {
			vm.eval_alt(probe) or { panic(err) }
		} else {
			vm.eval(probe) or { panic(err) }
		}
		goops_resource_require(value.whole() == 42, 'GOOPS resource composition check at original line 229')
		loaded := if alternate {
			vm.eval_alt('import((quota,combined))\nobserved()') or { panic(err) }
		} else {
			vm.eval('(import (quota combined)) (observed)') or { panic(err) }
		}
		goops_resource_require(loaded.whole() == 42, 'GOOPS resource composition check at original line 235')
		goops_resource_require(vm.owner.file_budget.used.load() == 0, 'GOOPS resource composition check at original line 236')
	}
}

fn goops_resource_native_reentry(mut vm VM, _args []Value) !Value {
	return vm.eval('(quota_g 41)')
}

fn goops_resource_native_open(mut vm VM, _args []Value) !Value {
	return vm.eval('(open-output-file quota_denied)')
}

fn test_goops_resource_borrowed_ancestor_fault_keeps_retained_handles_and_vm_alive() {
	directory := goops_resource_directory()
	defer { os.rmdir_all(directory) or {} }
	mut owner := arena.new()
	owner.push()
	mut vm := new_with_options(Options{ max_open_files: 1 }) or { panic(err) }
	goops_resource_setup_paths(mut vm, directory)
	vm.register('quota_reentry', goops_resource_native_reentry) or { panic(err) }
	vm.register('quota_open', goops_resource_native_open) or { panic(err) }
	vm.eval('(define-class quota_generic (<generic>)) (define quota_fail #t)
 (define-method (compute-applicable-methods (g quota_generic) args)
   (if quota_fail (quota_open)) (next-method))
 (define quota_g (make quota_generic))
 (add-method! quota_g (method ((x <integer>)) (+ x 1)))
 (define-class retained_box () (x #:init-value 42 #:accessor retained_x))
 (define retained_object (make retained_box))
 (define retained_definition (class-slot-definition retained_box (quote x)))') or { panic(err) }
	reentry := vm.lookup('quota_reentry') or { panic(err) }
	accessor := vm.lookup('retained_x') or { panic(err) }
	object := vm.lookup('retained_object') or { panic(err) }
	definition := vm.lookup('retained_definition') or { panic(err) }
	budget := vm.owner.file_budget
	held := vm.open_output_file(os.join_path(directory, 'held')) or { panic(err) }
	for _ in 0 .. 2 {
		mut child := arena.new(chunk_size: 1024)
		child.push()
		if _ := vm.call(reentry, []Value{}) {
			goops_resource_require(false, 'GOOPS resource composition check at original line 275')
		} else {
			goops_resource_request(err, 1, 1)
		}
		goops_resource_require(child.is_current(), 'GOOPS resource composition check at original line 279')
		goops_resource_require(vm.active.len == 0, 'GOOPS resource composition check at original line 280')
		goops_resource_require(budget.used.load() == 1, 'GOOPS resource composition check at original line 281')
		child.pop()
		child.free()
		goops_resource_require(owner.is_current(), 'GOOPS resource composition check at original line 284')
	}
	vm.close_port(held) or { panic(err) }
	goops_resource_require(budget.used.load() == 0, 'GOOPS resource composition check at original line 287')
	vm.eval('(set! quota_fail #f)') or { panic(err) }
	goops_resource_require(vm.call(vm.lookup('quota_g') or { panic(err) }, [integer(41)]) or { panic(err) }.whole() == 42, 'GOOPS resource composition check at original line 289')
	goops_resource_require(vm.call(accessor, [object]) or { panic(err) }.whole() == 42, 'GOOPS resource composition check at original line 290')
	name := vm.lookup('slot-definition-name') or { panic(err) }
	goops_resource_require(vm.call(name, [definition]) or { panic(err) }.text() == 'x', 'GOOPS resource composition check at original line 292')
	goops_resource_require(!os.exists(os.join_path(directory, 'denied')), 'GOOPS resource composition check at original line 293')
	goops_resource_require(vm.active.len == 0, 'GOOPS resource composition check at original line 294')
	owner.pop()
	owner.free()
}
