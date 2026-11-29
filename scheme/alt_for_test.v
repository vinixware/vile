module scheme

fn for_evaluated(source string) string {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 8 }) or { panic(err.msg()) }
	return write(vm.eval_alt(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_for_initialization_condition_body_and_step_run_in_order() {
	assert for_evaluated('trace:=list()\ntick(x):={trace=cons(x,trace),x}\nfor(i:=tick(0),{tick(1),i<2},{tick(3),i=i+1}){tick(2)}\nreverse(trace)') == '(0 1 2 3 1 2 3 1)'
	assert for_evaluated('trace:=0\nfor(trace=trace+1,#f,trace=99){trace=100}\ntrace') == '1'
	assert for_evaluated('total:=0\nfor(i:=0,i<5,i=i+1){total=total+i}\ntotal') == '10'
}

fn test_for_scopes_isolate_initializers_and_refresh_captured_body_locations() {
	assert for_evaluated('i:=99\nfs:=list()\nfor(i:=0,i<3,i=i+1){x:=i\nfs=cons(fn(){x},fs)}\nlist(i,map(fn(f){f()},fs))') == '(99 (2 1 0))'
	// The header variable has one mutable location; per-iteration locals do not.
	assert for_evaluated('fs:=list()\nfor(i:=0,i<3,i=i+1){fs=cons(fn(){i},fs)}\nmap(fn(f){f()},fs)') == '(3 3 3)'
	assert for_evaluated('total:=0\nfor(i:=0,i<3,i=i+1){for(j:=0,j<3,j=j+1){total=total+i*j}}\ntotal') == '9'
	assert for_evaluated('for:=fn(x){x+1}\nfor(41)') == '42'
	assert for_evaluated('for(x,y,z):=x+y+z\nfor(10,20,12)') == '42'
	mut vm := new()
	assert vm.eval_alt('for(i:=0,#f,i=i+1){}') or { panic(err.msg()) }.kind() == .unspecified
	if _ := vm.lookup('i') {
		assert false
	}
}

fn test_for_iterations_and_tail_position_keep_bounded_frames() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 3 }) or { panic(err.msg()) }
	assert vm.eval_alt('total:=0\nrun():={for(i:=0,i<100000,i=i+1){total=total+i}}\nrun()\ntotal') or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 4999950000
}

fn test_for_reports_header_body_and_step_failures_at_their_source_locations() {
	for source, line in {
		'for(i:=missing,#f,0){}':           1
		'for(i:=0,\nmissing,0){}':          2
		'for(i:=0,i<1,\nmissing){}':        2
		'for(i:=0,i<1,i=i+1){\nmissing\n}': 2
	} {
		mut vm := new()
		if _ := vm.eval_alt(source) {
			assert false, source
		} else {
			assert err is EvalError
			if err is EvalError {
				assert err.line == line, '${source}: ${err.msg()}'
			}
		}
		assert vm.active.len == 0
		assert vm.eval_alt('20+22') or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 42
	}
}

fn test_for_continuation_reentry_preserves_header_and_captured_body_locations() {
	mut vm := new()
	first := vm.eval_alt('saved:=#f\nfs:=list()\nfor(i:=0,i<2,i=i+1){x:=i\nif i == 0 {call/cc(fn(k){saved=k,0})}\nfs=cons(fn(){x},fs)}\nmap(fn(f){f()},fs)') or { panic(err.msg()) }
	assert write(first) or { panic(err.msg()) } == '(1 0)'
	gc_collect()
	// The escaped body binding remains x=0, whereas i is the shared header
	// location already advanced to 2. Reentry then executes the step once.
	result := vm.eval('(saved 42)') or { panic(err.msg()) }
	assert write(result) or { panic(err.msg()) } == '(0 1 0)'
	assert write(first) or { panic(err.msg()) } == '(1 0)'
	assert vm.active.len == 0
}
