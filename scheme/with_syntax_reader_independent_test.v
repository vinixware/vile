module scheme

import io
import reader

// Independent source67 reader/control oracles. Authored, not executed here.
fn review_ws_vm() &VM {
	return new_with_options(Options{ max_steps: 1000000, max_frames: 32, max_expansions: 128 }) or { panic(err.msg()) }
}

fn review_ws_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_independent_with_syntax_body_definitions_have_a_scope_inside_pattern_variables() {
	mut vm := review_ws_vm()
	assert review_ws_text(mut vm, '(with-syntax ((x 1)) (define x 2) x)') == '2'
	assert review_ws_text(mut vm, '(with-syntax ((x 1)) (define (x) 7) (x))') == '7'
}

fn test_independent_with_syntax_rhs_multishot_replay_preserves_completed_inputs_only() {
	mut vm := review_ws_vm()
	assert review_ws_text(mut vm, "
 (define saved #f) (define effects 0)
 (define (run)
  (with-syntax ((a (begin (set! effects (+ effects 1)) #'10))
                (b (call/cc (lambda (k) (set! saved k) #'20)))
                (c (begin (set! effects (+ effects 100)) #'30)))
   (syntax->datum #'(a b c))))
 (define first (run)) (list first effects)") == '((10 20 30) 101)'
	assert review_ws_text(mut vm, "(saved #'22)") == '((10 22 30) 201)'
	assert review_ws_text(mut vm, "(saved #'23)") == '((10 23 30) 301)'
}

fn test_independent_with_syntax_body_continuation_keeps_older_capture_environment() {
	mut vm := review_ws_vm()
	vm.eval('(define saved #f)') or { panic(err.msg()) }
	procedure := vm.eval("(lambda (n) (with-syntax ((x n))
  (call/cc (lambda (k) (set! saved k) #f)) (syntax->datum #'x)))") or { panic(err.msg()) }
	assert (vm.call(procedure, [integer(40)]) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 40
	old := vm.lookup('saved') or { panic(err.msg()) }
	assert (vm.call(procedure, [integer(99)]) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 99
	gc_collect()
	assert (vm.call(old, [boolean(false)]) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 40
	assert (vm.call(old, [boolean(true)]) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 40
}

fn test_independent_with_syntax_rhs_native_transfer_restores_dynamic_extent_and_skips_later_inputs() {
	mut vm := review_ws_vm()
	vm.register('ws-transfer', fn (mut inner VM, args []Value) !Value {
		return inner.call(args[0], [args[1]])
	}) or { panic(err.msg()) }
	assert review_ws_text(mut vm, "
 (define p (make-parameter 0)) (define seen '())
 (define answer
  (call/cc (lambda (exit)
   (parameterize ((p 42))
    (dynamic-wind
     (lambda () (set! seen (cons 'enter seen)))
     (lambda ()
      (with-syntax ((x (ws-transfer exit (p)))
                    (y (error 'unreachable-rhs)))
       (error 'unreachable-body)))
     (lambda () (set! seen (cons 'leave seen))))))))
 (list answer (reverse seen) (p))") == '(42 (enter leave) 0)'
	assert vm.active.len == 0
}

fn test_independent_with_syntax_rhs_and_body_preserve_nearest_loop_control() {
	mut vm := review_ws_vm()
	assert review_ws_text(mut vm, "
 (define seen '())
 (do ((i 0 (+ i 1))) ((= i 5) #f)
  (with-syntax ((x (if (= i 1) (continue) i)))
   (if (= i 3) (break) #f)
   (set! seen (cons (syntax->datum #'x) seen))))
 (reverse seen)") == '(0 2)'
}

fn test_independent_syntax_abbreviations_keep_alt_operand_and_computed_operator_contexts() {
	for source, expected in {
		"#'f":                          '(syntax f)'
		"holder:=#'f":                  '(define holder (syntax f))'
		"f(#'g)":                       '(f (syntax g))'
		"-#'42":                        '(- (syntax 42))'
		"#'{f}":                        '(syntax (begin f))'
		"#'[f]":                        '(syntax #(f))'
		'#,(a+b)':                      '(unsyntax (+ a b))'
		"x if flag {#'f} else {#'g} y": '((if flag (let () (begin (syntax f))) (let () (begin (syntax g)))) x y)'
	} {
		doc := reader.read_alt(source) or { panic('${source}: ${err.msg()}') }
		assert doc.forms.len == 1
		assert doc.arena.write(doc.forms[0]) or { panic(err.msg()) } == expected, source
	}
}

@[heap]
struct ReviewSyntaxByteReader {
	data []u8
mut:
	position int
}

fn (mut input ReviewSyntaxByteReader) read(mut destination []u8) !int {
	if input.position == input.data.len { return io.Eof{} }
	if destination.len == 0 { return 0 }
	destination[0] = input.data[input.position]
	input.position++
	return 1
}

fn test_independent_port_prefixes_cross_nested_comments_and_outer_graph_namespaces_at_chunk_one() {
	mut vm := review_ws_vm()
	input := vm.input_port(&ReviewSyntaxByteReader{ data: "#!no-fold-case #;#'#;discard Gone #'#;skip KePt 99 #,@#;x Y 100".bytes() },
		read_size: 1
	) or { panic(err.msg()) }
	for expected in ['(syntax #!no-fold-case KePt)', '99', '(unsyntax-splicing #!no-fold-case Y)',
		'100'] {
		actual := write(vm.read(input) or { panic(err.msg()) }) or { panic(err.msg()) }
		assert actual == expected
	}
	assert (vm.read(input) or { panic(err.msg()) }).tag == .eof
	graph_input := vm.input_port(&ReviewSyntaxByteReader{ data: "#1=#'(#1#) #;#`(#1=(ignored)) #'after".bytes() },
		read_size: 1
	) or { panic(err.msg()) }
	graph := vm.read(graph_input) or { panic(err.msg()) }
	argument := graph.pair_pointer().cdr.pair_pointer().car
	assert eqv(argument.pair_pointer().car, graph)
	assert write(vm.read(graph_input) or { panic(err.msg()) }) or { panic(err.msg()) } == '(syntax after)'
	assert (vm.read(graph_input) or { panic(err.msg()) }).tag == .eof
}

fn test_independent_port_incomplete_prefix_after_discard_keeps_absolute_location_and_resets_state() {
	for prefix in ["#'", '#`', '#,', '#,@'] {
		mut vm := review_ws_vm()
		source := '0\n ' + prefix + '#;discard'
		input := vm.input_port(&ReviewSyntaxByteReader{ data: source.bytes() }, read_size: 1) or { panic(err.msg()) }
		assert (vm.read(input) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 0
		if _ := vm.read(input) {
			assert false, prefix
		} else {
			assert err is reader.ReadError, err.msg()
			if err is reader.ReadError {
				assert err.incomplete
				assert err.offset == 3 && err.line == 2 && err.column == 2, '${prefix}: offset=${err.offset} line=${err.line} column=${err.column}'
			}
		}
		assert !input.input_pointer().busy && input.input_pointer().mark == -1
		assert (vm.read(input) or { panic(err.msg()) }).tag == .eof
	}
}
