module scheme

import io
import reader

@[heap]
struct ReviewPrefixChunkReader {
	data []u8
mut:
	position int
}

fn (mut source ReviewPrefixChunkReader) read(mut destination []u8) !int {
	if source.position == source.data.len { return io.Eof{} }
	remaining := source.data.len - source.position
	count := if destination.len < remaining { destination.len } else { remaining }
	for i in 0 .. count { destination[i] = source.data[source.position + i] }
	source.position += count
	return count
}

fn test_review_stream_prefix_discards_keep_symbol_case_and_printer_roundtrip() {
	for chunk in [1, 2, 3, 7, 4096] {
		mut vm := new()
		input := vm.input_port(&ReviewPrefixChunkReader{
			data: "#!no-fold-case #;#'#;discard Gone #'#;skip KePt 99 #,@#;x Y 100".bytes()
		}, read_size: chunk) or { panic(err.msg()) }
		for index, expected_name in ['KePt', 'Y'] {
			value := vm.read(input) or { panic('${chunk}: ${err.msg()}') }
			assert value.tag == .pair
			assert value.pair_pointer().car.symbol_name() or { panic(err.msg()) } == if index == 0 {
				'syntax'
			} else {
				'unsyntax-splicing'
			}
			argument := value.pair_pointer().cdr
			assert argument.tag == .pair && argument.pair_pointer().cdr.tag == .nil
			assert argument.pair_pointer().car.symbol_name() or { panic(err.msg()) } == expected_name
			printed := write(value) or { panic(err.msg()) }
			assert printed == if index == 0 {
				'(syntax #!no-fold-case KePt)'
			} else {
				'(unsyntax-splicing #!no-fold-case Y)'
			}
			roundtrip_input := vm.open_input_string(printed) or { panic(err.msg()) }
			roundtrip := vm.read(roundtrip_input) or { panic(err.msg()) }
			assert roundtrip.pair_pointer().cdr.pair_pointer().car.symbol_name() or { panic(err.msg()) } == expected_name
			assert (vm.read(input) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == if index == 0 {
				99
			} else {
				100
			}
		}
		assert (vm.read(input) or { panic(err.msg()) }).tag == .eof
	}
}

fn test_review_stream_prefix_missing_after_discard_preserves_location_and_unlocks() {
	for chunk in [1, 2, 3, 7, 4096] {
		for prefix in ["'", '`', ',', ',@', "#'", '#`', '#,', '#,@'] {
			mut vm := new()
			input := vm.input_port(&ReviewPrefixChunkReader{
				data: ('0\n ' + prefix + '#;discard').bytes()
			}, read_size: chunk) or { panic(err.msg()) }
			assert (vm.read(input) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) } == 0
			if _ := vm.read(input) {
				assert false, '${chunk}: ${prefix}'
			} else {
				assert err is reader.ReadError, err.msg()
				if err is reader.ReadError {
					assert err.incomplete && err.offset == 3 && err.line == 2 && err.column == 2, '${chunk}: ${prefix}: ${err.msg()}'
					assert err.message == 'abbreviation needs a following datum'
				}
			}
			assert !input.input_pointer().busy && input.input_pointer().mark == -1
			assert (vm.read(input) or { panic(err.msg()) }).tag == .eof
		}
	}
}

fn test_review_stream_prefix_outer_cycle_survives_discarded_label_namespace() {
	for chunk in [1, 2, 3, 7, 4096] {
		mut vm := new()
		input := vm.input_port(&ReviewPrefixChunkReader{
			data: "#1=#'(#1#) #;#`(#1=(ignored)) #'after".bytes()
		}, read_size: chunk) or { panic(err.msg()) }
		graph := vm.read(input) or { panic(err.msg()) }
		argument := graph.pair_pointer().cdr.pair_pointer().car
		assert eqv(argument.pair_pointer().car, graph)
		assert write(vm.read(input) or { panic(err.msg()) }) or { panic(err.msg()) } == '(syntax after)'
		assert (vm.read(input) or { panic(err.msg()) }).tag == .eof
	}
}
