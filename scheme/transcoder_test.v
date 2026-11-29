module scheme

fn transcoder_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_codec_transcoder_scalar_options_types_identity_and_printers() {
	mut vm := new()
	assert transcoder_text(mut vm, '(list (latin-1-codec) (utf-8-codec) (utf-16-codec))') == '(#<codec latin1> #<codec utf8> #<codec utf16>)'
	for kind in [CodecKind.latin1, .utf8, .utf16] {
		for eol in [EolStyle.lf, .cr, .crlf, .nel, .crnel, .ls, .none] {
			for mode in [ErrorHandlingMode.ignore, .raise, .replace] {
				value := transcoder_value(kind, eol, mode)
				a, b, c := value.as_transcoder() or { panic(err.msg()) }
				assert a == kind && b == eol && c == mode
				assert value.tag == .transcoder && value.whole() >= 0 && value.whole() < 128
				assert eqv(value, transcoder_value(a, b, c)) && equal(value, transcoder_value(a, b, c))
				assert identity_key_hash(value) == identity_key_hash(transcoder_value(a, b, c))
				assert write(value) or { panic(err.msg()) } == '#<transcoder ${codec_name(kind)} ${eol_name(eol)} ${error_mode_name(mode)}>'
			}
		}
	}
	assert transcoder_text(mut vm, '(let ((t (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode ignore)))) (list (eq? (utf-8-codec) (transcoder-codec t)) (transcoder-eol-style t) (transcoder-error-handling-mode t) (number? t) (procedure? t)))') == '(#t none ignore #f #f)'
	assert transcoder_text(mut vm, '(list (eqv? (utf-8-codec) (utf-8-codec)) (eqv? (utf-8-codec) (utf-16-codec)) (eqv? (native-transcoder) (make-transcoder (utf-8-codec))))') == '(#t #f #t)'
	assert vm.eval('(transcoder-eol-style (make-transcoder (latin-1-codec)))') or { panic(err.msg()) }.text() == eol_name(native_eol())
	assert vm.eval('(transcoder-error-handling-mode (make-transcoder (utf-16-codec)))') or { panic(err.msg()) }.text() == 'replace'
	assert vm.eval('(native-eol-style)') or { panic(err.msg()) }.text() == eol_name(native_eol())
	// Equal immutable options remain portable data across VM boundaries.
	mut other := new()
	assert other.call(other.lookup('transcoder-codec') or { panic(err.msg()) }, [transcoder_value(.utf16, .none, .raise)]) or { panic(err.msg()) }.as_codec() or { panic(err.msg()) } == .utf16
	for value in [integer(0), boolean(false), codec_value(.utf8)] {
		if _, _, _ := value.as_transcoder() {
			assert false
		}
	}
	for raw in [i64(-1), 3, 28, 96, 128, 9223372036854775807] {
		if _, _, _ := (Value{ tag: .transcoder, bits: ValueBits{ whole: raw } }).as_transcoder() {
			assert false, '${raw}'
		}
	}
}

fn test_transcoder_syntax_imports_aliases_shadowing_pristine_identity_and_frontends() {
	mut vm := new()
	assert transcoder_text(mut vm, '(let ((lf 17) (replace 18)) (list (eol-style lf) (error-handling-mode replace)))') == '(lf replace)'
	assert transcoder_text(mut vm, '(let ((eol-style (lambda(x) (+ x 1))) (error-handling-mode (lambda(x) (- x 1)))) (list (eol-style 41) (error-handling-mode 43)))') == '(42 42)'
	assert transcoder_text(mut vm, '(define-syntax options (syntax-rules () ((_) (make-transcoder (utf-8-codec) (eol-style crlf) (error-handling-mode ignore))))) (let ((eol-style 7) (error-handling-mode 8) (crlf 9) (ignore 10)) (options))') == '#<transcoder utf8 crlf ignore>'
	for collection in ['rnrs', 'vile'] {
		vm.eval('(import (prefix (${collection} io ports) t:))') or { panic(err.msg()) }
		for name in transcoder_library_names.split(' ') {
			if name in ['eol-style', 'error-handling-mode'] { continue }
			assert eqv(vm.lookup(name) or { panic(err.msg()) }, vm.lookup('t:${name}') or { panic(err.msg()) }), name
		}
		assert transcoder_text(mut vm, '(t:make-transcoder (t:utf-16-codec) (t:eol-style none) (t:error-handling-mode raise))') == '#<transcoder utf16 none raise>'
	}
	saved := vm.lookup('make-transcoder') or { panic(err.msg()) }
	vm.define('make-transcoder', integer(1)) or { panic(err.msg()) }
	vm.define('eol-style', integer(2)) or { panic(err.msg()) }
	vm.eval('(import (rename (only (rnrs io ports) make-transcoder eol-style) (make-transcoder make-t) (eol-style eol-t)))') or { panic(err.msg()) }
	assert eqv(saved, vm.lookup('make-t') or { panic(err.msg()) })
	assert transcoder_text(mut vm, '(make-t (utf-8-codec) (eol-t none))') == '#<transcoder utf8 none replace>'
	assert transcoder_text(mut vm, '(cond-expand ((library (vile io ports)) 42) (else 0))') == '42'
	mut alt := new()
	alt.define('input-text', string_value('A\nB')) or { panic(err.msg()) }
	assert write(alt.eval_alt('t := make-transcoder(utf-8-codec(), eol-style(crlf), error-handling-mode(replace))\n[transcoder-codec(t),transcoder-eol-style(t),string->bytevector(input-text,t)]') or { panic(err.msg()) }) or { panic(err.msg()) } == '#(#<codec utf8> crlf #u8(65 13 10 66))'
}

fn test_transcoder_bad_arity_domains_literal_names_and_recovery() {
	mut vm := new()
	for descriptor in transcoder_native_descriptors {
		procedure := vm.lookup(descriptor.name) or { panic(err.msg()) }
		if descriptor.name !in ['latin-1-codec', 'utf-8-codec', 'utf-16-codec', 'native-eol-style',
			'native-transcoder'] {
			if _ := vm.call(procedure, []) {
				assert false, descriptor.name
			}
		}
		if _ := vm.call(procedure, []Value{len: 5, init: boolean(false)}) {
			assert false, descriptor.name
		}
	}
	for source in ['(make-transcoder #f)', '(make-transcoder (utf-8-codec) #f)',
		"(make-transcoder (utf-8-codec) 'bogus)", "(make-transcoder (utf-8-codec) 'none #f)",
		"(make-transcoder (utf-8-codec) 'none 'bogus)", '(transcoder-codec (utf-8-codec))',
		'(transcoder-eol-style 0)', '(transcoder-error-handling-mode #f)',
		'(string->bytevector #f (native-transcoder))', '(bytevector->string #f (native-transcoder))',
		'(string->bytevector "A" #f)', '(bytevector->string (bytevector) (utf-8-codec))', '(eol-style)',
		'(eol-style lf cr)', '(eol-style #f)', '(eol-style x)', '(error-handling-mode)',
		'(error-handling-mode 0)', '(error-handling-mode false)', '(error-handling-mode replace ignore)',
		'(import (rnrs io ports (6)))', '(import (rnrs io wrong))'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
	}
	assert transcoder_text(mut vm, '(+ 20 22)') == '42'
	if _ := vm.eval('\n  (eol-style bogus)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 3
		}
	}
	if _ := vm.eval_alt('\n  error-handling-mode(bogus)') {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.line == 2 && err.column == 3
		}
	}
}
