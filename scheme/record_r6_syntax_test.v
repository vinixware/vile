module scheme

import os

fn rs_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_full_r6_syntax_fields_parents_flags_and_empty_types() {
	mut vm := new()
	assert rs_text(mut vm, '(define-record-type empty) (define e (make-empty))
	 (define-record-type (base make-base base?) (fields (mutable x get-x put-x!) (immutable x get-other))
	  (nongenerative syntax-base) (sealed #f) (opaque #f))
	 (define-record-type child (parent base) (fields (mutable y)) (opaque #t))
	 (define r (make-child 10 20 30)) (put-x! r 11) (child-y-set! r 31)
	 (define-record-type alternative (parent-rtd (record-type-descriptor base) #f) (fields z))
	 (list (empty? e) (get-x r) (get-other r) (child-y r) (base? r) (record? r)
	  (record-type-field-names (record-type-descriptor base))
	  (record-type-name (record-type-parent (record-type-descriptor child)))
	  (alternative-z (make-alternative 1 2 42)))') == '(#t 11 20 31 #t #f #(x x) base 42)'
}

fn test_record_syntactic_exports_all_prefixed_and_renamed_auxiliary_keywords() {
	mut vm := new()
	assert rs_text(mut vm, '(import (prefix (rnrs records syntactic) q:))
	 (q:define-record-type p (q:fields (q:mutable x)) (q:nongenerative p-uid)
	  (q:sealed #f) (q:opaque #f) (q:protocol (lambda(p) p)))
	 (q:define-record-type c (q:parent p) (q:fields (q:immutable y))
	  (q:protocol (lambda(n)(lambda(x y)((n x)y)))))
	 (q:define-record-type no-parent (q:parent-rtd #f #f))
	 (define r (make-c 20 22))
	 (list (p-x r) (c-y r) (record-type-name (q:record-type-descriptor p))
	  (procedure? (record-constructor (q:record-constructor-descriptor c))) (no-parent? (make-no-parent)))') == '(20 22 p #t #t)'
	assert rs_text(mut vm, '(import (rename (only (vile records syntactic)
	 fields mutable immutable parent protocol sealed opaque nongenerative parent-rtd)
	 (fields fs) (mutable mu) (immutable im) (parent pa) (protocol pr)
	 (sealed se) (opaque op) (nongenerative ng) (parent-rtd pt)))
	 (define-record-type a (fs (mu x)) (ng rename-uid) (se #f) (op #f))
	 (define-record-type b (pa a) (fs (im y)) (pr (lambda(n)(lambda(x y)((n x)y)))))
	 (define-record-type z (pt #f #f))
	 (define r2 (make-b 21 22)) (list (a-x r2) (b-y r2) (z? (make-z)))') == '(21 22 #t)'
	assert record_library_exports('syntactic').split(' ').len == 12
}

fn test_record_shorthand_hygiene_private_origins_and_local_descriptor_locations() {
	mut vm := new()
	assert rs_text(mut vm, '(define-syntax public-record (syntax-rules () ((_ name)
	  (define-record-type name (fields (mutable v))))))
	 (public-record public) (public-v (make-public 42))') == '42'
	assert rs_text(mut vm, '(define-syntax private-reader (syntax-rules () ((_ output)
	  (begin (define-record-type hidden (fields (mutable x)))
	   (define (output n) (hidden-x (make-hidden n)))))))
	 (private-reader first-reader) (private-reader second-reader)
	 (list (first-reader 20) (second-reader 22))') == '(20 22)'
	assert rs_text(mut vm, '(define-syntax private-descriptor (syntax-rules () ((_ getter)
	  (begin (define-record-type hidden (fields x))
	   (define (getter) (record-type-descriptor hidden))))))
	 (private-descriptor first-type) (private-descriptor second-type)
	 (eq? (first-type) (second-type))') == '#f'
	program := os.read_file(@VMODROOT + '/scheme/testdata/records/local-probe.scm') or { panic(err) }
	assert rs_text(mut vm, '(define out (open-output-string)) (parameterize ((current-output-port out)) ${program}) (get-output-string out)') == r'"(#f #f 42)\n(#t #f 11 12 #f)\n"'
}

fn test_record_auto_nongenerative_expansion_identity_and_distinct_definition_cds() {
	mut vm := new()
	assert rs_text(mut vm, '(define (f) (define-record-type t (nongenerative) (fields x)) (record-type-descriptor t))
	 (define (g) (define-record-type t (fields x) (nongenerative)) (record-type-descriptor t))
	 (define (h) (define-record-type t (fields x)) (record-type-descriptor t))
	 (define a (f)) (list (eq? a (f)) (eq? a (g)) (eq? (h) (h))
	  (symbol? (record-type-uid a)) (record-type-generative? a))') == '(#t #f #f #t #f)'
}

fn test_r7_default_cd_is_lazy_cached_per_vm_and_original_constructor_stays_legacy() {
	mut vm := new()
	assert rs_text(mut vm, '(define-record-type p (make-p y) p? (x p-x) (y p-y)) (p-y (make-p 42))') == '42'
	assert !isnil(vm.system.records)
	assert vm.system.records.defaults.len == 0
	assert rs_text(mut vm, '(define a (record-constructor-descriptor p))
	 (define b (record-constructor-descriptor p))
	 (define c ((record-constructor a) 20 22))
	 (list (eq? a b) (p-x c) (p-y c) (p-x (make-p 42)))') == '(#t 20 22 #<unspecified>)'
	assert vm.system.records.defaults.len == 1
	assert rs_text(mut vm, '(define-record-type child (parent p) (fields z))
	 (define r (make-child 20 21 22)) (list (p-x r) (p-y r) (child-z r))') == '(20 21 22)'
}

fn test_record_body_collection_auxiliary_shadowing_and_malformed_forms() {
	mut vm := new()
	assert rs_text(mut vm, '(let () (define (get) (p-x (make-p 42)))
	 0 (begin (define-record-type p (fields x))) (get))') == '42'
	assert rs_text(mut vm, '(define-syntax build-record (syntax-rules () ((_ name)
	  (define-record-type name (fields (mutable x))))))
	 (let ((fields 1) (mutable 2) (protocol 3))
	  (let () (build-record t) (t-x (make-t 42))))') == '42'
	for source in ['(let ((fields 1)) (define-record-type t (fields x)) 0)',
		'(define-record-type t (fields x) (fields y))',
		'(define-record-type t (parent p) (parent-rtd #f #f))', '(define-record-type t (sealed 1))',
		'(define-record-type t (opaque (not #f)))', '(define-record-type t (protocol #f))',
		'(define-record-type (t ctor) (fields x))', '(define-record-type t (fields (mutable x getter)))',
		'(define-record-type t (fields (immutable x get set)))', '(define-record-type t (fields x x))',
		'(define-record-type (t t p?) (fields x))', '(define-record-type t (nongenerative 1))',
		'(define-record-type t (fields x . y))',
		'(let () (define make-t +) (define-record-type t (fields x)))',
		'(define-record-type bad (parent-rtd (record-type-descriptor p) (record-constructor-descriptor p)))'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
		assert rs_text(mut vm, '(+ 20 22)') == '42'
	}
}

fn test_record_imported_type_names_and_exported_macros_keep_descriptor_identity() {
	mut vm := new()
	assert rs_text(mut vm, '(define-library (rec one)
	 (export (rename hidden first) make-hidden hidden-x descriptor)
	 (import (scheme base) (rnrs records syntactic))
	 (begin (define-record-type hidden (fields x))
	  (define (descriptor) (record-type-descriptor hidden))))
	 (define-library (rec two)
	 (export (rename hidden second) make-hidden hidden-x descriptor)
	 (import (scheme base) (rnrs records syntactic))
	 (begin (define-record-type hidden (fields x))
	  (define (descriptor) (record-type-descriptor hidden))))
	 (import (prefix (rec one) a:) (prefix (rec two) b:))
	 (define-record-type child (parent a:first) (fields y))
	 (list (eq? (a:descriptor) (b:descriptor))
	  (eq? (record-type-descriptor a:first) (a:descriptor))
	  (a:hidden-x (make-child 20 22)) (child-y (make-child 20 22)))') == '(#f #t 20 22)'
}

fn test_record_alt_frontend_r6_call_tuple_grammar_and_descriptor_queries() {
	mut vm := new()
	assert write(vm.eval_alt('define-record-type(p,fields(mutable(x),y))\nr:=make-p(20,22)\n[p-x(r),p-y(r),record-type-name(record-type-descriptor(p))]') or { panic(err) }) or { panic(err) } == '#(20 22 p)'
}

fn test_record_shorthand_case_folding_nested_macro_contexts_and_private_library_origins() {
	mut vm := new()
	assert rs_text(mut vm, '(define-syntax MiXeD (syntax-rules () ((_ output)
  (begin (define-record-type HiDdEn (fields VaLuE))
   (define(output x)(HIDDEN-VALUE(MAKE-HIDDEN x)))))))
  (mixed Read) (READ 42)') == '42'
	assert rs_text(mut vm, '(define-syntax outer (syntax-rules () ((_ out)
   (begin (define-record-type hidden (fields x))
    (define-syntax inner (syntax-rules () ((_ getter)
      (define(getter n)(hidden-x(make-hidden n))))))
    (inner out)))))
  (outer one) (outer two) (list (one 20)(two 22))') == '(20 22)'
	assert rs_text(mut vm, '(define-library (record private-macro)
  (export publish) (import (scheme base) (rnrs records syntactic))
  (begin (define-syntax publish (syntax-rules () ((_ output)
   (begin (define-record-type hidden (fields x))
    (define(output n)(hidden-x(make-hidden n)))))))))
  (import (record private-macro))
  (publish one) (publish two) (list(one 20)(two 22))') == '(20 22)'
	assert rs_text(mut vm, '(let ((hidden-x (lambda(x)0)) (make-hidden(lambda(x)0)))
  (let-syntax ((build(syntax-rules () ((_ result)
   (let ()(define-record-type hidden(fields x))
    (define result(hidden-x(make-hidden 42))) result)))))
   (build answer)))') == '42'
}

fn test_record_selected_library_catalogs_are_exact_and_keep_pristine_procedure_identities() {
	procedural := 'make-record-type-descriptor record-type-descriptor? make-record-constructor-descriptor record-constructor record-predicate record-accessor record-mutator'
	inspection := 'record? record-rtd record-type-name record-type-parent record-type-uid record-type-generative? record-type-sealed? record-type-opaque? record-type-field-names record-field-mutable?'
	syntax := 'define-record-type record-type-descriptor record-constructor-descriptor fields mutable immutable parent protocol sealed opaque nongenerative parent-rtd'
	assert record_library_exports('procedural') == procedural
	assert record_library_exports('inspection') == inspection
	assert record_library_exports('syntactic') == syntax
	mut vm := new()
	mut original := map[string]Value{}
	for name in (procedural + ' ' + inspection).split(' ') {
		original[name] = vm.lookup(name) or { panic(err) }
		vm.define(name, integer(0)) or { panic(err) }
	}
	vm.eval('(import(prefix(rnrs records procedural)p:)(prefix(vile records inspection)i:)
  (prefix(vile records syntactic)s:))') or { panic(err) }
	for group in [procedural, inspection] {
		prefix := if group == procedural { 'p:' } else { 'i:' }
		for name in group.split(' ') {
			assert eqv(vm.lookup(prefix + name) or { panic(err) }, original[name] or { panic('missing original record procedure') })
		}
	}
	assert rs_text(mut vm, '(s:define-record-type t(s:fields x))
  (list(t-x(make-t 42))(i:record-type-name(s:record-type-descriptor t))
   (procedure?(p:record-constructor(s:record-constructor-descriptor t))))') == '(42 t #t)'
}

fn test_r6_record_declarations_work_through_include_cond_expand_and_repeated_macro_templates() {
	mut vm := new()
	assert rs_text(mut vm, '(define-syntax many (syntax-rules () ((_ (name value) ...)
   (begin (define-record-type name(fields x)) ...))))
  (many (a 1)(b 2)) (list(a-x(make-a 20))(b-x(make-b 22)))') == '(20 22)'
	assert rs_text(mut vm, '(let ()
  (cond-expand(vile(begin(define-record-type t(fields x))))(else 0))
  (t-x(make-t 42)))') == '42'
	root := os.join_path(os.temp_dir(), 'vile-record-include-${os.getpid()}')
	os.mkdir_all(root) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'record.scm')
	os.write_file(path, '(define-record-type included(fields x))') or { panic(err) }
	assert rs_text(mut vm, '(include "${path}") (included-x(make-included 42))') == '42'
}
