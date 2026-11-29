module scheme

import arena
import os
import rand

#include <sys/stat.h>

$if macos || ios {
	fn C.mkfifo(&char, u16) i32
} $else {
	fn C.mkfifo(&char, u32) i32
}

fn combined_file_parent_directory() string {
	root := os.join_path(os.vtmp_dir(), 'vile-combined-parent-' + rand.ulid())
	os.mkdir_all(root) or { panic(err.msg()) }
	return root
}

fn test_combined_file_large_direct_write_then_buffered_rewrite_uses_one_cursor() {
	root := combined_file_parent_directory()
	defer { os.rmdir_all(root) or {} }
	mut vm := new()
	initial := '0123456789'.repeat(2000)
	payload := owned_bytevector('Z'.repeat(9000).bytes())
	for mode in [PortBufferMode.none, .block, .line] {
		path := os.join_path(root, '${mode}.bin')
		os.write_file(path, initial) or { panic(err.msg()) }
		p := vm.open_file_input_output_port(path,
			no_create:   true
			no_truncate: true
			buffer_mode: mode
		) or { panic(err.msg()) }
		assert vm.peek_u8(p) or { panic(err.msg()) }.whole() == `0`
		vm.write_bytevector(p, payload, 0, 9000) or { panic(err.msg()) }
		assert vm.port_position(p) or { panic(err.msg()) }.whole() == 9000
		assert vm.read_u8(p) or { panic(err.msg()) }.whole() == `0`
		vm.write_u8(p, `A`) or { panic(err.msg()) }
		assert vm.port_position(p) or { panic(err.msg()) }.whole() == 9002
		assert vm.read_u8(p) or { panic(err.msg()) }.whole() == `2`
		vm.close_port(p) or { panic(err.msg()) }
		assert os.read_file(path) or { panic(err.msg()) } == 'Z'.repeat(9000) + '0A' + initial[9002..]
	}
}

fn combined_file_parent_steady_region(mut vm VM, region &arena.Arena, path string) ! {
	region.push()
	defer { region.pop() }
	p := vm.open_file_input_output_port(path, no_create: true, no_truncate: true)!
	// Warm the independently reused input and pending-output buffers.
	assert vm.peek_u8(p)!.whole() == `e`
	vm.write_u8(p, `Z`)!
	assert vm.read_u8(p)!.whole() == `e`
	before := region.used()
	for _ in 0 .. 200 {
		vm.write_u8(p, `Z`)!
		assert vm.read_u8(p)!.whole() == `e`
	}
	assert region.used() == before
	assert vm.port_position(p)!.whole() == 402
	vm.close_port(p)!
}

fn test_combined_file_steady_direction_switches_reuse_storage_without_heap_work() {
	root := combined_file_parent_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'steady.bin')
	mut vm := new()
	mut region := arena.new()
	defer { region.free() }
	for _ in 0 .. 3 {
		os.write_file(path, 'e'.repeat(2000)) or { panic(err.msg()) }
		combined_file_parent_steady_region(mut vm, &region, path) or { panic(err.msg()) }
		region.reset()
	}
	gc_collect()
	assert vm.active.len == 0
}

fn test_combined_file_opens_one_descriptor_and_releases_it_only_after_last_half() {
	$if windows {
		return
	} $else {
		fd_root := if os.is_dir('/dev/fd') { '/dev/fd' } else { '/proc/self/fd' }
		if !os.is_dir(fd_root) { return }
		root := combined_file_parent_directory()
		defer { os.rmdir_all(root) or {} }
		path := os.join_path(root, 'fd.bin')
		os.write_file(path, 'abcdef') or { panic(err.msg()) }
		mut vm := new()
		gc_collect()
		before := (os.ls(fd_root) or { panic(err.msg()) }).len
		p := vm.open_file_input_output_port(path, no_create: true, no_truncate: true) or { panic(err.msg()) }
		assert (os.ls(fd_root) or { panic(err.msg()) }).len == before + 1
		vm.peek_u8(p) or { panic(err.msg()) }
		vm.close_input_port(p) or { panic(err.msg()) }
		assert (os.ls(fd_root) or { panic(err.msg()) }).len == before + 1
		vm.write_u8(p, `X`) or { panic(err.msg()) }
		vm.close_output_port(p) or { panic(err.msg()) }
		assert (os.ls(fd_root) or { panic(err.msg()) }).len == before
		vm.close_port(p) or { panic(err.msg()) }
		assert (os.ls(fd_root) or { panic(err.msg()) }).len == before
		assert os.read_file(path) or { panic(err.msg()) } == 'Xbcdef'
	}
}

fn test_combined_nonseekable_fifo_readiness_and_rx_do_not_flush_independent_pending_tx() {
	$if windows {
		return
	} $else {
		root := combined_file_parent_directory()
		defer { os.rmdir_all(root) or {} }
		path := os.join_path(root, 'rx-tx.fifo')
		$if macos || ios {
			assert C.mkfifo(&char(path.str), u16(0o600)) == 0
		} $else {
			assert C.mkfifo(&char(path.str), u32(0o600)) == 0
		}
		mut vm := new()
		p := vm.open_file_input_output_port(path,
			no_create:   true
			no_truncate: true
			buffer_mode: .block
		) or { panic(err.msg()) }
		defer { vm.close_port(p) or {} }
		assert !(vm.port_has_position(p) or { panic(err.msg()) })
		assert !(vm.port_has_set_position(p) or { panic(err.msg()) })
		// Seed RX through another descriptor, independently of this port's
		// buffered TX. The O_RDWR owner keeps the FIFO's read end open.
		fd := file_open_output_descriptor(path, 5) or { panic(err.msg()) }
		assert file_write_bytes(fd, 'R'.bytes()) or { panic(err.msg()) } == 1
		file_close_descriptor(fd) or { panic(err.msg()) }
		vm.write_u8(p, `W`) or { panic(err.msg()) }
		assert vm.u8_ready(p) or { panic(err.msg()) }
		assert vm.read_u8(p) or { panic(err.msg()) }.whole() == `R`
		// A readiness query and input read must leave TX buffered. If they
		// flush it, the loopback FIFO would now expose W as another RX byte.
		assert !(vm.u8_ready(p) or { panic(err.msg()) })
		vm.flush_output_port(p) or { panic(err.msg()) }
		assert vm.u8_ready(p) or { panic(err.msg()) }
		assert vm.read_u8(p) or { panic(err.msg()) }.whole() == `W`
	}
}
