module scheme

fn test_source_labelled_data_sharing_cycles_and_bytevector_values() {
	mut vm := new()
	value := vm.eval("(define data '(#1=(leaf . #1#) #1#))
  (list (eq? (car data) (cadr data)) (eq? (car data) (cdr (car data))))") or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(#t #t)'
	assert write(vm.eval('#1=#(#1#)') or { panic(err.msg()) }) or { panic(err.msg()) } == '#0=#(#0#)'
	assert vm.eval('#u8(0 #e1.0 #x41 255 2/2 1+0i)') or { panic(err.msg()) }.bytevector_items() or { panic(err.msg()) } == [
		u8(0),
		1,
		65,
		255,
		1,
		1,
	]
	assert vm.eval('#vu8(65 66)') or { panic(err.msg()) }.bytevector_items() or { panic(err.msg()) } == [
		u8(65),
		66,
	]
	if _ := vm.eval('(bytevector-u8-set! #u8(1) 0 42)') {
		assert false
	}
	for source in ['#u8(256)', '#vu8(-1)', '#u8(1.0)', '#u8(1/2)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
	}
	if _ := vm.eval('\n#u8(1 256)') {
		assert false
	} else {
		assert err is EvalError, err.msg()
		if err is EvalError {
			assert err.line == 2 && err.column == 7, err.msg()
		}
	}
}

fn test_source_empty_escaped_nul_names_and_definition_site_hygiene() {
	mut vm := new()
	private := '\x00123.4/private'
	vm.bind_global(private, integer(99))
	assert vm.eval(r'(define |\x0;123.4/private| 42) |\x0;123.4/private|') or { panic(err.msg()) }.whole() == 42
	vm.define(r'|\x0;123.4/private|', integer(43)) or { panic(err.msg()) }
	assert vm.lookup(r'|\x0;123.4/private|') or { panic(err.msg()) }.whole() == 43
	// A variable reference in the macro must preserve its definition-site binding.
	vm.eval(r'(define-syntax get-private (syntax-rules () ((_ ) |\x0;123.4/private|)))') or { panic(err.msg()) }
	assert vm.eval(r'(let ((|\x0;123.4/private| 44)) (get-private))') or { panic(err.msg()) }.whole() == 43
	assert vm.global_lookup(private) or { panic(err.msg()) }.whole() == 99
	assert vm.eval('(define || 7) ||') or { panic(err.msg()) }.whole() == 7
	assert write(vm.eval('((lambda || ||) 1 2 3)') or { panic(err.msg()) }) or { panic(err.msg()) } == '(1 2 3)'
	assert vm.eval('((lambda (||) ||) 42)') or { panic(err.msg()) }.whole() == 42
	assert vm.eval("'||") or { panic(err.msg()) }.text() == ''
}

fn test_source_directives_unicode_fold_and_keyword_case_are_consistent() {
	mut vm := new()
	assert vm.eval('(define Straße 42) STRASSE') or { panic(err.msg()) }.whole() == 42
	value := vm.eval('#!no-fold-case (define Straße 20) (define STRASSE 22) (list Straße STRASSE)') or { panic(err.msg()) }
	assert write(value) or { panic(err.msg()) } == '(20 22)'
	if _ := vm.eval('#!no-fold-case (IF #t 1 2)') {
		assert false
	}
	assert vm.eval('#!r6rs (IF #t 42 0)') or { panic(err.msg()) }.whole() == 42
	assert vm.eval('(infinite? +inf.0)') or { panic(err.msg()) }.is_true()
	assert vm.eval('(nan? +nan.0)') or { panic(err.msg()) }.is_true()
}

fn test_shared_mutable_scalar_labels_survive_write_shared_and_direct_frame_decode() {
	mut vm := new()
	data := vm.eval('\'(#1="same" #1# #2=#u8(0 255) #2#)') or { panic(err.msg()) }
	text := write_shared(data) or { panic(err.msg()) }
	assert text == '(#0=\"same\" #0# #1=#u8(0 255) #1#)', text
	input := vm.open_input_string(text) or { panic(err.msg()) }
	parsed := vm.read(input) or { panic(err.msg()) }
	vm.define('parsed', parsed) or { panic(err.msg()) }
	assert write(vm.eval('(list (eq? (car parsed) (cadr parsed)) (eq? (caddr parsed) (car (cdddr parsed))))') or { panic(err.msg()) }) or { panic(err.msg()) } == '(#t #t)'
	vm.eval('(string-set! (car parsed) 0 #\\x) (bytevector-u8-set! (caddr parsed) 0 42)') or { panic(err.msg()) }
	assert write(vm.eval('(list (cadr parsed) (car (cdddr parsed)))') or { panic(err.msg()) }) or { panic(err.msg()) } == '(\"xame\" #u8(42 255))'
}
