module scheme

fn statement_value(mut vm VM, source string) Value {
	return vm.eval_alt(source) or { panic('${source}: ${err.msg()}') }
}

fn test_vile_standalone_procedures_call_once_while_data_variables_return_values() {
	mut vm := new()
	statement_value(mut vm, 'calls:=0\na():={calls=calls+1\n42}')
	assert statement_value(mut vm, 'a').whole() == 42
	assert statement_value(mut vm, 'calls').whole() == 1
	assert statement_value(mut vm, 'a()').whole() == 42
	assert statement_value(mut vm, 'calls').whole() == 2
	assert statement_value(mut vm, '{a\na}').whole() == 42
	assert statement_value(mut vm, 'calls').whole() == 4
	assert write(statement_value(mut vm, 'v:=[1,2]\nv')) or { panic(err) } == '#(1 2)'
	assert !statement_value(mut vm, 'b:=#f\nb').is_true()
}

fn test_vile_implicit_calls_leave_arguments_assignments_and_operators_as_references() {
	mut vm := new()
	statement_value(mut vm, 'calls:=0\na():={calls=calls+1\n42}\nb:=a\nb=a')
	assert statement_value(mut vm, 'calls').whole() == 0
	assert statement_value(mut vm, 'procedure?(a)').is_true()
	assert statement_value(mut vm, 'eq?(a,b)').is_true()
	assert write(statement_value(mut vm, '[a,b]')) or { panic(err) } == '#(#<procedure> #<procedure>)'
	assert statement_value(mut vm, 'calls').whole() == 0
	assert statement_value(mut vm, 'apply(a,list())').whole() == 42
	assert statement_value(mut vm, 'calls').whole() == 1
	assert statement_value(mut vm, 'b').whole() == 42
	assert statement_value(mut vm, 'calls').whole() == 2
	assert statement_value(mut vm, 'f(x):=x+1\ncar(map(f,list(41)))').whole() == 42
}

fn test_vile_implicit_calls_apply_only_to_bare_names_and_do_not_chain_results() {
	mut vm := new()
	statement_value(mut vm, 'calls:=0\nb():={calls=calls+1\n42}\na():=b')
	assert statement_value(mut vm, 'a').kind() == .procedure
	assert statement_value(mut vm, 'a()').kind() == .procedure
	assert statement_value(mut vm, 'calls').whole() == 0
	assert statement_value(mut vm, 'a()()').whole() == 42
	assert statement_value(mut vm, 'calls').whole() == 1
	assert statement_value(mut vm, 'if(#t,b,a)').kind() == .procedure
}

fn test_vile_implicit_calls_preserve_computed_operator_branch_values() {
	mut vm := new()
	statement_value(mut vm, 'calls:=0\ntick():={calls=calls+1}\nadd(a,b):=a+b\nsub(a,b):=a - b')
	assert statement_value(mut vm, '20 if #t {tick\nadd} else {sub} 22').whole() == 42
	assert statement_value(mut vm, 'calls').whole() == 1
	assert statement_value(mut vm, '20 if #f {add} else if #t {sub} else {add} 22').whole() == -2
	assert statement_value(mut vm, '1 if #f {+} else {-} 2').whole() == -1
}

fn test_vile_implicit_calls_follow_lexical_bindings_and_standalone_grouping() {
	mut vm := new()
	assert statement_value(mut vm, 'a():=1\nf():={a:=fn(){42}\na}\nf').whole() == 42
	assert statement_value(mut vm, 'a').whole() == 1
	assert statement_value(mut vm, '(a)').whole() == 1
	assert statement_value(mut vm, 'f():={a:=42\na}\nf').whole() == 42
	assert statement_value(mut vm, 'parameter:=make-parameter(42)\nparameter').whole() == 42
}

fn test_vile_implicit_calls_keep_scheme_references_and_host_lookups_unchanged() {
	mut vm := new()
	statement_value(mut vm, 'a():=42')
	assert vm.eval('a') or { panic(err) }.kind() == .procedure
	assert vm.lookup('a') or { panic(err) }.kind() == .procedure
	assert vm.eval('(a)') or { panic(err) }.whole() == 42
	assert statement_value(mut vm, 'a').whole() == 42
}

fn test_vile_implicit_calls_report_arity_errors_at_the_bare_name_and_recover() {
	mut vm := new()
	statement_value(mut vm, 'a(x):=x')
	if _ := vm.eval_alt('\n\n  a') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 3 && err.column == 3, err.msg()
		}
		assert err.msg().contains('argument'), err.msg()
	}
	assert vm.active.len == 0
	assert statement_value(mut vm, 'a(42)').whole() == 42
}

fn test_vile_implicit_tail_calls_keep_bounded_continuation_frames() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 16 }) or { panic(err) }
	assert statement_value(mut vm, 'n:=100000\nloop():={if n==0 {42} else {n=n - 1\nloop}}\nloop').whole() == 42
	assert vm.active.len == 0
}

fn test_vile_implicit_calls_keep_bare_return_break_and_continue_control_semantics() {
	mut vm := new()
	assert statement_value(mut vm, 'f():={return\nmissing}\nf').kind() == .unspecified
	assert statement_value(mut vm, 'i:=0\nwhile i<5 {i=i+1\nbreak}\ni').whole() == 1
	assert statement_value(mut vm, 'i:=0\nsum:=0\nfor(i=0,i<5,i=i+1){if i<3 {continue}\nsum=sum+i}\nsum').whole() == 7
}

fn test_vile_implicit_calls_keep_macro_generated_statements_hygienic() {
	mut vm := new()
	assert statement_value(mut vm, 'a():=42\ndefine-syntax(run,syntax-rules((),(_(),{a})))\nrun()').whole() == 42
	assert statement_value(mut vm, 'a():=43\nrun()').whole() == 43
}

fn test_vile_implicit_calls_preserve_multiple_values_and_continuation_reentry() {
	mut vm := new()
	statement_value(mut vm, 'a():={values(20,22)}\nb():={a}')
	assert vm.eval('(call-with-values b +)') or { panic(err) }.whole() == 42
	statement_value(mut vm, 'saved:=#f\nf():={call/cc(fn(k){saved=k\n41})}\nf')
	for n in [42, 43, 44] {
		assert vm.eval('(saved ${n})') or { panic(err) }.whole() == n
		assert vm.active.len == 0
	}
}
