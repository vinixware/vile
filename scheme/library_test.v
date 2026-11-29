module scheme

fn library_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn library_error(mut vm VM, source string, message string) {
	if result := vm.eval(source) {
		assert false, '${source}: ${result.kind()}'
	} else {
		assert err.msg().contains(message), '${source}: ${err}'
	}
	assert vm.active.len == 0
}

fn test_libraries_register_lazily_initialize_dependencies_once_and_share_state() {
	mut vm := new()
	library_eval(mut vm, '(define-library (example state)
	 (export count bump!) (import (scheme base))
	 (begin (define count 0) (define (bump!) (set! count (+ count 1)) count)))
	 (define-library (example client) (export answer) (import (scheme base) (example state))
	 (begin (bump!) (define answer 42)))')
	for _, instance in vm.libraries.entries {
		assert instance.status == .registered
	}
	if _ := vm.lookup('answer') {
		assert false
	}
	assert library_eval(mut vm, '(import (example state)) count').whole() == 0
	assert library_eval(mut vm, '(import (example client)) answer').whole() == 42
	assert library_eval(mut vm, 'count').whole() == 1
	assert library_eval(mut vm, '(import (example client) (example state)) (bump!) count').whole() == 2
	for _, instance in vm.libraries.entries {
		assert instance.status == .ready
	}
	library_error(mut vm, '(set! count 0)', 'imported binding count')
	library_error(mut vm, '(define answer 0)', 'imported binding answer')
	assert library_eval(mut vm, 'count').whole() == 2
}

fn test_library_import_sets_and_reexports_preserve_binding_locations() {
	mut vm := new()
	library_eval(mut vm, '(define-library (numbers) (export x y bump!) (import (scheme base))
	 (begin (define x 20) (define y 22) (define (bump!) (set! x (+ x 1)))))
	 (define-library (aliases) (export (rename x shared) bump!) (import (only (numbers) x bump!)))')
	assert library_eval(mut vm, '(import (only (prefix (numbers) n-) n-x n-y)
	 (rename (aliases) (shared alias))) (+ n-x n-y)').whole() == 42
	assert write(library_eval(mut vm, '(bump!) (list n-x alias)')) or { panic(err) } == '(21 21)'
	assert library_eval(mut vm, '(import (except (numbers) x y bump!)) alias').whole() == 21
	assert library_eval(mut vm, '(import (rename (only (numbers) x y) (x y) (y x))) (- x y)').whole() == 1
}

fn test_library_macros_retain_private_helpers_mutation_and_literal_identity() {
	mut vm := new()
	library_eval(mut vm, '(define-library (private macros) (export next literal token)
	 (import (scheme base))
	 (begin (define secret 40) (define token 1)
	  (define (helper) (set! secret (+ secret 1)) secret)
	  (define-syntax next (syntax-rules () ((_) (helper))))
	  (define-syntax literal (syntax-rules (token) ((_ token) #t) ((_ other) #f)))))
	 (define secret 999) (define helper *)
	 (import (rename (private macros) (token renamed-token)))')
	assert library_eval(mut vm, '(next)').whole() == 41
	assert library_eval(mut vm, '(next)').whole() == 42
	assert library_eval(mut vm, 'secret').whole() == 999
	assert write(library_eval(mut vm, '(define token 1) (list (literal renamed-token) (literal token))')) or { panic(err) } == '(#t #f)'
	gc_collect()
	assert library_eval(mut vm, '(next)').whole() == 43
}

fn test_standard_library_imports_use_pristine_values_and_canonical_macro_literals() {
	mut vm := new()
	library_eval(mut vm, '(define + *)
	 (define-library (math helper) (export answer plus?) (import (scheme base))
	 (begin (define (answer) (+ 20 22))
	  (define-syntax plus? (syntax-rules (+) ((_ +) #t) ((_ other) #f)))))
	 (import (math helper))')
	assert library_eval(mut vm, '(answer)').whole() == 42
	assert library_eval(mut vm, '(+ 20 22)').whole() == 440
	assert !library_eval(mut vm, '(plus? +)').is_true()
	assert library_eval(mut vm, '(import (scheme base)) (+ 20 22)').whole() == 42
	assert library_eval(mut vm, '(plus? +)').is_true()
	assert library_eval(mut vm, '(import (scheme case-lambda) (prefix (scheme lazy) lazy-))
	 ((case-lambda (() 0) ((x) (lazy-force (lazy-delay x)))) 42)').whole() == 42
	library_error(mut vm, '(import (only (scheme base) display))', 'no identifier display')
	assert library_eval(mut vm, '(import (only (scheme write) display)) (procedure? display)').is_true()
}

fn test_library_environments_have_explicit_bindings_and_are_immutable() {
	mut vm := new()
	assert library_eval(mut vm, "(define e (environment '(only (scheme base) +))) (eval '(+ 20 22) e)").whole() == 42
	library_error(mut vm, "(eval '(if #t 1 2) e)", 'unbound variable if')
	assert library_eval(mut vm, "(eval '42 (environment))").whole() == 42
	library_eval(mut vm, "(define full (environment '(scheme base)))")
	library_error(mut vm, "(eval '(define x 1) full)", 'does not permit global definitions')
	library_error(mut vm, "(eval '(set! + 1) full)", 'imported binding +')
	spec := library_eval(mut vm, "'(scheme base)")
	environment := vm.environment([spec]) or { panic(err) }
	assert vm.eval_in('(+ 20 22)', environment) or { panic(err) }.whole() == 42
	if _ := vm.define_in(environment, 'x', integer(1)) {
		assert false
	}
	for readonly in [environment, vm.report_environment(5) or { panic(err) },
		vm.null_environment(5) or { panic(err) }] {
		if _ := vm.eval_in('(define-library (forbidden))', readonly) {
			assert false
		}
	}
}

fn test_library_initialization_and_import_failures_preserve_destination_bindings() {
	mut vm := new()
	library_eval(mut vm, '(define x 99)
	 (define-library (a) (export x) (import (scheme base)) (begin (define x 1)))
	 (define-library (b) (export x) (import (scheme base)) (begin (define x 2)))')
	library_error(mut vm, '(import (a) (b))', 'conflicting imports for x')
	assert library_eval(mut vm, 'x').whole() == 99
	library_eval(mut vm, '(define-library (bad) (export absent))')
	library_error(mut vm, '(import (bad))', 'exports unbound identifier absent')
	library_error(mut vm, '(import (bad))', 'previously failed')
	library_eval(mut vm, "(eval '(define-library (datum bad) (export absent)) (interaction-environment))")
	library_error(mut vm, '(import (datum bad))', 'exports unbound identifier absent')
	library_eval(mut vm, '(define-library (isolated) (export answer) (begin (define answer (+ 20 22))))')
	library_error(mut vm, '(import (isolated))', 'unbound variable define')
	library_eval(mut vm, '(define-library (empty))')
	assert library_eval(mut vm, '(import (empty))').tag == .unspecified
	library_error(mut vm, '(define-library (a))', 'already defined')
	library_error(mut vm, '(define-library (scheme base))', 'reserved')
	library_error(mut vm, '(let () (import (a)))', 'only valid at top level')
	library_error(mut vm, '(if #t (define-library (nested)) 0)', 'only valid at top level')
}

fn test_macro_generated_library_declarations_keep_their_private_body_bindings() {
	mut vm := new()
	assert library_eval(mut vm, '(define-syntax make-library
	 (syntax-rules () ((_ public)
	  (define-library (generated) (export public) (import (scheme base))
	   (begin (define private 42) (define (public) private))))))
	 (make-library answer) (import (generated)) (answer)').whole() == 42
	library_error(mut vm, 'private', 'unbound variable private')
}

fn test_existing_global_locations_survive_later_root_import_rebinding() {
	mut vm := new()
	library_eval(mut vm, '(define x 1)
	 (define (old-get) x) (define (old-set n) (set! x n))
	 (define-syntax old-literal (syntax-rules (x) ((_ x) #t) ((_ other) #f)))
	 (define-syntax old-read (syntax-rules () ((_) x)))
	 (define-syntax old-write (syntax-rules () ((_ n) (set! x n))))
	 (define-library (new state) (export x) (import (scheme base)) (begin (define x 99)))
	 (import (new state))')
	assert !library_eval(mut vm, '(old-literal x)').is_true()
	assert library_eval(mut vm, '(old-get)').whole() == 1
	assert library_eval(mut vm, '(old-read)').whole() == 1
	assert write(library_eval(mut vm, '(old-set 42) (list (old-get) x)')) or { panic(err) } == '(42 99)'
	assert write(library_eval(mut vm, '(old-write 43) (list (old-read) x)')) or { panic(err) } == '(43 99)'
}

fn test_library_keywords_remain_lexically_shadowable() {
	mut vm := new()
	assert library_eval(mut vm, '(let ((import +) (define-library +)) (+ (import 1 2) (define-library 20 19)))').whole() == 42
}

fn test_import_environment_rejects_malformed_sets_and_cyclic_syntax_without_poisoning_the_vm() {
	mut vm := new()
	for source in ['(environment 42)', "(environment '())",
		"(environment '(only (scheme base) missing))",
		"(environment '(rename (scheme base) (+ sum) (+ plus)))",
		'(environment (let ((x (list (quote scheme)))) (set-cdr! x x) x))'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
		assert vm.active.len == 0
		assert library_eval(mut vm, '(+ 20 22)').whole() == 42
	}
}

fn test_unbound_macro_literals_match_by_name_across_library_boundaries() {
	mut vm := new()
	library_eval(mut vm, '(define-library (literal names) (export token? later? later) (import (scheme base))
	 (begin
	  (define-syntax token? (syntax-rules (token) ((_ token) #t) ((_ other) #f)))
	  (define-syntax later? (syntax-rules (later) ((_ later) #t) ((_ other) #f)))
	  (define later 1)))
	 (import (only (literal names) token? later?))')
	assert library_eval(mut vm, '(token? token)').is_true()
	assert !library_eval(mut vm, '(later? later)').is_true()
	assert !library_eval(mut vm, '(let ((token 1)) (token? token))').is_true()
	assert !library_eval(mut vm, '(define token 1) (token? token)').is_true()
	assert library_eval(mut vm, '(import (rename (only (literal names) later) (later alias))) (later? alias)').is_true()
}

fn test_forward_global_reads_and_writes_anchor_the_first_resolved_binding_and_its_permissions() {
	mut vm := new()
	library_eval(mut vm, '(define (old change) (if change (set! x 42) x))
	 (define x 1) (old #f)
	 (define-library (replacement) (export x) (import (scheme base)) (begin (define x 99)))
	 (import (replacement)) (old #t)')
	assert write(library_eval(mut vm, '(list (old #f) x)')) or { panic(err) } == '(42 99)'
	mut other := new()
	library_eval(mut other, '(define (protected change) (if change (set! x 0) x))
	 (define-library (first) (export x) (import (scheme base)) (begin (define x 41)))
	 (define-library (second) (export x) (import (scheme base)) (begin (define x 42)))
	 (import (first))')
	assert library_eval(mut other, '(protected #f)').whole() == 41
	library_eval(mut other, '(import (second))')
	assert library_eval(mut other, '(protected #f)').whole() == 41
	library_error(mut other, '(protected #t)', 'imported binding x')
	assert library_eval(mut other, 'x').whole() == 42
}
