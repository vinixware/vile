module scheme

import arena
import os
import rand

#include <sys/stat.h>

// Same platform declarations as immutable82's actual FIFO fixture.
$if macos || ios {
	fn C.mkfifo(&char, u16) i32
} $else {
	fn C.mkfifo(&char, u32) i32
}

fn cff_review_directory() string {
	root := os.join_path(os.vtmp_dir(), 'vile-combined-file-followup-' + rand.ulid())
	os.mkdir_all(root) or { panic(err.msg()) }
	return root
}

fn cff_review_open(mut vm VM, path string, mode PortBufferMode) Value {
	return vm.open_file_input_output_port(path,
		no_create:   true
		no_truncate: true
		buffer_mode: mode
	) or { panic(err.msg()) }
}

fn cff_review_eval(mut vm VM, code string) string {
	return write(vm.eval(code) or { panic('${code}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn cff_review_fifo(path string) {
	$if !windows {
		$if macos || ios {
			assert C.mkfifo(&char(path.str), u16(0o600)) == 0
		} $else {
			assert C.mkfifo(&char(path.str), u32(0o600)) == 0
		}
	}
}

fn cff_review_seed_fifo(path string, text string) ! {
	fd := file_open_output_descriptor(path, 5)!
	defer { file_close_descriptor(fd) or {} }
	assert file_write_bytes(fd, text.bytes())! == text.len
}

fn cff_review_ready_byte(mut vm VM, p Value, expected u8) ! {
	assert vm.u8_ready(p)!
	assert vm.read_u8(p)!.whole() == expected
}

fn test_cff_review_direct_bulk_into_after_lookahead_keeps_position_through_rewrite_and_half_close() {
	root := cff_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	initial := '0123456789'.repeat(2000)
	for mode in [PortBufferMode.none, .block, .line] {
		path := os.join_path(root, '${mode}.bin')
		os.write_file(path, initial) or { panic(err.msg()) }
		p := cff_review_open(mut vm, path, mode)
		assert (vm.peek_u8(p) or { panic(err.msg()) }).whole() == `0`
		target := owned_bytevector([]u8{len: 9008, init: 0xee})
		assert (vm.read_bytevector_into(p, target, 3, 9003) or { panic(err.msg()) }).whole() == 9000
		bytes := target.bytevector_pointer().bytes
		assert bytes[..3] == [u8(0xee), 0xee, 0xee]
		assert bytes[3..9003] == initial[..9000].bytes()
		assert bytes[9003..] == [u8(0xee), 0xee, 0xee, 0xee, 0xee]
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 9000
		vm.write_bytevector(p, bytevector('XY'.bytes()), 0, 2) or { panic(err.msg()) }
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 9002
		assert (vm.read_bytevector_into(p, target, 0, 4) or { panic(err.msg()) }).whole() == 4
		assert target.bytevector_pointer().bytes[..4] == '2345'.bytes()
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 9006
		vm.close_output_port(p) or { panic(err.msg()) }
		gc_collect()
		vm.set_port_position(p, integer(19998)) or { panic(err.msg()) }
		assert (vm.read_bytevector(p, 2) or { panic(err.msg()) }).bytevector_pointer().bytes == '89'.bytes()
		assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 20000
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.read_file(path) or { panic(err.msg()) }) == initial[..9000] + 'XY' + initial[9002..]
	}
	assert vm.active.len == 0
}

fn test_cff_review_zero_count_into_with_pending_output_does_not_move_shared_cursor() {
	root := cff_review_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	path := os.join_path(root, 'zero.bin')
	os.write_file(path, 'abcdef') or { panic(err.msg()) }
	p := cff_review_open(mut vm, path, .block)
	target := owned_bytevector([u8(11), 22, 33])
	vm.write_bytevector(p, bytevector('XY'.bytes()), 0, 2) or { panic(err.msg()) }
	assert (vm.read_bytevector_into(p, target, 3, 3) or { panic(err.msg()) }).whole() == 0
	assert target.bytevector_pointer().bytes == [u8(11), 22, 33]
	assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 2
	vm.write_u8(p, `Z`) or { panic(err.msg()) }
	assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == `d`
	assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 4
	vm.close_input_port(p) or { panic(err.msg()) }
	assert (vm.port_position(p) or { panic(err.msg()) }).whole() == 4
	vm.set_port_position(p, integer(5)) or { panic(err.msg()) }
	vm.write_u8(p, `Q`) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	assert (os.read_file(path) or { panic(err.msg()) }) == 'XYZdeQ'
}

fn test_cff_review_native_final_close_flush_error_closes_both_directions_and_owned_fd() {
	$if linux {
		if !os.exists('/dev/full') { return }
		mut vm := new()
		for close_input_first in [false, true] {
			p := cff_review_open(mut vm, '/dev/full', .block)
			fd := p.output_pointer().stream.file.fd
			vm.define('cff-p', p) or { panic(err.msg()) }
			vm.write_u8(p, 65) or { panic(err.msg()) }
			if close_input_first { vm.close_input_port(p) or { panic(err.msg()) } }
			if _ := vm.close_port(p) {
				assert false
			}
			assert cff_review_eval(mut vm, '(list (input-port-open? cff-p) (output-port-open? cff-p))') == '(#f #f)'
			if _ := file_port_position(fd, 0, true) {
				assert false
			} else {
				assert err.code() == C.EBADF, err.msg()
			}
			vm.close_input_port(p) or { panic(err.msg()) }
			vm.close_output_port(p) or { panic(err.msg()) }
			vm.close_port(p) or { panic(err.msg()) }
			assert vm.active.len == 0
		}
	}
}

fn test_cff_review_actual_fifo_cached_rx_survives_pending_tx_and_output_half_close_flushes_once() {
	$if windows {
		return
	} $else {
		root := cff_review_directory()
		defer { os.rmdir_all(root) or {} }
		path := os.join_path(root, 'cached.fifo')
		cff_review_fifo(path)
		mut vm := new()
		p := cff_review_open(mut vm, path, .block)
		defer { vm.close_port(p) or {} }
		cff_review_seed_fifo(path, 'AB') or { panic(err.msg()) }
		assert vm.u8_ready(p) or { panic(err.msg()) }
		assert (vm.peek_u8(p) or { panic(err.msg()) }).whole() == `A`
		vm.write_bytevector(p, bytevector('XY'.bytes()), 0, 2) or { panic(err.msg()) }
		cff_review_ready_byte(mut vm, p, `A`) or { panic(err.msg()) }
		cff_review_ready_byte(mut vm, p, `B`) or { panic(err.msg()) }
		assert !(vm.u8_ready(p) or { panic(err.msg()) })
		vm.close_output_port(p) or { panic(err.msg()) }
		cff_review_ready_byte(mut vm, p, `X`) or { panic(err.msg()) }
		vm.close_output_port(p) or { panic(err.msg()) }
		cff_review_ready_byte(mut vm, p, `Y`) or { panic(err.msg()) }
		assert !(vm.u8_ready(p) or { panic(err.msg()) })
		assert !(vm.port_has_position(p) or { panic(err.msg()) })
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_cff_review_actual_fifo_input_half_close_keeps_tx_pending_until_explicit_flush_to_peer() {
	$if windows {
		return
	} $else {
		root := cff_review_directory()
		defer { os.rmdir_all(root) or {} }
		path := os.join_path(root, 'peer.fifo')
		cff_review_fifo(path)
		mut vm := new()
		p := cff_review_open(mut vm, path, .block)
		peer := cff_review_open(mut vm, path, .block)
		defer {
			vm.close_port(p) or {}
			vm.close_port(peer) or {}
		}
		cff_review_seed_fifo(path, 'AB') or { panic(err.msg()) }
		assert vm.u8_ready(p) or { panic(err.msg()) }
		assert (vm.peek_u8(p) or { panic(err.msg()) }).whole() == `A`
		vm.write_u8(p, `W`) or { panic(err.msg()) }
		assert !(vm.port_has_position(p) or { panic(err.msg()) })
		assert !(vm.port_has_set_position(p) or { panic(err.msg()) })
		if _ := vm.port_position(p) {
			assert false
		}
		if _ := vm.set_port_position(p, integer(0)) {
			assert false
		}
		assert !(vm.u8_ready(peer) or { panic(err.msg()) })
		vm.close_input_port(p) or { panic(err.msg()) }
		gc_collect()
		assert !(vm.u8_ready(peer) or { panic(err.msg()) })
		vm.flush_output_port(p) or { panic(err.msg()) }
		cff_review_ready_byte(mut vm, peer, `W`) or { panic(err.msg()) }
		assert !(vm.u8_ready(peer) or { panic(err.msg()) })
		vm.close_port(p) or { panic(err.msg()) }
		vm.close_port(peer) or { panic(err.msg()) }
	}
}

fn test_cff_review_heap_owned_stream_finalizer_is_registered_and_surviving_half_roots_file() {
	root := cff_review_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'heap.bin')
	os.write_file(path, 'abcdef') or { panic(err.msg()) }
	mut vm := new()
	p := cff_review_open(mut vm, path, .block)
	stream := p.output_pointer().stream
	$if gcboehm ? {
		assert C.GC_base(stream) == voidptr(stream)
		mut previous := fn (_object voidptr, _data voidptr) {}
		unsafe { C.GC_register_finalizer_no_order(stream, finalize_port_file, nil, &previous, nil) }
		assert previous == finalize_port_file
	}
	vm.peek_u8(p) or { panic(err.msg()) }
	vm.close_input_port(p) or { panic(err.msg()) }
	gc_collect()
	vm.write_u8(p, `Z`) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	assert (os.read_file(path) or { panic(err.msg()) }) == 'Zbcdef'
	if _ := file_port_position(stream.file.fd, 0, true) {
		assert false
	} else {
		assert err.code() == C.EBADF, err.msg()
	}
}

fn cff_review_caller_region(mut vm VM, region &arena.Arena, path string, input_first bool, initial string) ! {
	region.push()
	defer { region.pop() }
	p := vm.open_file_input_output_port(path, no_create: true, no_truncate: true)!
	defer { vm.close_port(p) or {} }
	stream := p.output_pointer().stream
	assert region.owns(stream)
	$if gcboehm ? {
		assert C.GC_base(stream) != voidptr(stream)
	}
	target := owned_bytevector([]u8{len: 7004, init: 0xee})
	assert vm.peek_u8(p)!.whole() == `0`
	assert vm.read_bytevector_into(p, target, 2, 7002)!.whole() == 7000
	assert target.bytevector_pointer().bytes[2..7002] == initial[..7000].bytes()
	assert vm.port_position(p)!.whole() == 7000
	if input_first {
		vm.close_input_port(p)!
		gc_collect()
		vm.write_u8(p, `Z`)!
	} else {
		vm.close_output_port(p)!
		gc_collect()
		vm.set_port_position(p, integer(2))!
		assert vm.read_u8(p)!.whole() == `2`
	}
	vm.close_port(p)!
	assert !stream.file.is_opened
	assert vm.active.len == 0
}

fn test_cff_review_caller_arena_bulk_reads_and_each_half_close_release_before_reset_with_vm_alive() {
	root := cff_review_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'region.bin')
	initial := '0123456789'.repeat(1200)
	mut vm := new()
	mut region := arena.new()
	defer { region.free() }
	for input_first in [true, false, true, false] {
		os.write_file(path, initial) or { panic(err.msg()) }
		cff_review_caller_region(mut vm, &region, path, input_first, initial) or { panic(err.msg()) }
		assert !region.is_current()
		region.reset()
		assert (os.read_file(path) or { panic(err.msg()) }) == if input_first {
			initial[..7000] + 'Z' + initial[7001..]
		} else {
			initial
		}
	}
	gc_collect()
	assert cff_review_eval(mut vm, '(+ 20 22)') == '42'
}
