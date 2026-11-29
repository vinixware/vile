module scheme

fn unicode_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err}') }) or { panic(err) }
}

fn test_unicode17_full_casing_folding_and_report_title_errata() {
	mut vm := new()
	for source, expected in {
		'(list (string-upcase "Straße") (string-downcase "ΟΣ") (string-titlecase "who\'s tHERE?"))':                                                        '("STRASSE" "ος" "Who\'s There?")'
		'(list (string-titlecase "r6rs") (string-titlecase "ßeta") (string-upcase "ﬃ") (string-titlecase "ﬃ"))':                                            '("R6rs" "Sseta" "FFI" "Ffi")'
		'(list (string-foldcase "İIıi") (string-foldcase "Ꭰꭰ"))':                                                                                           '("i̇iıi" "ᎠᎠ")'
		'(list (char-upcase #\\ß) (char-titlecase #\\ß) (char-downcase #\\İ) (char-foldcase #\\İ) (char-foldcase #\\ı))':                                   '(#\\ß #\\ß #\\i #\\İ #\\ı)'
		'(list (char-titlecase #\\ǳ) (char-title-case? #\\ǲ) (char-ci=? #\\ς #\\σ) (char-ci=? #\\µ #\\Μ))':                                                 '(#\\ǲ #t #t #t)'
		'(list (char-alphabetic? (integer->char 837)) (char-lower-case? #\\ª) (char-numeric? #\\²) (digit-value #\\²) (digit-value #\\٤))':                 '(#t #t #f #f 4)'
		'(list (eq? (char-general-category #\\a) (string->symbol "Ll")) (char-general-category #\\space) (char-general-category (integer->char 1114111)))': '(#t #!no-fold-case Zs Cn)'
		'(list (string-ci=? "Straße" "STRASSE") (string-ci=? "ς" "Σ") (string-ci=? "ﬃ" "FFI") (string-ci=? "é" "é"))':                                      '(#t #t #t #f)'
		'(list (string-normalize-nfd "é") (string-normalize-nfc "é") (string-normalize-nfkd "Ａﬃ①") (string-normalize-nfkc "Ａﬃ①"))':                       '("é" "é" "Affi1" "Affi1")'
		'(list (string-normalize-nfc "각") (string-normalize-nfd "각") (string-normalize-nfd "À̕"))':                                                        '("각" "각" "À̕")'
		'(list (string-ci<? "s" "ß") (string-ci<=? "ß" "ss") (string-ci>=? "ﬃ" "ffi") (string-ci>? "t" "ß"))':                                              '(#t #t #t #t)'
	} {
		assert unicode_text(mut vm, source) == expected, source
	}
	assert write(vm.eval_alt('string-upcase("Straße")') or { panic(err) }) or { panic(err) } == '"STRASSE"'
}

fn test_unicode_unary_errors_and_variadic_comparisons_validate_all_arguments() {
	mut vm := new()
	for index in 0 .. unicode_native_descriptors.len {
		name := unicode_native_descriptors[index].name
		for source in ['(${name})', '(${name} 1)', '(${name} "x" "y")'] {
			if _ := vm.eval(source) {
				assert false, source
			} else {
				assert err is EvalError
			}
		}
	}
	for source in ['(string-ci=? "a" "b" 1)', '(char-ci<? #\\z #\\a 1)'] {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err is EvalError
		}
	}
	assert unicode_text(mut vm, '(+ 20 22)') == '42'
}

fn test_unicode_pristine_imports_and_continuations_share_runtime_procedures() {
	mut vm := new()
	assert unicode_text(mut vm, '(import (rename (only (scheme char) string-foldcase digit-value) (string-foldcase fold))) (list (fold "Straße") (digit-value #\\٤))') == '("strasse" 4)'
	assert unicode_text(mut vm, '(import (prefix (rnrs unicode) u:)) (u:string-normalize-nfc "é")') == '"é"'
	assert unicode_text(mut vm, '(define original string-upcase) (set! string-upcase #f) (import (prefix (only (vile unicode) string-upcase) p:)) (eq? original p:string-upcase)') == '#t'
	assert unicode_text(mut vm, '(define saved #f) (define result (call/cc (lambda (k) (set! saved k) "Straße"))) (p:string-upcase result)') == '"STRASSE"'
	assert unicode_text(mut vm, '(saved "ﬃ")') == '"FFI"'
}

fn test_unicode_complete_library_catalogs_preserve_pristine_identity_in_both_frontends() {
	mut vm := new()
	unicode_text(mut vm, '(import (prefix (scheme char) ch:) (prefix (vile unicode) vu:) (prefix (rnrs unicode) ru:))')
	chars := (standard_library_export_names('char') or { panic('char catalog absent') }).split(' ')
	unicode := (selected_library_export_names('unicode') or { panic('Unicode catalog absent') }).split(' ')
	assert chars.len == 22 && unicode.len == 29
	for name in chars {
		assert eqv(vm.lookup(name) or { panic(err) }, vm.lookup('ch:' + name) or { panic(err) })
	}
	for name in unicode {
		assert eqv(vm.lookup(name) or { panic(err) }, vm.lookup('vu:' + name) or { panic(err) })
		assert eqv(vm.lookup(name) or { panic(err) }, vm.lookup('ru:' + name) or { panic(err) })
	}
	mut alternate := new()
	assert write(alternate.eval_alt('import(only((vile,unicode),string-upcase,string-normalize-nfc))\nstring-upcase(string-normalize-nfc("é"))') or { panic(err) }) or { panic(err) } == '"É"'
}
