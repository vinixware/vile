module scheme

import arena
import os
import reader
import time

fn k154_review_require(ok bool, message string) {
	if !ok { panic(message) }
}

fn k154_review_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn k154_review_names(value Value) []string {
	items := value.list_items() or { panic(err) }
	mut names := []string{cap: items.len}
	for item in items { names << item.keyword_name() or { panic(err) } }
	return names
}

fn test_k154_review_alt_operator_names_are_atoms_not_definitions_or_implicit_calls() {
	mut vm := new()
	value := vm.eval_alt('list(#:+, #:-, #:*, #:/, #:=, #:<, #:>, #:!, #:||, #:&&)') or { panic(err) }
	k154_review_require(k154_review_names(value) == ['+', '-', '*', '/', '=', '<', '>', '!', '',
		'&&'], 'alt operator keyword names')
	value2 := vm.eval_alt('a := #:|x+y|\nb := #:|a,b|\nlist(a, b, #:|<class>|)') or { panic(err) }
	k154_review_require(k154_review_names(value2) == ['x+y', 'a,b', '<class>'], 'alt escaped punctuation keyword names')
	for source in ['#:a := 1', '#:a = 1', '#:123', '#:-1', '#:+2', '#:1/2', '#:#t', '#:#1=a'] {
		if _ := vm.eval_alt(source) { panic('alt accepted invalid keyword operation: ${source}') }
	}
	k154_review_require(k154_review_eval(mut vm, '(eq? a (symbol->keyword (string->symbol "x+y")))').is_true(), 'alt value survived invalid calls')
}

fn test_k154_review_keyword_discard_labels_and_bytevector_constraints_remain_separate() {
	for source in ['(#;#1=#:ignored #1#)', '(#1=#:kept #:#;#2=x #2#)', '#;#:123 kept', '#;#:#1=x kept',
		'#u8(#:a)', '#u8(#1=#:a #1#)', '#:#1=||'] {
		if _ := reader.read_all(source) { panic('accepted invalid keyword/label scope: ${source}') }
	}
	mut vm := new()
	value := k154_review_eval(mut vm, "'#1=(#;#2=#:ignored #2=#:kept #2# . #1#)")
	first, rest := value.pair_parts() or { panic(err) }
	second, tail := rest.pair_parts() or { panic(err) }
	k154_review_require(first.keyword_name() or { panic(err) } == 'kept', 'discarded label leaked into retained definition')
	k154_review_require(eqv(first, second), 'keyword label alias changed kind/name')
	k154_review_require(eqv(tail, value), 'outer cycle lost keyword leaves')
	printed := write_shared(value) or { panic(err) }
	p := vm.open_input_string(printed) or { panic(err) }
	copy := vm.read(p) or { panic(err) }
	k154_review_require(equal(value, copy), 'shared keyword graph failed to roundtrip')
}

fn test_k154_review_keyword_metadata_survives_included_source_ranges_and_macro_staging() {
	root := os.join_path(os.temp_dir(), 'vile-keyword-review-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(root) or { panic(err) }
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(root, 'first.scm'), "\n\n(define left '#1=(#:left . #1#))\n(define-syntax included-key (syntax-rules () ((_ x) (list #:from-macro x))))") or { panic(err) }
	os.write_file(os.join_path(root, 'second.vile'), 'right := #:|with space|\nresult := included-key(right)') or { panic(err) }
	entry := os.join_path(root, 'main.scm')
	os.write_file(entry, '(include "first.scm" "second.vile")\n(list (eq? left (cdr left)) (car left) result)') or { panic(err) }
	mut vm := new()
	value := vm.eval_file(entry) or { panic(err) }
	text := write(value) or { panic(err) }
	k154_review_require(text == '(#t #:left (#:from-macro #:|with space|))', 'included keyword metadata or staged macro was misbound: ${text}')
	gc_collect()
	text2 := write(k154_review_eval(mut vm, '(included-key (car left))')) or { panic(err) }
	k154_review_require(text2 == '(#:from-macro #:left)', 'included keyword lost storage after compilation')
}

fn test_k154_review_keyword_literals_are_non_identifier_syntax_atoms_with_unusual_names() {
	mut vm := new()
	for name in ['', '123', '...', '_', '\x00source/private', 'A\x00Ω'] {
		key := keyword(name) or { panic(err) }
		vm.define('k154-key', key) or { panic(err) }
		value := k154_review_eval(mut vm, '(list (identifier? k154-key)\n (eq? k154-key (datum->syntax (syntax anchor) k154-key))\n (eq? k154-key (syntax->datum k154-key))\n (equal? (syntax->datum (list k154-key (syntax anchor))) (list k154-key (quote anchor))))')
		text := write(value) or { panic(err) }
		k154_review_require(text == '(#f #t #t #t)', 'keyword treated as identifier/private key: ${text}')
		env := vm.interaction_environment() or { panic(err) }
		result := vm.eval_value(key, env) or { panic(err) }
		k154_review_require(eqv(key, result), 'eval_value rejected exact keyword name')
	}
	value := k154_review_eval(mut vm, '(define-syntax keyword-case\n (lambda (stx) (syntax-case stx ()\n  ((_ #:||) (syntax 11)) ((_ #:|123|) (syntax 12))\n  ((_ #:...) (syntax 13)) ((_ #:_) (syntax 14)) ((_ x) (syntax 15)))))\n (list (keyword-case #:||) (keyword-case #:|123|) (keyword-case #:...)\n  (keyword-case #:_) (keyword-case (quote _)))')
	k154_review_require(write(value) or { panic(err) } == '(11 12 13 14 15)', 'keyword atom/wildcard/ellipsis matching')
}

fn test_k154_review_all_writers_keep_case_directives_outside_keyword_tokens() {
	mut vm := new()
	input := k154_review_eval(mut vm, "'(#:lower #!no-fold-case #:Upper #:|Ω Name| #1=#(#:Same) #1#)")
	for mode in ['plain', 'shared', 'simple'] {
		text := match mode {
			'shared' { write_shared(input) or { panic(err) } }
			'simple' { write_simple(input) or { panic(err) } }
			else { write(input) or { panic(err) } }
		}
		k154_review_require(!text.contains('#:#!'), 'directive inserted after keyword prefix')
		p := vm.open_input_string(text) or { panic(err) }
		copy := vm.read(p) or { panic(err) }
		k154_review_require(equal(input, copy), '${mode} lost keyword spelling: ${text}')
	}
}

fn test_k154_review_custom_keyword_prefix_is_private_but_pending_unicode_name_is_shared() {
	mut vm := new()
	first := k154_review_eval(mut vm, '(define k154-calls 0) (define k154-saved #f) (define k154-buffer #f)\n (define k154-port (make-custom-textual-input-port "keyword-replay"\n  (lambda (b s n) (set! k154-calls (+ k154-calls 1)) (set! k154-buffer b)\n   (string-set! b s (if (= k154-calls 1) #\\# (if (= k154-calls 2) #\\: (if (= k154-calls 3) #\\λ #\\space))))\n   (if (= k154-calls 3) (call/cc (lambda (k) (set! k154-saved k) 1)) 1)) #f #f #f))\n (get-datum k154-port)')
	k154_review_require(first.keyword_name() or { panic(err) } == 'λ', 'first captured keyword name')
	k154_review_eval(mut vm, '(string-set! k154-buffer 0 #\\अ)')
	gc_collect()
	second := k154_review_eval(mut vm, '(k154-saved 1)')
	k154_review_require(second.keyword_name() or { panic(err) } == 'अ', 'replay lost private #: prefix or live wide name')
	k154_review_eval(mut vm, '(string-set! k154-buffer 0 #\\Ω)')
	third := k154_review_eval(mut vm, '(k154-saved 1)')
	k154_review_require(third.keyword_name() or { panic(err) } == 'ω', 'multishot keyword folding or width mutation')
	p := vm.lookup('k154-port') or { panic(err) }
	k154_review_require(!p.input_pointer().busy, 'keyword replay retained busy lease')
	vm.close_port(p) or { panic(err) }
}

fn test_k154_review_custom_keyword_escape_reentry_keeps_winders_and_scalar_cursor() {
	mut vm := new()
	first := k154_review_eval(mut vm, '(define k154-calls 0) (define k154-saved #f) (define k154-leave #f)\n (define k154-buffer #f) (define k154-events (quote ()))\n (define k154-port (make-custom-textual-input-port "keyword-escape"\n  (lambda (b s n) (set! k154-calls (+ k154-calls 1)) (set! k154-buffer b)\n   (string-set! b s (if (= k154-calls 1) #\\# (if (= k154-calls 2) #\\: (if (= k154-calls 3) #\\λ #\\space))))\n   (if (= k154-calls 3)\n    (dynamic-wind (lambda () (set! k154-events (cons (quote before) k154-events)))\n     (lambda () (call/cc (lambda (k) (set! k154-saved k) (k154-leave 17))) 1)\n     (lambda () (set! k154-events (cons (quote after) k154-events)))) 1)) #f #f #f))\n (call/cc (lambda (escape) (set! k154-leave escape) (read k154-port)))')
	k154_review_require(first.as_integer() or { panic(err) } == 17, 'keyword callback failed to escape')
	p := vm.lookup('k154-port') or { panic(err) }
	k154_review_require(!p.input_pointer().busy, 'escaped keyword read retained lease')
	space := vm.read_char(p) or { panic(err) }
	k154_review_require(space.as_character() or { panic(err) } == ` `, 'intervening scalar read did not advance shared cursor')
	k154_review_eval(mut vm, '(string-set! k154-buffer 0 #\\λ)')
	value := k154_review_eval(mut vm, '(k154-saved 1)')
	k154_review_require(value.keyword_name() or { panic(err) } == 'λ', 'resumed keyword frame lost prefix')
	k154_review_require(write(k154_review_eval(mut vm, '(reverse k154-events)')) or { panic(err) } == '(before after before after)', 'keyword callback winder crossings')
	k154_review_require(!p.input_pointer().busy, 'resumed keyword read retained lease')
	vm.close_port(p) or { panic(err) }
}

fn test_k154_review_keyword_payload_lives_in_whole_vm_arena_and_exports_exact_name() {
	for _ in 0 .. 8 {
		mut region := arena.new()
		region.push()
		mut vm := new()
		value := k154_review_eval(mut vm, r'#!no-fold-case #:|Exact\x5c;Name λ|')
		vm.define('key', value) or { panic(err) }
		k154_review_require(k154_review_eval(mut vm, '(eq? key (symbol->keyword (keyword->symbol key)))').is_true(), 'arena keyword conversion')
		gc_collect()
		name := value.keyword_name() or { panic(err) }
		region.pop()
		exported := name.clone()
		region.free()
		k154_review_require(exported == 'Exact\\Name λ', 'keyword payload borrowed reader/scratch bytes')
	}
}
