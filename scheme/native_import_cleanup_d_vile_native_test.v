module scheme

fn test_native_calls_retain_imported_names_and_providers_after_import_cleanup() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 0 })!
	vm.eval('(define-library (native imported)
	 (export work) (import (scheme base))
	 (begin (define (work x) (+ x 1))))')!
	vm.with_native_execution(fn (mut vm VM) !Value {
		vm.eval('(import (rename (prefix (native imported) imported:) (imported:work imported-work)))')!
		callback := vm.lookup('imported-work')!
		assert vm.call(callback, [integer(40)])!.whole() == 41
		gc_collect()
		assert vm.call(callback, [integer(41)])!.whole() == 42
		scope := unsafe { &NativeScope(vm.native_execution_scope) }
		assert scope.hits >= 2
		return unspecified()
	})!
}
