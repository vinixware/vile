module scheme

fn namespace_eval(mut vm VM, environment Value, source string) Value {
	return vm.eval_in(source, environment) or { panic('${source}: ${err}') }
}

fn namespace_eval_error(mut vm VM, environment Value, source string, message string) {
	if result := vm.eval_in(source, environment) {
		assert false, '${source}: ${result.kind()}'
	} else {
		assert err.msg().contains(message), '${source}: ${err}'
	}
	assert vm.active.len == 0
}

fn namespace_import_root(mut vm VM, environment Value, names []string) {
	mut mapping := map[string]string{}
	for name in names { mapping[name] = name }
	vm.import_bindings(environment, vm.interaction_environment() or { panic(err) }, mapping) or { panic(err) }
}

fn test_mutable_namespaces_isolate_variables_macros_and_keyword_shadowing() {
	mut vm := new()
	a := vm.new_environment() or { panic(err) }
	b := vm.new_environment() or { panic(err) }
	vm.define('x', integer(1)) or { panic(err) }
	vm.define_in(a, 'X', integer(42)) or { panic(err) }
	vm.define_in(b, 'x', integer(99)) or { panic(err) }
	assert vm.lookup('x') or { panic(err) }.whole() == 1
	assert vm.lookup_in(a, 'x') or { panic(err) }.whole() == 42
	assert vm.lookup_in(b, 'X') or { panic(err) }.whole() == 99
	namespace_eval_error(mut vm, a, '(+ 1 2)', 'unbound variable +')
	namespace_import_root(mut vm, a, ['+'])
	assert namespace_eval(mut vm, a, '(define if +) (if 20 22)').whole() == 42
	assert namespace_eval(mut vm, b, '(if #t 43 0)').whole() == 43
	assert vm.eval('(if #t 44 0)') or { panic(err) }.whole() == 44
	namespace_eval(mut vm, a, '(define-syntax answer (syntax-rules () ((_) 42)))')
	assert namespace_eval(mut vm, a, '(answer)').whole() == 42
	namespace_eval_error(mut vm, b, '(answer)', 'unbound variable answer')
	assert namespace_eval(mut vm, a, '(define answer 43) answer').whole() == 43
	assert namespace_eval(mut vm, a, '(define-syntax answer (syntax-rules () ((_) 44))) (answer)').whole() == 44
}

fn test_variable_imports_share_locations_without_copying_or_allowing_assignment() {
	mut vm := new()
	source := vm.new_environment() or { panic(err) }
	target := vm.new_environment() or { panic(err) }
	namespace_import_root(mut vm, source, ['+', 'vector', 'vector-ref', 'vector-set!'])
	namespace_import_root(mut vm, target, ['+', 'list', 'vector-ref', 'vector-set!'])
	namespace_eval(mut vm, source, '(define x 1) (define v (vector 1)) (define (inc) (set! x (+ x 1)) x)')
	vm.import_bindings(target, source, {
		'x':   'alias'
		'inc': 'inc'
		'v':   'shared'
	}) or { panic(err) }
	namespace_eval(mut vm, target, '(define (get) alias)')
	assert namespace_eval(mut vm, target, '(inc) (get)').whole() == 2
	vm.define_in(source, 'x', integer(42)) or { panic(err) }
	assert namespace_eval(mut vm, target, '(get)').whole() == 42
	assert namespace_eval(mut vm, target, '(vector-set! shared 0 99) (vector-ref shared 0)').whole() == 99
	assert namespace_eval(mut vm, source, '(vector-ref v 0)').whole() == 99
	for code in ['(set! alias 0)', '(define alias 0)', '(define-syntax alias (syntax-rules () ((_) 0)))',
		'(define (bad) (set! alias 0)) (bad)', '(define-record-type alias (make) pred)'] {
		namespace_eval_error(mut vm, target, code, 'imported binding alias')
		assert vm.lookup_in(source, 'x') or { panic(err) }.whole() == 42
	}
	if _ := vm.define_in(target, 'alias', integer(0)) {
		assert false
	}
	assert namespace_eval(mut vm, target, '(let ((alias 1)) (set! alias 42) alias)').whole() == 42
	assert namespace_eval(mut vm, target, '(let () (define alias 42) alias)').whole() == 42
}

fn test_import_batches_validate_all_names_collisions_and_conflicts_before_mutation() {
	mut vm := new()
	source := vm.new_environment() or { panic(err) }
	target := vm.new_environment() or { panic(err) }
	vm.define_in(source, 'x', integer(42)) or { panic(err) }
	vm.define_in(source, 'y', integer(99)) or { panic(err) }
	vm.define_in(target, 'existing', integer(7)) or { panic(err) }
	space := vm.environment_space(target) or { panic(err) }
	for mapping in [
		{
			'x':       'ok'
			'missing': 'bad'
		},
		{
			'x': 'same'
			'y': 'SAME'
		},
		{
			'x': 'ok'
			'y': 'existing'
		},
		{
			'x': '(not-an-identifier)'
		},
	] {
		before := vm.globals.len
		if _ := vm.import_bindings(target, source, mapping) {
			assert false
		}
		assert space.bindings.len == 1 && space.imported.len == 0
		assert vm.globals.len == before
		assert vm.lookup_in(target, 'existing') or { panic(err) }.whole() == 7
	}
	vm.import_bindings(target, source, {
		'x': 'same'
		'X': 'SAME'
	}) or { panic(err) }
	vm.import_bindings(target, source, {
		'x': 'same'
	}) or { panic(err) }
	assert namespace_eval(mut vm, target, 'same').whole() == 42
}

fn test_keyword_imports_support_renaming_and_explicit_variable_shadowing() {
	mut vm := new()
	root := vm.interaction_environment() or { panic(err) }
	environment := vm.new_environment() or { panic(err) }
	vm.import_bindings(environment, root, {
		'if':     'choose'
		'define': 'bind'
		'+':      'sum'
	}) or { panic(err) }
	assert namespace_eval(mut vm, environment, '(bind answer (choose #t (sum 20 22) 0)) answer').whole() == 42
	vm.import_bindings(environment, root, {
		'+': 'if'
	}) or { panic(err) }
	assert namespace_eval(mut vm, environment, '(if 20 22)').whole() == 42
	assert namespace_eval(mut vm, environment, '(choose #t 43 0)').whole() == 43
	namespace_eval_error(mut vm, environment, '(define choose sum)', 'imported binding choose')
}

fn test_interaction_imports_share_locations_and_protect_host_and_scheme_writes() {
	mut vm := new()
	source := vm.new_environment() or { panic(err) }
	vm.define_in(source, 'x', integer(42)) or { panic(err) }
	root := vm.interaction_environment() or { panic(err) }
	vm.import_bindings(root, source, {
		'x': 'exported'
	}) or { panic(err) }
	assert vm.eval('exported') or { panic(err) }.whole() == 42
	for code in ['(define exported 0)', '(set! exported 0)',
		'(define-syntax exported (syntax-rules () ((_) 0)))'] {
		namespace_eval_error(mut vm, root, code, 'imported binding exported')
	}
	if _ := vm.define('exported', integer(0)) {
		assert false
	}
	if _ := vm.register('exported', fn (mut _vm VM, _args []Value) !Value { return integer(0) }) {
		assert false
	}
	vm.define_in(source, 'x', integer(43)) or { panic(err) }
	assert vm.lookup('exported') or { panic(err) }.whole() == 43
	assert vm.eval('(let ((exported 1)) (set! exported 42) exported)') or { panic(err) }.whole() == 42
}

fn test_namespace_operations_validate_owner_and_preserve_report_environment_immutability() {
	mut vm := new()
	mut other := new()
	foreign := other.new_environment() or { panic(err) }
	local := vm.new_environment() or { panic(err) }
	root := vm.interaction_environment() or { panic(err) }
	for invalid in [foreign, integer(1)] {
		if _ := vm.eval_in('42', invalid) {
			assert false
		}
		if _ := vm.eval_alt_in('42', invalid) {
			assert false
		}
		if _ := vm.define_in(invalid, 'x', integer(1)) {
			assert false
		}
		if _ := vm.lookup_in(invalid, 'x') {
			assert false
		}
		if _ := vm.import_bindings(invalid, root, {}) {
			assert false
		}
		if _ := vm.import_bindings(local, invalid, {}) {
			assert false
		}
	}
	for readonly in [vm.report_environment(5) or { panic(err) },
		vm.null_environment(5) or { panic(err) }] {
		if _ := vm.import_bindings(readonly, root, {
			'+': 'sum'
		}) {
			assert false
		}
		if _ := vm.define_in(readonly, 'x', integer(1)) {
			assert false
		}
		namespace_eval_error(mut vm, readonly, '(define x 1)', 'does not permit global definitions')
	}
	assert namespace_eval(mut vm, local, '(define x 42) x').whole() == 42
}

fn test_root_import_aliases_do_not_leak_into_pristine_report_namespaces() {
	mut vm := new()
	root := vm.interaction_environment() or { panic(err) }
	vm.import_bindings(root, root, {
		'+': 'sum'
	}) or { panic(err) }
	vm.import_bindings(root, root, {
		'+': '+'
	}) or { panic(err) }
	assert vm.eval('(sum 20 22)') or { panic(err) }.whole() == 42
	report := vm.report_environment(5) or { panic(err) }
	namespace_eval_error(mut vm, report, '(sum 20 22)', 'unbound variable sum')
	assert namespace_eval(mut vm, report, '(+ 20 22)').whole() == 42
}
