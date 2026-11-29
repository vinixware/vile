module scheme

import arena
import encoding.hex
import os
import rand

struct CombinedTextOracle {
	name       string
	initial    string
	final      string
	operations string
	put        string
	next       string
	codec      CodecKind
	eol        EolStyle
	mode       ErrorHandlingMode
}

fn combined_text_directory() string {
	path := os.join_path(os.vtmp_dir(), 'vile-combined-text-' + rand.ulid())
	os.mkdir_all(path) or { panic(err.msg()) }
	return path
}

fn combined_text_put(mut vm VM, p Value, text string) ! {
	port_put_string(mut vm, [p, string_value(text)])!
}

fn test_combined_text_native_byte_boundary_oracles_in_all_buffer_modes() {
	root := combined_text_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	rows := [
		CombinedTextOracle{ name: 'utf8_equal_width_peek', initial: 'cebb4243', final: 'cea94243', operations: 'p', put: 'Ω', next: 'B', codec: .utf8, eol: .none, mode: .raise },
		CombinedTextOracle{ name: 'utf8_read_then_write', initial: 'cebb4243', final: 'cebb5843', operations: 'r', put: 'X', next: 'C', codec: .utf8, eol: .none, mode: .raise },
		CombinedTextOracle{ name: 'byte_overwrite_not_character_splice', initial: 'cebb4243', final: '58bb4243', operations: 'p', put: 'X', next: '', codec: .utf8, eol: .none, mode: .raise },
		CombinedTextOracle{ name: 'utf16_be_bom_peek', initial: 'feff004100420043', final: 'feff005a00420043', operations: 'p', put: 'Z', next: 'B', codec: .utf16, eol: .none, mode: .raise },
		CombinedTextOracle{ name: 'utf16_le_bom_read_write', initial: 'fffe410042004300', final: 'fffe41005a004300', operations: 'r', put: 'Z', next: 'C', codec: .utf16, eol: .none, mode: .raise },
		CombinedTextOracle{ name: 'utf16_le_bom_write_first', initial: 'fffe410042004300', final: 'fffe5a0042004300', operations: '', put: 'Z', next: 'B', codec: .utf16, eol: .none, mode: .raise },
		CombinedTextOracle{ name: 'utf16_surrogate_scalar', initial: 'feff0041d83dde0000420043', final: 'feff0041d83dde0100420043', operations: 'rp', put: '😁', next: 'B', codec: .utf16, eol: .none, mode: .raise },
		CombinedTextOracle{ name: 'utf16_literal_bom_after_switch', initial: 'feff00410042feff0043', final: 'feff00410058feff0043', operations: 'r', put: 'X', next: '﻿C', codec: .utf16, eol: .none, mode: .raise },
		CombinedTextOracle{ name: 'utf8_bom_existing_control', initial: 'efbbbf4142', final: 'efbbbf5842', operations: 'r', put: 'X', next: 'B', codec: .utf8, eol: .none, mode: .raise },
		CombinedTextOracle{ name: 'crlf_read_boundary', initial: '410d0a4243', final: '410d0a5843', operations: 'rr', put: 'X', next: 'C', codec: .utf8, eol: .lf, mode: .raise },
		CombinedTextOracle{ name: 'crlf_peek_boundary', initial: '410d0a4243', final: '410d0a4243', operations: 'rp', put: '\n', next: 'B', codec: .utf8, eol: .crlf, mode: .raise },
		CombinedTextOracle{ name: 'crnel_utf8_boundary', initial: '410dc2854243', final: '410dc2855843', operations: 'rr', put: 'X', next: 'C', codec: .utf8, eol: .lf, mode: .raise },
		CombinedTextOracle{ name: 'cr_nonLF_queued_scalar', initial: '410dcebb42', final: '410dcea942', operations: 'rr', put: 'Ω', next: 'B', codec: .utf8, eol: .lf, mode: .raise },
		CombinedTextOracle{ name: 'cr_nonLF_peek', initial: '410dcebb42', final: '4158cebb42', operations: 'rp', put: 'X', next: 'λ', codec: .utf8, eol: .lf, mode: .raise },
		CombinedTextOracle{ name: 'CR_at_EOF', initial: '410d', final: '4158', operations: 'rp', put: 'X', next: '', codec: .utf8, eol: .lf, mode: .raise },
		CombinedTextOracle{ name: 'encoded_output_expansion', initial: '41424344', final: '410d0a44', operations: 'r', put: '\n', next: 'D', codec: .utf8, eol: .crlf, mode: .raise },
		CombinedTextOracle{ name: 'ignore_gap_before_peeked_scalar', initial: '41ff4243', final: '41584243', operations: 'rp', put: 'X', next: 'B', codec: .utf8, eol: .none, mode: .ignore },
		CombinedTextOracle{ name: 'ignore_after_emitted_scalar', initial: '41ff4243', final: '41ff4258', operations: 'rr', put: 'X', next: '', codec: .utf8, eol: .none, mode: .ignore },
		CombinedTextOracle{ name: 'CR_ignore_gap_nonLF', initial: '410dff4243', final: '410d584243', operations: 'rr', put: 'X', next: 'B', codec: .utf8, eol: .lf, mode: .ignore },
		CombinedTextOracle{ name: 'CR_ignore_gap_actual_LF', initial: '410dff0a4243', final: '410dff0a5843', operations: 'rr', put: 'X', next: 'C', codec: .utf8, eol: .lf, mode: .ignore },
		CombinedTextOracle{ name: 'replacement_raw_span', initial: '41e2824243', final: '41e2825843', operations: 'rr', put: 'X', next: 'C', codec: .utf8, eol: .none, mode: .replace },
		CombinedTextOracle{ name: 'raise_recovery_raw_boundary', initial: '41e2824243', final: '41e2825843', operations: 're', put: 'X', next: 'C', codec: .utf8, eol: .none, mode: .raise },
		CombinedTextOracle{ name: 'utf16_buffered_valid_unit_after_malformed', initial: 'feffd80000410042', final: 'feffd800005a0042', operations: 'r', put: 'Z', next: 'B', codec: .utf16, eol: .none, mode: .replace },
	]
	for mode in [PortBufferMode.none, .block, .line] {
		for row in rows {
			path := os.join_path(root, row.name)
			initial := hex.decode(row.initial) or { panic(err.msg()) }
			os.write_file_array(path, initial) or { panic(err.msg()) }
			p := vm.open_file_input_output_port(path,
				no_create:   true
				no_truncate: true
				buffer_mode: mode
				transcoder:  transcoder_value(row.codec, row.eol, row.mode)
			) or { panic(err.msg()) }
			for operation in row.operations {
				match operation {
					`p` {
						assert (vm.peek_char(p) or { panic('${row.name}: ${err.msg()}') }).tag == .character
					}
					`r` {
						assert (vm.read_char(p) or { panic('${row.name}: ${err.msg()}') }).tag == .character
					}
					`e` {
						if _ := vm.read_char(p) {
							assert false, row.name
						}
					}
					else {
						assert false
					}
				}
			}
			combined_text_put(mut vm, p, row.put) or { panic('${row.name}: ${err.msg()}') }
			for ch in row.next.runes() {
				assert (vm.read_char(p) or { panic('${row.name}: ${err.msg()}') }).whole() == ch, row.name
			}
			if row.name == 'CR_at_EOF' || row.name == 'ignore_after_emitted_scalar' {
				assert (vm.read_char(p) or { panic(err.msg()) }).tag == .eof
			}
			assert !(vm.port_has_position(p) or { panic(err.msg()) })
			vm.close_port(p) or { panic(err.msg()) }
			expected := hex.decode(row.final) or { panic(err.msg()) }
			assert (os.read_bytes(path) or { panic(err.msg()) }) == expected, '${row.name}: ${mode}'
		}
	}
}

fn test_combined_text_header_begins_at_attachment_origin_and_preserves_closed_halves() {
	root := combined_text_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	for input_closed in [false, true] {
		path := os.join_path(root, '${input_closed}.bin')
		os.write_file_array(path, [u8(88), 255, 254, 65, 0, 66, 0]) or { panic(err.msg()) }
		binary := vm.open_file_input_output_port(path, no_create: true, no_truncate: true) or { panic(err.msg()) }
		assert (vm.read_u8(binary) or { panic(err.msg()) }).whole() == 88
		if input_closed { vm.close_input_port(binary) or { panic(err.msg()) } }
		p := vm.transcoded_port(binary, transcoder_value(.utf16, .none, .raise)) or { panic(err.msg()) }
		assert binary.input_pointer().closed && binary.output_pointer().closed
		assert p.input_pointer().closed == input_closed
		combined_text_put(mut vm, p, 'Z') or { panic(err.msg()) }
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.read_bytes(path) or { panic(err.msg()) }) == [u8(88), 255, 254, 90, 0, 66, 0]
	}
}

fn test_combined_text_native_half_close_both_orders_and_gc_root_retargeting() {
	root := combined_text_directory()
	defer { os.rmdir_all(root) or {} }
	for input_first in [false, true] {
		mut vm := new()
		path := os.join_path(root, '${input_first}.bin')
		os.write_file(path, 'λABC') or { panic(err.msg()) }
		p := vm.open_file_input_output_port(path,
			no_create:   true
			no_truncate: true
			transcoder:  transcoder_value(.utf8, .none, .raise)
		) or { panic(err.msg()) }
		group := combined_transcoded_resource(p)
		assert voidptr(group.file.input) == voidptr(group)
		assert voidptr(group.file.output) == voidptr(&group.output.raw)
		assert (vm.peek_char(p) or { panic(err.msg()) }).whole() == `λ`
		vm.define('p', p) or { panic(err.msg()) }
		gc_collect()
		if input_first {
			vm.close_input_port(p) or { panic(err.msg()) }
			combined_text_put(mut vm, p, 'Ω') or { panic(err.msg()) }
		} else {
			combined_text_put(mut vm, p, 'Ω') or { panic(err.msg()) }
			vm.close_output_port(p) or { panic(err.msg()) }
			assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `A`
		}
		vm.close_port(p) or { panic(err.msg()) }
		assert !group.file.stream.file.is_opened
		assert (os.read_file(path) or { panic(err.msg()) }) == 'ΩABC'
	}
}

fn test_combined_text_steady_shared_ascii_reuses_buffers_and_boundary_storage() {
	root := combined_text_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'steady')
	os.write_file(path, 'AB'.repeat(10000)) or { panic(err.msg()) }
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	p := vm.open_file_input_output_port(path,
		no_create:   true
		no_truncate: true
		transcoder:  transcoder_value(.utf8, .none, .raise)
	) or { panic(err.msg()) }
	args := [p, string_value('X')]
	for _ in 0 .. 16 {
		assert (vm.read_char(p) or { panic(err.msg()) }).tag == .character
		port_put_string(mut vm, args) or { panic(err.msg()) }
	}
	before := region.used()
	for _ in 0 .. 1000 {
		assert (vm.read_char(p) or { panic(err.msg()) }).tag == .character
		port_put_string(mut vm, args) or { panic(err.msg()) }
	}
	assert region.used() == before, 'steady mixed I/O allocated ${region.used() - before} bytes'
	vm.close_port(p) or { panic(err.msg()) }
}

@[heap]
struct CombinedTextHost {
	input string
mut:
	offset        int
	reads         int
	bytes         []u8
	writes        int
	fail_on_write int
	flushes       int
}

fn (mut host CombinedTextHost) read(mut destination []u8) !int {
	host.reads++
	count := int_min(destination.len, host.input.len - host.offset)
	if count > 0 { unsafe { vmemcpy(destination.data, host.input.str + host.offset, count) } }
	host.offset += count
	return count
}

fn (mut host CombinedTextHost) write(bytes []u8) !int {
	host.writes++
	if host.writes == host.fail_on_write { return failure('injected duplex write failure') }
	count := int_min(2, bytes.len)
	host.bytes << bytes[..count]
	return count
}

fn (mut host CombinedTextHost) flush() ! { host.flushes++ }

fn test_combined_text_host_independent_rx_survives_failed_output_halfclose_and_final_flush_retries() {
	mut vm := new()
	mut host := &CombinedTextHost{ input: 'λRX', fail_on_write: 2 }
	binary := vm.input_output_port(host, host, binary: true, read_size: 1) or { panic(err.msg()) }
	p := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	assert host.reads == 0 && host.writes == 0 && host.flushes == 0
	if _ := combined_text_put(mut vm, p, 'abcde') {
		assert false
	}
	assert host.bytes.bytestr() == 'ab'
	host.fail_on_write = 3
	if _ := vm.close_output_port(p) {
		assert false
	}
	assert p.output_pointer().closed && !p.input_pointer().closed
	assert host.writes == 3
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	assert host.writes == 3
	vm.close_input_port(p) or { panic(err.msg()) }
	assert host.bytes.bytestr() == 'abcde' && host.flushes == 1
	assert host.reads == 2
}

fn test_combined_text_host_ownership_validation_preserves_raw_alias_and_cached_rx() {
	mut vm := new()
	mut foreign := new()
	mut host := &CombinedTextHost{ input: 'λRX' }
	binary := vm.input_output_port(host, host, binary: true, read_size: 1) or { panic(err.msg()) }
	for options in [integer(1), boolean(false), codec_value(.utf8)] {
		if _ := vm.transcoded_port(binary, options) {
			assert false
		}
	}
	if _ := foreign.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) {
		assert false
	}
	binary.output_pointer().busy = true
	if _ := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) {
		assert false
	}
	binary.output_pointer().busy = false
	assert !binary.input_pointer().closed && !binary.output_pointer().closed
	assert (vm.peek_u8(binary) or { panic(err.msg()) }).whole() == 0xce
	reads := host.reads
	p := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	assert host.reads == reads && host.writes == 0
	assert (vm.peek_char(p) or { panic(err.msg()) }).whole() == `λ`
	combined_text_put(mut vm, p, 'X') or { panic(err.msg()) }
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `λ`
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `R`
	assert host.bytes.bytestr() == 'X'
	vm.close_port(p) or { panic(err.msg()) }
}
