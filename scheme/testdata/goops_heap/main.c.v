module main

import scheme

#flag @DIR/hooks.c
#include "@DIR/hooks.h"

fn C.goops_heap_arm()
fn C.goops_heap_disarm()
fn C.goops_heap_allocations() u64
fn C.goops_heap_releases() u64
fn C.goops_heap_bytes() u64

fn main() {
	mut vm := scheme.new_with_options(scheme.Options{ max_steps: 0, max_frames: 0 }) or { panic(err) }
	vm.register('heap-arm', fn (mut _vm scheme.VM, _args []scheme.Value) !scheme.Value {
		C.goops_heap_arm()
		return scheme.integer(0)
	}) or { panic(err) }
	vm.register('heap-disarm', fn (mut _vm scheme.VM, args []scheme.Value) !scheme.Value {
		C.goops_heap_disarm()
		return args[0]
	}) or { panic(err) }
	vm.eval('(define-method (ordinary (x <integer>)) x)
 (define-method (parent (x <number>)) x)
 (define middle (make-extended-generic parent))
 (define extended (make-extended-generic middle))
 (define-method (extended (x <integer>)) (+ x 1))
 (define (plain-loop n acc) (if (= n 0) acc (plain-loop (- n 1) (+ acc (ordinary 1)))))
 (define (extended-loop n acc) (if (= n 0) acc (extended-loop (- n 1) (+ acc (extended 1)))))
 (define (upward-loop n acc) (if (= n 0) acc (upward-loop (- n 1) (+ acc (parent 1)))))
 (define (upward-gate n) (upward-loop 100 0) (heap-arm) (heap-disarm (upward-loop n 0)))
 (define (plain-gate n) (plain-loop 100 0) (heap-arm) (heap-disarm (plain-loop n 0)))
 (define (extended-gate n) (extended-loop 100 0) (heap-arm) (heap-disarm (extended-loop n 0)))
 (define-class <tracked> (<generic>)) (define hook-calls 0)
 (define-method (compute-applicable-methods (g <tracked>) args)
  (set! hook-calls (+ hook-calls 1)) (next-method))
 (define hooked (make <tracked>))
 (add-method! hooked (method ((x <integer>)) (+ x 1)))
 (define (hook-loop n acc) (if (= n 0) acc (hook-loop (- n 1) (+ acc (hooked 1)))))
 (define (hook-gate n) (hook-loop 100 0) (heap-arm) (heap-disarm (hook-loop n 0)))') or { panic(err) }
	for name in ['plain-gate', 'extended-gate', 'upward-gate', 'hook-gate'] {
		procedure := vm.lookup(name) or { panic(err) }
		for count in [10000, 20000] {
			value := vm.call(procedure, [scheme.integer(count)]) or {
				C.goops_heap_disarm()
				panic(err)
			}
			allocations := C.goops_heap_allocations()
			releases := C.goops_heap_releases()
			bytes := C.goops_heap_bytes()
			actual := value.as_integer() or { panic(err) }
			expected := if name == 'plain-gate' { count } else { count * 2 }
			if actual != expected || allocations != 0 || releases != 0 || bytes != 0 {
				panic('${name} ${count}: result ${actual}, ${allocations} allocations, ${releases} frees, ${bytes} bytes')
			}
			if name == 'hook-gate' {
				calls := (vm.lookup('hook-calls') or { panic(err) }).as_integer() or { panic(err) }
				if calls != 1 { panic('warm dispatch invoked applicability ${calls} times') }
			}
			println('${name} ${count}: zero heap allocations/frees')
		}
	}
}
