module scheme

import os
import reader

// These are independently written programs with explicit expected results,
// rather than output from a syntax converter or one frontend as the oracle.
fn frontend_fixture(name string, alternate bool) string {
	extension := if alternate { 'vile' } else { 'scm' }
	return os.read_file(@VMODROOT + '/scheme/testdata/frontends/${name}.${extension}') or {
		panic(err.msg())
	}
}

fn check_frontend_fixture(name string, max_frames int) {
	expected := os.read_file(@VMODROOT + '/scheme/testdata/frontends/${name}.out') or {
		panic(err.msg())
	}
	for alternate in [false, true] {
		mut vm := new_with_options(Options{ max_steps: 0, max_frames: max_frames }) or {
			panic(err.msg())
		}
		extension := if alternate { 'vile' } else { 'scm' }
		path := @VMODROOT + '/scheme/testdata/frontends/${name}.${extension}'
		value := vm.eval_file(path) or { panic('${path}: ${err.msg()}') }
		assert write(value) or { panic(err.msg()) } == expected.trim_space(), path
		assert vm.active.len == 0
	}
}

fn test_frontends_multiple_value_scopes_internal_definitions_and_tail_calls() {
	check_frontend_fixture('values', 4)
}

fn test_frontends_r7_records_inherited_protocols_and_generated_helper_hygiene() {
	check_frontend_fixture('records', 32)
}

fn test_frontends_r7_libraries_import_sets_macro_origins_and_eval_environments() {
	check_frontend_fixture('libraries', 32)
}

fn test_frontends_custom_ellipsis_suffixes_vectors_dotted_patterns_and_hygiene() {
	check_frontend_fixture('macros', 32)
}

fn test_frontends_case_lambda_case_receivers_lazy_parameters_and_letrec_star() {
	check_frontend_fixture('control', 32)
}

fn test_frontends_selected_collections_typed_bytes_callbacks_and_unicode() {
	check_frontend_fixture('selected', 32)
}

fn test_frontends_loop_controls_macro_hygiene_and_captured_body_locations() {
	check_frontend_fixture('loops', 12)
}

fn test_vile_extension_keywords_remain_lexically_shadowable_procedures() {
	for name in ['when', 'unless', 'case-lambda', 'let-values', 'let*-values', 'define-values',
		'define-record-type', 'define-class', 'define-generic', 'define-method', 'define-enumeration',
		'parameterize', 'cond-expand', 'endianness', 'eol-style', 'error-handling-mode', 'file-options',
		'buffer-mode'] {
		mut vm := new()
		assert vm.eval_alt('let((${name}(+),),${name}(20,22))') or {
			panic('${name}: ${err.msg()}')
		}.as_integer() or { panic(err.msg()) } == 42, name
	}
}

fn test_frontends_share_imported_record_locations_and_callable_types() {
	for alternate in [false, true] {
		mut vm := new()
		source := frontend_fixture('records', alternate)
		if alternate {
			vm.eval_alt(source) or { panic(err.msg()) }
		} else {
			vm.eval(source) or { panic(err.msg()) }
		}
		gc_collect()
		assert vm.eval('(set-cell-value! c 40) (cell-value alias)') or {
			panic(err.msg())
		}.as_integer() or { panic(err.msg()) } == 40
		assert vm.eval_alt('base-x-set!(inherited,22)\ncell-value(alias)+base-x(inherited)') or {
			panic(err.msg())
		}.as_integer() or { panic(err.msg()) } == 62
		assert vm.eval('(first 42)') or { panic(err.msg()) }.as_integer() or {
			panic(err.msg())
		} == 42
		assert vm.eval_alt('second(43)') or { panic(err.msg()) }.as_integer() or {
			panic(err.msg())
		} == 43
	}
}

fn frontend_extension_host_probe(mut vm VM, args []Value) !Value {
	assert args.len == 1
	// Reenter both frontends while the calling machine's dynamic binding is live.
	assert vm.eval_alt('p()')!.as_integer()! == 42
	gc_collect()
	assert vm.eval('(let-values (((a b) (values 20 22))) (+ a b))')!.as_integer()! == 42
	return values([args[0], integer(42)])
}

fn test_frontends_multishot_value_bindings_native_reentry_and_dynamic_locations() {
	for alternate in [false, true] {
		mut vm := new()
		vm.register('host-probe', frontend_extension_host_probe) or { panic(err.msg()) }
		source := if alternate {
			'p:=make-parameter(10)\nsaved:=#f\ngetters:=list()\n' +
				'parameterize((p(42),),let-values((((x,y),host-probe(call/cc(fn(k){saved=k,1}))),),{' +
				'getters=cons(fn(){x},getters)\nlist(x,y,map(fn(f){f()},getters),p())}))'
		} else {
			'(define p (make-parameter 10)) (define saved #f) (define getters (list))' +
				' (parameterize ((p 42)) (let-values (((x y) (host-probe (call/cc (lambda(k)(set! saved k) 1)))))' +
				' (set! getters (cons (lambda() x) getters)) (list x y (map (lambda(f)(f)) getters) (p))))'
		}
		first := if alternate {
			vm.eval_alt(source) or { panic(err.msg()) }
		} else {
			vm.eval(source) or { panic(err.msg()) }
		}
		assert write(first) or { panic(err.msg()) } == '(1 42 (1) 42)'
		for count in 2 .. 5 {
			gc_collect()
			// Resume through the opposite frontend, then through the public V call API.
			result := if count == 4 {
				vm.call(vm.lookup('saved') or { panic(err.msg()) }, [integer(count)]) or {
					panic(err.msg())
				}
			} else if alternate {
				vm.eval('(saved ${count})') or { panic(err.msg()) }
			} else {
				vm.eval_alt('saved(${count})') or { panic(err.msg()) }
			}
			expected := match count {
				2 { '(2 42 (2 1) 42)' }
				3 { '(3 42 (3 2 1) 42)' }
				else { '(4 42 (4 3 2 1) 42)' }
			}
			assert write(result) or { panic(err.msg()) } == expected
			assert vm.eval_alt('p()') or { panic(err.msg()) }.as_integer() or {
				panic(err.msg())
			} == 10
			assert vm.active.len == 0
		}
		assert write(first) or { panic(err.msg()) } == '(1 42 (1) 42)'
	}
}

fn test_vile_extension_semantic_errors_keep_locations_and_allow_recovery() {
	for source in [
		'define-values((x,x),values(1,2))',
		'let-values((((x,y),values(1)),),x)',
		'let*-values((((x,x),values(1,2)),),x)',
		'define-record-type(bad,fields(x,x))',
		'define-record-type(bad,sealed(1))',
		'define-syntax(bad,syntax-rules((),((_,x,...,x),x)))',
		'import(only((scheme,base),not-exported))',
		'import((rnrs,records,syntactic,(6,)))',
		'parameterize(((1,42),),0)',
		'case-lambda(((x,x),x))',
	] {
		mut vm := new()
		if _ := vm.eval_alt('\n  ' + source) {
			assert false, source
		} else {
			assert err is EvalError, '${source}: ${err.msg()}'
			if err is EvalError {
				assert err.line == 2 && err.column >= 3, '${source}: ${err.msg()}'
			}
		}
		assert vm.active.len == 0
		assert vm.eval_alt('20+22') or { panic(err.msg()) }.as_integer() or {
			panic(err.msg())
		} == 42
	}
}

fn test_vile_extension_incomplete_input_is_distinct_from_malformed_input() {
	for source in [
		'define-library((unfinished,),',
		'define-record-type(point,fields(',
		'define-values((x,y),values(1,',
		'define-syntax(m,syntax-rules((),((_,x),',
		'parameterize((p(42),),{',
	] {
		if _ := reader.read_alt(source) {
			assert false, source
		} else {
			assert err is reader.ReadError
			if err is reader.ReadError {
				assert err.incomplete, '${source}: ${err.msg()}'
			}
		}
	}
	for source in ['define-values((x,y],values(1,2))', 'define-record-type(point,fields(x})',
		'import((scheme,base])'] {
		if _ := reader.read_alt(source) {
			assert false, source
		} else {
			assert err is reader.ReadError
			if err is reader.ReadError {
				assert !err.incomplete, '${source}: ${err.msg()}'
			}
		}
	}
}

fn test_frontends_goops_primitive_and_effective_dispatch() {
	check_frontend_fixture('dispatch', 64)
}

fn test_frontends_class_printers_observe_the_inherited_shared_slot() {
	check_frontend_fixture('inherited-print', 64)
}

fn test_frontends_preserve_method_identity_through_change_class_and_clone() {
	check_frontend_fixture('migration', 64)
}
