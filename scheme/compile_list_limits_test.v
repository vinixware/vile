module scheme

import reader

fn compile_list_eval_pair(mut vm VM, alt bool) !Value {
	if alt { return vm.eval_alt('list(1, 2)') }
	return vm.eval('(list 1 2)')
}

fn test_compile_list_limits_reject_before_allocating_and_release_on_every_exit() {
	for alt in [false, true] {
		mut vm := new_with_options(compile_list_limits: CompileListLimits{max_live_bytes: 0}) or { panic(err) }
		if _ := compile_list_eval_pair(mut vm, alt) {
			assert false
		} else {
			assert is_control_transfer(err)
			if err is ResourceLimitRequest {
				assert err.kind == .compile_list_live_bytes
				assert err.used == 0 && err.limit == 0 && err.requested > 0
			} else {
				assert false, err.msg()
			}
		}
		assert vm.compile_list_usage() or { panic('missing counters') } == CompileListUsage{}
		assert vm.eval('42') or { panic(err) }.whole() == 42
	}
}

fn test_compile_list_exact_boundary_nested_scopes_and_failed_reservation() {
	width := u64(sizeof(reader.NodeId))
	mut vm := new_with_options(compile_list_limits: CompileListLimits{
		max_live_bytes:  4 * width
		max_total_bytes: 5 * width
	}) or { panic(err) }
	doc := reader.read_all('(outer a) (inner b) (extra)') or { panic(err) }
	mut code := vm.new_code(doc, 1, unsafe { nil }, '')
	first := code.enter_list_scratch()
	outer := code.nodes(doc.forms[0]) or { panic(err) }
	assert (code.nodes(doc.forms[0]) or { panic(err) }).data == outer.data
	second := code.enter_list_scratch()
	inner := code.nodes(doc.forms[1]) or { panic(err) }
	assert inner.len == 2 && inner[0] != outer[0]
	if _ := code.nodes(doc.forms[2]) {
		assert false
	} else {
		if err is ResourceLimitRequest {
			assert err.kind == .compile_list_live_bytes
			assert err.used == 4 * width && err.limit == 4 * width && err.requested == width
		} else { assert false, err.msg() }
	}
	code.leave_list_scratch(second)
	assert outer[0] == code.node(doc.forms[0]) or { panic(err) }.car
	code.nodes(doc.forms[2]) or { panic(err) }
	code.leave_list_scratch(first)
	usage := vm.compile_list_usage() or { panic('missing counters') }
	assert usage == CompileListUsage{ live_bytes: 0, peak_bytes: 4 * width, total_bytes: 5 * width }
	if _ := vm.eval('(list)') {
		assert false
	} else {
		if err is ResourceLimitRequest {
			assert err.kind == .compile_list_total_bytes
			assert err.used == 5 * width && err.requested == width
		} else { assert false, err.msg() }
	}
	assert (vm.compile_list_usage() or { panic('missing counters') }) == usage
	assert vm.eval('42') or { panic(err) }.whole() == 42
}

fn test_compiler_list_payload_is_private_to_cached_view_and_survives_nested_compilation() {
	mut vm := new_with_options(compile_list_limits: CompileListLimits{}) or { panic(err) }
	value := vm.eval('(define f (let ((x 30)) (lambda (y) (+ x y)))) (f 12)') or { panic(err) }
	assert value.whole() == 42
	assert vm.eval_alt('f(20)') or { panic(err) }.whole() == 50
	if _ := vm.eval('(if x)') { assert false }
	usage := vm.compile_list_usage() or { panic('missing counters') }
	assert usage.live_bytes == 0 && usage.peak_bytes > 0 && usage.total_bytes >= usage.peak_bytes
}
