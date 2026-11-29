// vtest build: linux || macos
module scheme

$if gcboehm ?&& !gcboehm_leak ? {
	#flag -I @VEXEROOT/thirdparty/libgc/include
	#flag -I @VMODROOT/scheme/testdata/goops_gc_retention
	#flag @VMODROOT/scheme/testdata/goops_gc_retention/probe.o
	#include "probe.h"
	fn C.goops_gc_probe_supported() i32
	fn C.goops_gc_probe_start(i32, voidptr) i32
	fn C.goops_gc_probe_track(i32, voidptr) i32
	fn C.goops_gc_probe_collect(i32) i32
	fn C.goops_gc_probe_vm_alive(i32) i32
	fn C.goops_gc_probe_keep(voidptr)

	struct GCRetentionParents {
		values []&GoopsClass
	}
	struct GCRetentionTargets {
	mut:
		references []GCWeakReference
		registry   []&GoopsReference
		parents    []GCRetentionParents
		// Producer-only roots are cleared before returning to the collecting thread.
		strong []Value
	}
	struct GCRetentionRun {
		vm      &VM
		targets GCRetentionTargets
	}
	struct GCRetentionObservation {
		expired      int
		visible      int
		expired_mask u32
	}
	fn gc_retention_require(ok bool, message string) { if !ok { panic(message) } }
	fn gc_retention_record(mut vm VM, id i32, value Value, mut targets GCRetentionTargets) {
		gc_retention_require(C.goops_gc_probe_track(id, value.pointer()) == 0, 'target must be a GC object base')
		targets.references << unsafe { gc_weak_reference(value.pointer()) } or { panic('independent weak registration failed') }
		targets.strong << value
		if id == 0 {
			mut node := vm.goops.references
			mut found := false
			for !isnil(node) {
				if entry := node.reference.get() {
					if entry.pointer() == value.pointer() {
						targets.registry << node
						found = true
						break
					}
				}
				node = node.next
			}
			gc_retention_require(found, 'public class missing from live registry')
		}
	}
	fn gc_retention_make_classes(mut vm VM, mut targets GCRetentionTargets) int {
		constructor := vm.lookup('make-class') or { panic(err) }
		for _ in 0 .. 32 {
			value := vm.call(constructor, [nil_value(), nil_value()]) or { panic(err) }
			gc_retention_require(value.kind() == .goops_class, 'wrong public class kind')
			gc_retention_record(mut vm, 0, value, mut targets)
		}
		return 32
	}
	fn gc_retention_public_children(mut vm VM, mut targets GCRetentionTargets) int {
		vm.eval('(define retention-list-parent (make-class (quote ()) (quote ())))') or { panic(err) }
		parent := vm.lookup('retention-list-parent') or { panic(err) }
		constructor := vm.lookup('make-class') or { panic(err) }
		mut children := []Value{}
		for _ in 0 .. 32 {
			child := vm.call(constructor, [list([parent]), nil_value()]) or { panic(err) }
			gc_retention_record(mut vm, 1, child, mut targets)
			children << child
		}
		setter := vm.lookup('slot-set!') or { panic(err) }
		vm.call(setter, [parent, symbol('direct-subclasses') or { panic(err) }, list(children)]) or { panic(err) }
		getter := vm.lookup('class-direct-subclasses') or { panic(err) }
		visible := vm.call(getter, [parent]) or { panic(err) }
		gc_retention_require((proper_list_values(visible) or { panic(err) }).len == 32, 'explicit child list lost live targets')
		return 32
	}

	fn gc_retention_public_methods(mut vm VM, mut targets GCRetentionTargets) int {
		vm.eval('(define retention-method-parent (make-class (quote ()) (quote ())))
 (define retention-method-body (lambda (value) value))') or { panic(err) }
		parent := vm.lookup('retention-method-parent') or { panic(err) }
		body := vm.lookup('retention-method-body') or { panic(err) }
		constructor := vm.lookup('make') or { panic(err) }
		method_class := vm.lookup('<method>') or { panic(err) }
		mut methods := []Value{}
		for _ in 0 .. 32 {
			method := vm.call(constructor, [method_class, keyword('specializers') or { panic(err) },
				list([parent]), keyword('procedure') or { panic(err) }, body]) or { panic(err) }
			gc_retention_require(method.kind() == .goops_method, 'method constructor returned wrong kind')
			gc_retention_record(mut vm, 2, method, mut targets)
			methods << method
		}
		setter := vm.lookup('slot-set!') or { panic(err) }
		vm.call(setter, [parent, symbol('direct-methods') or { panic(err) }, list(methods)]) or { panic(err) }
		getter := vm.lookup('class-direct-methods') or { panic(err) }
		visible := vm.call(getter, [parent]) or { panic(err) }
		gc_retention_require((proper_list_values(visible) or { panic(err) }).len == 32, 'explicit method list lost live targets')
		return 32
	}

	fn gc_retention_metaclass_results(mut vm VM, mut targets GCRetentionTargets) int {
		vm.eval('(define retention-meta-parents (quote ()))
 (define (retention-new-meta-result)
  (let* ((a (make-class (list <class>) (quote ())))
         (b (make-class (list <class>) (quote ())))
         (result (ensure-metaclass-with-supers (list a b))))
   (set! retention-meta-parents (cons a (cons b retention-meta-parents)))
   (if (or (eq? result a) (eq? result b)
           (not (eq? result (ensure-metaclass-with-supers (list a b)))))
       (error "metaclass result must be distinct and cached") (list a b result))))') or { panic(err) }
		factory := vm.lookup('retention-new-meta-result') or { panic(err) }
		mut seen := []Value{}
		for _ in 0 .. 32 {
			tuple := proper_list_values(vm.call(factory, []) or { panic(err) }) or { panic(err) }
			gc_retention_require(tuple.len == 3, 'metaclass tuple changed')
			result := tuple[2]
			targets.parents << GCRetentionParents{ values: [
				tuple[0].goops_class_pointer(),
				tuple[1].goops_class_pointer(),
			] }
			gc_retention_require(result.kind() == .goops_class, 'metaclass factory returned wrong kind')
			for previous in seen {
				gc_retention_require(!eqv(previous, result), 'metaclass factory reused a previous tuple result')
			}
			gc_retention_record(mut vm, 3, result, mut targets)
			seen << result
		}
		kept := vm.eval('(length retention-meta-parents)') or { panic(err) }
		gc_retention_require((kept.as_integer() or { panic(err) }) == 64, 'metaclass parents must stay VM-rooted')
		return seen.len
	}

	fn gc_retention_reverse_children(mut vm VM, mut targets GCRetentionTargets) int {
		vm.eval('(define retention-generic-parent (make-generic))') or { panic(err) }
		parent := vm.lookup('retention-generic-parent') or { panic(err) }
		constructor := vm.lookup('make-extended-generic') or { panic(err) }
		mut children := []Value{}
		for _ in 0 .. 32 {
			child := vm.call(constructor, [list([parent])]) or { panic(err) }
			gc_retention_require(child.kind() == .procedure, 'extended generic returned wrong kind')
			gc_retention_record(mut vm, 4, child, mut targets)
			children << child
		}
		// Introspection only: never dispatch through parent or children.
		visible := vm.eval('(length (slot-ref retention-generic-parent (quote extended-by)))') or { panic(err) }
		gc_retention_require((visible.as_integer() or { panic(err) }) == children.len, 'reverse links lost live children')
		return 32
	}

	fn gc_retention_warm_cache(mut vm VM, mut targets GCRetentionTargets) int {
		vm.eval('(define retention-warm-type (make-class (list <generic>) (quote ())))
 (define retention-warm-generic (make retention-warm-type))
 (add-method! retention-warm-generic
  (make <method> #:specializers (list <top>) #:procedure (lambda (value) 17)))') or { panic(err) }
		constructor := vm.lookup('make-class') or { panic(err) }
		make := vm.lookup('make') or { panic(err) }
		generic := vm.lookup('retention-warm-generic') or { panic(err) }
		mut classes := []Value{}
		for _ in 0 .. 32 {
			class := vm.call(constructor, [nil_value(), nil_value()]) or { panic(err) }
			gc_retention_record(mut vm, 5, class, mut targets)
			classes << class
			object := vm.call(make, [class]) or { panic(err) }
			value := vm.call(generic, [object]) or { panic(err) }
			gc_retention_require((value.as_integer() or { panic(err) }) == 17, 'warm dispatch changed behavior')
		}
		return 32
	}
	fn gc_retention_produce(id int) GCRetentionRun {
		gc_retention_require(v_arena_current() == unsafe { nil }, 'test requires ordinary heap values')
		mut vm := new()
		gc_retention_require(C.goops_gc_probe_start(i32(id), vm) == 0, 'cannot retain observation VM')
		mut targets := GCRetentionTargets{}
		count := match id {
			0 { gc_retention_make_classes(mut vm, mut targets) }
			1 { gc_retention_public_children(mut vm, mut targets) }
			2 { gc_retention_public_methods(mut vm, mut targets) }
			3 { gc_retention_metaclass_results(mut vm, mut targets) }
			4 { gc_retention_reverse_children(mut vm, mut targets) }
			5 { gc_retention_warm_cache(mut vm, mut targets) }
			else { panic('unknown retention case') }
		}
		gc_retention_require(count == 32 && targets.references.len == 32 && targets.strong.len == 32, 'producer count changed')
		for i in 0 .. 32 {
			gc_retention_require(targets.references[i].get() == targets.strong[i].pointer(), 'independent handle lost a producer-held target')
		}
		C.goops_gc_probe_keep(targets.strong.data)
		// Preserve only weak handles, weak registry-node addresses and strong parent
		// tuples. The collector never receives target Values or target addresses.
		return GCRetentionRun{
			vm:      vm
			targets: GCRetentionTargets{
				references: targets.references
				registry:   targets.registry
				parents:    targets.parents
			}
		}
	}
	fn gc_retention_observe(mut vm VM, id int, targets GCRetentionTargets) GCRetentionObservation {
		mut live := []voidptr{len: 32, init: unsafe { nil }}
		mut expired := 0
		mut expired_mask := u32(0)
		for i in 0 .. 32 {
			live[i] = targets.references[i].get()
			if isnil(live[i]) {
				expired++
				expired_mask |= u32(1) << u32(i)
			}
		}
		if id == 0 {
			gc_retention_require(targets.registry.len == 32, 'registry observation count changed')
			for i in 0 .. 32 {
				entry := targets.registry[i].reference.get()
				if isnil(live[i]) {
					if _ := entry { panic('expired target remains a valid registry entry') }
				} else {
					value := entry or { panic('live target missing from registry') }
					gc_retention_require(value.pointer() == live[i], 'registry resolved a different target')
				}
			}
		}
		if id == 3 {
			gc_retention_require(targets.parents.len == 32, 'metaclass tuple count changed')
			for i in 0 .. 32 {
				entry := vm.goops_cached_metaclass(targets.parents[i].values)
				if isnil(live[i]) {
					if _ := entry { panic('expired result remains in metaclass cache') }
				} else {
					value := entry or { panic('live metaclass result missing from cache') }
					gc_retention_require(value.pointer() == live[i], 'cache resolved a different metaclass')
				}
			}
		}
		mut visible := 32 - expired
		if id in [1, 2, 4] {
			expression := match id {
				1 { '(class-direct-subclasses retention-list-parent)' }
				2 { '(class-direct-methods retention-method-parent)' }
				else { '(slot-ref retention-generic-parent (quote extended-by))' }
			}
			published := proper_list_values(vm.eval(expression) or { panic(err) }) or { panic(err) }
			visible = published.len
			gc_retention_require(visible == 32 - expired, 'public weak list disagrees with independent weak handles')
			for i in 0 .. 32 {
				mut matches := 0
				for value in published { if value.pointer() == live[i] { matches++ } }
				gc_retention_require(matches == if isnil(live[i]) { 0 } else { 1 }, 'public list has missing, duplicate or expired target')
			}
		}
		C.goops_gc_probe_keep(live.data)
		return GCRetentionObservation{expired, visible, expired_mask}
	}
	fn gc_retention_run(id int, label string, require_reclamation bool) {
		creator := spawn gc_retention_produce(id)
		outcome := creator.wait()
		mut vm := outcome.vm
		gc_retention_require(vm.active.len == 0, 'producer left an active evaluator')
		finalized := C.goops_gc_probe_collect(i32(id))
		reader := spawn gc_retention_observe(mut vm, id, outcome.targets)
		observed := reader.wait()
		gc_retention_require(C.goops_gc_probe_vm_alive(i32(id)) == 1, 'VM/Owner must stay rooted')
		println('${label}: finalized=${finalized}/32 expired=${observed.expired}/32 visible=${observed.visible} expired_mask=${observed.expired_mask:08x}, VM alive')
		gc_retention_require(finalized <= observed.expired, 'a finalized target still has a live weak handle')
		if require_reclamation {
			gc_retention_require(finalized > 0 && observed.expired > 0, 'no otherwise unreachable target was reclaimed')
		}
		value := vm.eval('(+ 20 22)') or { panic(err) }
		gc_retention_require((value.as_integer() or { panic(err) }) == 42, 'VM reuse failed after collection')
		if id == 3 {
			parents := vm.eval('(length retention-meta-parents)') or { panic(err) }
			gc_retention_require((parents.as_integer() or { panic(err) }) == 64, 'metaclass parents lost their strong roots')
		}
		if id == 5 {
			result := vm.eval('(retention-warm-generic 42)') or { panic(err) }
			gc_retention_require((result.as_integer() or { panic(err) }) == 17, 'warm generic reuse failed')
		}
	}
}

fn test_goops_heap_registry_releases_unreachable_public_classes() {
	$if gcboehm ?&& !gcboehm_leak ? {
		if C.goops_gc_probe_supported() == 0 { return }
		gc_retention_run(0, 'cold registry', true)
	}
}

fn test_goops_explicit_public_subclass_entries_do_not_root_children() {
	$if gcboehm ?&& !gcboehm_leak ? {
		if C.goops_gc_probe_supported() == 0 { return }
		gc_retention_run(1, 'explicit public subclasses', true)
	}
}

fn test_goops_explicit_public_method_entries_do_not_root_methods() {
	$if gcboehm ?&& !gcboehm_leak ? {
		if C.goops_gc_probe_supported() == 0 { return }
		gc_retention_run(2, 'explicit public methods', true)
	}
}

fn test_goops_metaclass_cache_does_not_root_distinct_composed_results() {
	$if gcboehm ?&& !gcboehm_leak ? {
		if C.goops_gc_probe_supported() == 0 { return }
		gc_retention_run(3, 'distinct cached metaclasses', true)
	}
}

fn test_goops_reverse_generic_edges_do_not_root_cold_children() {
	$if gcboehm ?&& !gcboehm_leak ? {
		if C.goops_gc_probe_supported() == 0 { return }
		gc_retention_run(4, 'cold reverse generic edges', true)
	}
}

fn test_goops_warmed_applicability_cache_observation_keeps_vm_reusable() {
	$if gcboehm ?&& !gcboehm_leak ? {
		if C.goops_gc_probe_supported() == 0 { return }
		gc_retention_run(5, 'warmed applicability cache observation', false)
	}
}

$if gcboehm ?&& !gcboehm_leak ? {
	fn gc_retention_register_transient_methods(mut vm VM) int {
		for _ in 0 .. 32 {
			mut method := &GoopsMethod{ owner: vm.owner, type_class: vm.goops.method_class }
			vm.goops_register_method(mut method)
		}
		return 32
	}
}

fn test_goops_reuses_expired_heap_registry_nodes_during_regular_registration() {
	$if gcboehm ?&& !gcboehm_leak ? {
		if C.goops_gc_probe_supported() == 0 { return }
		mut vm := new()
		vm.ensure_goops()
		gc_collect()
		vm.goops_prune_references()
		previous_head := vm.goops.references
		creator := spawn gc_retention_register_transient_methods(mut vm)
		if creator.wait() != 32 { panic('method creator did not finish') }
		// Save only registry nodes. Their weak entries must expire once the
		// worker exits, even though the nodes themselves remain reachable.
		mut nodes := []&GoopsReference{cap: 32}
		mut node := vm.goops.references
		for voidptr(node) != voidptr(previous_head) {
			if isnil(node) || nodes.len == 32 { panic('unexpected method registration chain') }
			nodes << node
			node = node.next
		}
		if nodes.len != 32 { panic('missing transient method nodes') }
		for _ in 0 .. 20 { gc_collect() }
		mut expired := []&GoopsReference{cap: nodes.len}
		for old in nodes {
			if _ := old.reference.get() { continue }
			expired << old
		}
		if expired.len == 0 { panic('worker left no expired method nodes to recycle') }
		// A live, VM-owned class provides a stable marker for each reuse.
		// Exercise the normal registration trigger without an explicit sweep.
		marker := goops_class_value(vm.goops.meta)
		for _ in 0 .. 512 { vm.goops_register_reference(marker, .class) }
		for old in expired {
			value := old.reference.get() or { panic('expired heap registry node was never reused') }
			if old.kind != .class || !eqv(value, marker) {
				panic('recycled registry node kept stale metadata')
			}
		}
	}
}

$if gcboehm ?&& !gcboehm_leak ? {
	fn gc_make_cross_role_roots() &VM {
		mut vm := new()
		gc_retention_require(C.goops_gc_probe_start(6, vm) == 0, 'cannot retain role probe VM')
		gc_retention_require(C.goops_gc_probe_start(7, vm) == 0, 'cannot retain prior field probe VM')
		vm.eval("(define-class <initial> () v) (define-class <old> () v)
			(define-class <new> (<method>))
			(define preserved '()) (define old-view #f)
			(define-method (update-instance-for-different-class (old <old>) (new <new>))
			  (set! old-view old))
			(define (create)
			  (let ((p (make <initial>)))
			    (slot-set! p 'v (vector 19))
			    (change-class p <old>)
			    (change-class p <new>)
			    (set! preserved (cons p preserved))))") or { panic(err) }
		for _ in 0 .. 24 {
			vm.eval('(create)') or { panic(err) }
			view := vm.lookup('old-view') or { panic(err) }
			field := vm.eval("(slot-ref old-view 'v)") or { panic(err) }
			gc_retention_require(C.goops_gc_probe_track(6, view.pointer()) == 0, 'cannot observe previous object')
			gc_retention_require(C.goops_gc_probe_track(7, field.pointer()) == 0, 'cannot observe former inline root')
		}
		vm.eval('(set! old-view #f)') or { panic(err) }
		return vm
	}
}

fn test_cross_role_identities_release_previous_views_and_former_inline_roots() {
	$if gcboehm ?&& !gcboehm_leak ? {
		if C.goops_gc_probe_supported() == 0 { return }
		creator := spawn gc_make_cross_role_roots()
		mut vm := creator.wait()
		previous := C.goops_gc_probe_collect(6)
		fields := C.goops_gc_probe_collect(7)
		gc_retention_require(previous > 0 && fields > 0, 'current identities retained all previous views or their fields')
		total := vm.eval('(length preserved)') or { panic(err) }
		gc_retention_require(total.whole() == 24, 'current identities did not stay reachable')
	}
}
