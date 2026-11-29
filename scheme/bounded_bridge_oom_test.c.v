module scheme

import arena
import reader

#flag -I @VMODROOT/scheme/testdata/bounded_oom
#include "deny_large.h"

fn C.vile_bounded_set_deny(int)

fn grow_bridge_with_refused_backing(mut vm VM, mut machine Machine) ! {
	mut cold := arena.new(chunk_size: 1024)
	cold.push()
	defer {
		C.vile_bounded_set_deny(0)
		cold.pop()
		cold.free()
	}
	C.vile_bounded_set_deny(1)
	machine.apply(mut vm, 2, false)!
}

fn test_physical_bridge_growth_denial_preserves_existing_sites_and_caller() {
	$if gcboehm ? { return }
	mut instance := new_bounded(Options{ max_steps: 0, max_frames: 0 }, arena.ChunkLimits{ max_live_bytes: 256 * 1024 * 1024 })!
	defer { instance.close() or { panic(err) } }
	instance.eval('(define (saved) 42)')!
	assert instance.run(fn (mut vm VM) !Value {
		doc := reader.read_all('42')!
		caller := compile_program(&Code{ doc: doc }, doc.forms)
		parent := &Environment{ slots: [integer(41)], escaped: true }
		procedure := vm.lookup('call-with-values')!
		mut machine := Machine{
			function: caller
			env: parent
			origin: doc.forms[0]
			stack: [procedure, vm.lookup('values')!, vm.lookup('list')!]
			frames: []CallFrame{len: 750000, cap: 750001, init: CallFrame{ function: caller, env: parent }}
			bridge_sites: []BridgeSite{len: 750000, init: BridgeSite{ site: SourceSite{caller, doc.forms[0]}, depth: index }}
		}
		sites := machine.bridge_sites.data
		mut rejected := ?IError(none)
		grow_bridge_with_refused_backing(mut vm, mut machine) or { rejected = err }
		err := rejected or { return error('oversized bridge growth unexpectedly succeeded') }
		assert err is ResourceLimitRequest
		if err is ResourceLimitRequest { assert err.kind == .vm_allocation }
		assert voidptr(machine.function) == voidptr(caller)
		assert voidptr(machine.env) == voidptr(parent)
		assert machine.frames.len == 750000
		assert machine.stack.len == 3
		assert machine.bridge_sites.len == 750000
		assert machine.bridge_sites.data == sites
		assert machine.bridge_sites[0].depth == 0
		assert machine.bridge_sites[749999].depth == 749999
		assert parent.slots[0].as_integer()! == 41
		assert vm.owner.bounded_files.interrupted == none
		return vm.call(vm.lookup('saved')!, [])
	})!.as_integer()! == 42
	assert instance.eval('(saved)')!.as_integer()! == 42
}
