module scheme

import os
import sync.stdatomic

// ResourceLimitKind identifies a hard host-configured resource quota.
pub enum ResourceLimitKind {
	open_files
	compile_list_live_bytes
	compile_list_total_bytes
	compile_list_allocation
	vm_chunk_bytes
	vm_allocation
}

// ResourceLimitRequest reports a rejected reservation without borrowing VM state.
// It is host control: managed resources close without running Scheme winders.
pub struct ResourceLimitRequest {
	Error
pub:
	kind      ResourceLimitKind
	limit     u64
	used      u64
	requested u64 = 1
}

pub fn (request &ResourceLimitRequest) msg() string {
	return match request.kind {
		.compile_list_live_bytes { 'live compiler list storage exceeds ${request.limit} bytes' }
		.compile_list_total_bytes { 'cumulative compiler list storage exceeds ${request.limit} bytes' }
		.compile_list_allocation { 'compiler list allocation failed' }
		.vm_chunk_bytes { 'VM arena chunk limit exceeded' }
		.vm_allocation { 'VM backing allocation failed' }
		.open_files { 'open file limit exceeded: ${request.used} in use; limit ${request.limit}' }
	}
}

// A configured VM and its owned streams share this small budget, rather than
// keeping the whole VM alive from a descriptor finalizer. Finalizers may release
// reservations concurrently with host evaluation. No budget exists by default.
@[heap]
struct FileResourceBudget {
	limit u64
mut:
	used stdatomic.AtomicVal[u64]
}

fn new_file_resource_budget(limit ?int) &FileResourceBudget {
	if value := limit { return &FileResourceBudget{ limit: u64(value) } }
	return unsafe { nil }
}

fn (mut budget FileResourceBudget) acquire() ! {
	for {
		used := budget.used.load()
		if used >= budget.limit {
			return ResourceLimitRequest{ kind: .open_files, limit: budget.limit, used: used }
		}
		if budget.used.compare_and_swap(used, used + 1) { return }
	}
}

fn (mut budget FileResourceBudget) release() {
	budget.used.sub(1)
}

// This stack guard owns a reservation until a stream adopts it. Construction
// failures release it even before the stream exists, and close any opened file.
struct FileResourceReservation {
mut:
	files &BoundedFiles = unsafe { nil }
	budget    &FileResourceBudget = unsafe { nil }
	stream    &PortFileStream     = unsafe { nil }
	committed bool
}

fn (vm &VM) reserve_file_resource() !FileResourceReservation {
	mut budget := vm.owner.file_budget
	if !isnil(budget) { budget.acquire()! }
	return FileResourceReservation{ budget: budget, files: vm.owner.bounded_files }
}

fn (mut reservation FileResourceReservation) attach(mut stream PortFileStream) {
	stream.file_budget = reservation.budget
	reservation.stream = &stream
	if !isnil(reservation.files) { reservation.files.track(mut stream) }
}

fn (mut reservation FileResourceReservation) commit() {
	reservation.committed = true
}

fn (mut reservation FileResourceReservation) rollback() {
	if reservation.committed { return }
	reservation.committed = true
	if isnil(reservation.stream) {
		if !isnil(reservation.budget) { reservation.budget.release() }
	} else {
		reservation.stream.close() or {}
	}
}

fn (mut stream PortFileStream) release_file_resource() {
	if !isnil(stream.bounded_link) { stream.bounded_link.unlink() }
	mut budget := stream.file_budget
	stream.file_budget = unsafe { nil }
	if !isnil(budget) { budget.release() }
}

// Source readers are transient owned descriptors. Reserve only for the read;
// includes and library initialization can then use the same slot sequentially.
fn (vm &VM) read_source_file(path string) !string {
	mut reservation := vm.reserve_file_resource()!
	defer { reservation.rollback() }
	return os.read_file(path)
}
