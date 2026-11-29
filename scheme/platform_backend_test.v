module scheme

import math
import os

fn test_platform_descriptor_roundtrip_readiness_seek_and_atomic_open() {
	path := os.join_path(os.vtmp_dir(), 'vile-platform-roundtrip-${os.getpid()}.bin')
	os.rm(path) or {}
	defer { os.rm(path) or {} }
	fd := file_open_descriptor(path, 0, true) or { panic(err) }
	mut stream := PortFileStream{
		file:            os.File{ fd: fd, is_opened: true }
		raw:             true
		descriptor_only: true
	}
	defer { stream.close() or {} }
	expected := [u8(0x41), 0, 0xce, 0xbb]
	written := file_write_bytes(fd, expected) or { panic(err) }
	assert written == expected.len
	assert file_has_position(fd)
	position := file_port_position(fd, 0, true) or { panic(err) }
	assert position == expected.len
	start := file_port_position(fd, 0, false) or { panic(err) }
	assert start == 0
	mut bytes := []u8{len: 8, init: 0xff}
	$if !windows {
		ready_count := stream.read_ready(mut bytes) or { panic(err) }
		assert ready_count == expected.len
		assert bytes[..ready_count] == expected
		ended := stream.read_ready(mut bytes) or { panic(err) }
		assert ended == 0
		reset := file_port_position(fd, 0, false) or { panic(err) }
		assert reset == 0
	}
	read_count := file_read_bytes(fd, mut bytes) or { panic(err) }
	assert read_count == expected.len
	assert bytes[..read_count] == expected
	stream.close() or { panic(err) }
	$if !windows {
		assert !file_has_position(fd)
	}
	if duplicate := file_open_descriptor(path, 0, true) {
		file_close_descriptor(duplicate) or { panic(err) }
		assert false, 'exclusive creation must reject an existing file'
	} else {
		assert err.code() > 0
	}
	// no-create, no-fail and no-truncate reopen at the start without truncation.
	reopened := file_open_descriptor(path, 7, true) or { panic(err) }
	mut replacement := PortFileStream{
		file:            os.File{ fd: reopened, is_opened: true }
		raw:             true
		descriptor_only: true
	}
	defer { replacement.close() or {} }
	replaced := file_write_bytes(reopened, [u8(`Z`)]) or { panic(err) }
	assert replaced == 1
	replacement.close() or { panic(err) }
	content := os.read_bytes(path) or { panic(err) }
	assert content == [u8(`Z`), 0, 0xce, 0xbb]
}

fn test_platform_descriptor_failures_report_positive_error_codes() {
	// MSVC's default invalid-parameter handler terminates on invalid CRT fds.
	$if windows {
		return
	}
	mut bytes := []u8{len: 1}
	if _ := file_read_bytes(-1, mut bytes) {
		assert false
	} else {
		assert err.code() > 0
	}
	if _ := file_write_bytes(-1, bytes) {
		assert false
	} else {
		assert err.code() > 0
	}
	if _ := file_port_position(-1, 0, false) {
		assert false
	} else {
		assert err.code() > 0
	}
	assert !file_has_position(-1)
	$if !windows {
		mut stream := PortFileStream{ file: os.File{ fd: -1 }, raw: true }
		if _ := stream.read_ready(mut bytes) {
			assert false
		} else {
			assert err.code() > 0
		}
	}
}

fn test_platform_tai_clock_is_finite_and_near_current_utc_when_available() {
	before := utc_seconds()
	if tai := system_tai_seconds() {
		after := utc_seconds()
		assert !math.is_nan(tai)
		assert !math.is_inf(tai, 0)
		// The kernel may not have a configured TAI offset. Both UTC and the
		// current leap-second offset lie well inside this tolerance.
		assert tai >= before - 1.0
		assert tai <= after + 128.0
	}
}
