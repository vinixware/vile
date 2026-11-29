module scheme

import io

@[heap]
struct SyntaxChunkReader {
	data  []u8
	chunk int
mut:
	position int
}

fn (mut r SyntaxChunkReader) read(mut destination []u8) !int {
	if r.position == r.data.len { return io.Eof{} }
	count := int_min(destination.len, int_min(r.chunk, r.data.len - r.position))
	copy(mut destination[..count], r.data[r.position..r.position + count])
	r.position += count
	return count
}

fn test_syntax_quote_abbreviation_works_with_transformers_with_syntax_and_vile() {
	mut vm := new()
	value := vm.eval("(define-syntax double (lambda (stx) (syntax-case stx () ((_ x) #'(+ x x))))) (double 21)") or { panic(err) }
	assert value.as_integer() or { panic(err) } == 42
	assert (vm.eval("(syntax->datum (with-syntax ((x #'42)) #'x))") or { panic(err) }).as_integer() or { panic(err) } == 42
	assert (vm.eval_alt("syntax->datum(#'42)") or { panic(err) }).as_integer() or { panic(err) } == 42
}

fn test_syntax_abbreviation_port_framing_handles_every_prefix_split_and_leaves_next_datum() {
	source := "#'42 99 #`(a #,b #,@c) #'last"
	for chunk in [1, 2, 3, 7] {
		mut vm := new()
		mut bytes := &SyntaxChunkReader{ data: source.bytes(), chunk: chunk }
		input := vm.input_port(bytes, read_size: 1) or { panic(err) }
		for expected in ['(syntax 42)', '99', '(quasisyntax (a (unsyntax b) (unsyntax-splicing c)))',
			'(syntax last)'] {
			assert write(vm.read(input) or { panic(err) }) or { panic(err) } == expected
		}
		assert (vm.read(input) or { panic(err) }).tag == .eof
	}
}

fn test_syntax_abbreviation_port_prefix_eof_cleans_reader_state() {
	for source in ["#'", '#`', '#,', '#,@'] {
		mut vm := new()
		mut bytes := &SyntaxChunkReader{ data: source.bytes(), chunk: 1 }
		input := vm.input_port(bytes, read_size: 1) or { panic(err) }
		if _ := vm.read(input) {
			assert false, source
		} else {
			assert err.msg().len > 0
		}
		assert !input.input_pointer().busy && input.input_pointer().mark == -1
	}
}
