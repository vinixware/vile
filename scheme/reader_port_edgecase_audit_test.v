module scheme

import io
import reader

@[heap]
struct EdgecaseAuditReader {
	text  string
	chunk int
	split int
mut:
	position int
}

fn (mut source EdgecaseAuditReader) read(mut bytes []u8) !int {
	if source.position == source.text.len { return io.Eof{} }
	mut count := int_min(bytes.len, int_min(source.chunk, source.text.len - source.position))
	if source.position < source.split { count = int_min(count, source.split - source.position) }
	unsafe { vmemcpy(bytes.data, source.text.str + source.position, count) }
	source.position += count
	return count
}

fn edgecase_audit_input(mut vm VM, text string, chunk int, split int) Value {
	source := &EdgecaseAuditReader{ text: text, chunk: chunk, split: split }
	return vm.input_port(source, read_size: 17) or { panic(err.msg()) }
}

fn test_dotted_tail_comments_keep_source_port_parity_at_every_input_split() {
	mut vm := new()
	for row in [
		['(a . b #;c)', '(a . b)'],
		['(a . b #;c #;d)', '(a . b)'],
		['(a . b #;#;c d)', '(a . b)'],
		['(a #;discard . #;discard b #;discard)', '(a . b)'],
		['(a . (b . c #;inner) #;outer)', '(a b . c)'],
		['(a . () #;#u8(256))', '(a)'],
		['(a . b #;#1=(ignored . #1#))', '(a . b)'],
	] {
		text := row[0] + ' 91 '
		for chunk in [1, 2, 3, 15, 16, 17, 4096] {
			for split in 0 .. text.len {
				input := edgecase_audit_input(mut vm, text, chunk, split)
				assert write(vm.read(input) or { panic('${text}/${chunk}/${split}: ${err.msg()}') }) or { panic(err.msg()) } == row[1]
				assert vm.read(input) or { panic(err.msg()) }.as_integer() or { panic(err.msg()) } == 91
				assert vm.read(input) or { panic(err.msg()) }.kind() == .eof
			}
		}
	}
}

fn test_dotted_tail_comment_directives_and_label_scopes_survive_all_port_refills() {
	mut vm := new()
	for chunk in [1, 2, 3, 15, 16, 17, 4096] {
		text := '#1=(HEAD . #1# #;#1=(ignored . #1#) #;#!no-fold-case IGNORED) MiXeD '
		for split in 0 .. text.len {
			input := edgecase_audit_input(mut vm, text, chunk, split)
			value := vm.read(input) or { panic('${chunk}/${split}: ${err.msg()}') }
			assert value.tag == .pair && eqv(value, value.pair_pointer().cdr)
			assert value.pair_pointer().car.symbol_name() or { panic(err.msg()) } == 'head'
			assert vm.read(input) or { panic(err.msg()) }.symbol_name() or { panic(err.msg()) } == 'MiXeD'
			assert vm.read(input) or { panic(err.msg()) }.tag == .eof
		}
		for bad in ['#1=(a . #1# #;#2=#1#)', '(a . b #;#1=ignored) #1#'] {
			input := edgecase_audit_input(mut vm, bad, chunk, 0)
			if bad.starts_with('#1=') {
				if _ := vm.read(input) {
					assert false
				} else {
					assert err.msg().contains('undefined datum label')
				}
			} else {
				vm.read(input) or { panic(err.msg()) }
				if _ := vm.read(input) {
					assert false
				} else {
					assert err.msg().contains('undefined datum label')
				}
			}
			assert !input.input_pointer().busy && input.input_pointer().mark == -1
		}
	}
}

fn test_malformed_dotted_tail_comments_do_not_consume_the_next_port_datum() {
	mut vm := new()
	for bad in ['(a . b #;)', '(a . b #;#;c)', '(a . b #;c d)', '(a . b #;#1#)'] {
		text := bad + ' 91 '
		for chunk in [1, 2, 3, 15, 16, 17, 4096] {
			for split in 0 .. text.len {
				input := edgecase_audit_input(mut vm, text, chunk, split)
				if _ := vm.read(input) {
					assert false, bad
				} else {
					assert err is reader.ReadError, err.msg()
					if err is reader.ReadError {
						assert !err.incomplete
					}
				}
				assert !input.input_pointer().busy && input.input_pointer().mark == -1
				assert vm.read(input) or { panic('${text}: ${err.msg()}') }.as_integer() or { panic(err.msg()) } == 91
			}
		}
	}
}
