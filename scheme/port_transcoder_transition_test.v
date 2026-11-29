module scheme

import os
import rand

fn test_combined_transcoder_raised_error_frontier_cannot_be_undone_by_pending_cr() {
	path := os.join_path(os.vtmp_dir(), 'vile-transcoded-error-' + rand.ulid())
	defer { os.rm(path) or {} }
	os.write_file_array(path, [u8(13), 255, 66, 67]) or { panic(err.msg()) }
	mut vm := new()
	p := vm.open_file_input_output_port(path,
		no_create:   true
		no_truncate: true
		transcoder:  transcoder_value(.utf8, .lf, .raise)
	) or { panic(err.msg()) }
	if _ := vm.read_char(p) {
		assert false
	}
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `\n`
	port_put_string(mut vm, [p, string_value('X')]) or { panic(err.msg()) }
	assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `C`
	vm.close_port(p) or { panic(err.msg()) }
	assert (os.read_bytes(path) or { panic(err.msg()) }) == [u8(13), 255, 88, 67]
}

fn test_combined_transcoder_utf16_framing_can_refill_inside_utf8_scalar_without_losing_raw_boundary() {
	path := os.join_path(os.vtmp_dir(), 'vile-transcoded-frame-' + rand.ulid())
	defer { os.rm(path) or {} }
	mut vm := new()
	for count in [1, 10000] {
		text := 'λअ😀'.repeat(count)
		bytes := transcode_text('"' + text + '" REST', .utf16, .none, .raise) or { panic(err.msg()) }
		os.write_file_array(path, bytes.bytevector_pointer().bytes) or { panic(err.msg()) }
		p := vm.open_file_input_output_port(path,
			no_create:   true
			no_truncate: true
			buffer_mode: .none
			transcoder:  transcoder_value(.utf16, .none, .raise)
		) or { panic(err.msg()) }
		assert (vm.read(p) or { panic(err.msg()) }).text() == text
		group := combined_transcoded_resource(p)
		assert group.boundaries.spans.len <= 8
		port_put_string(mut vm, [p, string_value('X')]) or { panic(err.msg()) }
		assert (vm.read_char(p) or { panic(err.msg()) }).whole() == `R`
		vm.close_port(p) or { panic(err.msg()) }
		expected := transcode_text('"' + text + '"XREST', .utf16, .none, .raise) or { panic(err.msg()) }
		assert (os.read_bytes(path) or { panic(err.msg()) }) == expected.bytevector_pointer().bytes
	}
}
