module scheme

import io

@[heap]
struct ParagraphEdgecaseReader {
	text  string
	chunk int
	split int
mut:
	position int
}

fn (mut source ParagraphEdgecaseReader) read(mut bytes []u8) !int {
	if source.position == source.text.len { return io.Eof{} }
	mut count := int_min(bytes.len, int_min(source.chunk, source.text.len - source.position))
	if source.position < source.split { count = int_min(count, source.split - source.position) }
	unsafe { vmemcpy(bytes.data, source.text.str + source.position, count) }
	source.position += count
	return count
}

fn paragraph_edgecase_input(mut vm VM, text string, chunk int, split int) Value {
	source := &ParagraphEdgecaseReader{ text: text, chunk: chunk, split: split }
	return vm.input_port(source, read_size: 3) or { panic(err.msg()) }
}

fn test_paragraph_separator_terminates_port_comments_at_every_utf8_split() {
	mut vm := new()
	for row in [
		[';λ😀\u2029 42 ', '42'],
		['(a . b ;λ😀\u2029 #;ignored)', '(a . b)'],
		['(#;ignored ;λ😀\u2029 42)', '(42)'],
	] {
		text := row[0] + '91 '
		for chunk in [1, 2, 3, 15, 16, 17, 4096] {
			for split in 0 .. text.len {
				input := paragraph_edgecase_input(mut vm, text, chunk, split)
				assert write(vm.read(input) or { panic('${chunk}/${split}: ${err.msg()}') }) or { panic(err.msg()) } == row[1]
				assert vm.read(input) or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 91
				assert vm.read(input) or { panic(err.msg()) }.tag == .eof
			}
		}
	}
}

fn test_paragraph_comment_boundaries_preserve_byte_columns_without_counting_newlines() {
	mut vm := new()
	prefix := ';λ😀\u2029 42 ;x\u2029 '
	assert prefix.len == 20
	text := prefix + '1/0 91 '
	if _ := vm.eval(text) {
		assert false
	} else {
		assert err is EvalError
		if err is EvalError {
			assert err.offset == 20 && err.line == 1 && err.column == 21
		}
	}
	for chunk in [1, 2, 3, 15, 16, 17, 4096] {
		for split in 0 .. text.len {
			input := paragraph_edgecase_input(mut vm, text, chunk, split)
			assert vm.read(input) or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 42
			if _ := vm.read(input) {
				assert false
			} else {
				assert err is EvalError, err.msg()
				if err is EvalError {
					assert err.offset == 20 && err.line == 1 && err.column == 21, err.msg()
				}
			}
			assert !input.input_pointer().busy && input.input_pointer().mark == -1
			assert vm.read(input) or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 91
		}
	}
}

fn test_paragraph_separator_stays_inside_read_line_data() {
	mut vm := new()
	text := 'first\u2029second\nthird'
	for chunk in [1, 2, 3, 15, 16, 17, 4096] {
		for split in 0 .. text.len {
			input := paragraph_edgecase_input(mut vm, text, chunk, split)
			assert vm.read_line(input) or { panic(err.msg()) }.as_string() or { panic(err.msg()) } == 'first\u2029second'
			assert vm.read_line(input) or { panic(err.msg()) }.as_string() or { panic(err.msg()) } == 'third'
			assert vm.read_line(input) or { panic(err.msg()) }.tag == .eof
		}
	}
}
