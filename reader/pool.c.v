module reader

import arena

$if gcboehm ? {
	#flag -I @VEXEROOT/thirdparty/libgc/include
	#include <gc.h>
}

fn C.GC_malloc_atomic(size uint) voidptr

// CellPool owns a contiguous base allocation of pointer-free immutable cells.
// No views escape while parsing: links and pending values contain IDs, so growth
// may relocate storage. After publication the entire arena is read-only.
struct CellPool {
mut:
	data &Cell = unsafe { nil }
	len  int
	cap  int
}

fn new_cell_pool(capacity int) CellPool {
	return CellPool{
		data: allocate_cells(cell_allocation_bytes(capacity))
		cap:  capacity
	}
}

fn cell_allocation_bytes(capacity int) int {
	if capacity <= 0 || capacity > max_int / int(sizeof(Cell)) {
		panic('reader cell arena exceeds addressable length')
	}
	return capacity * int(sizeof(Cell))
}

// This is the sole allocation path. All callers bound capacity by NodeId and
// initialize reserved cells before publishing any Document or following a link.
fn (mut p CellPool) resize(capacity int) {
	bytes := cell_allocation_bytes(capacity)
	if p.data == unsafe { nil } {
		p.data = allocate_cells(bytes)
	} else {
		// This is the original base pointer, with no aliases into its payload.
		// realloc_data preserves atomic Boehm blocks and the active allocator.
		unsafe { p.data = &Cell(realloc_data(&u8(p.data), p.cap * int(sizeof(Cell)), bytes)) }
	}
	p.cap = capacity
}

@[inline]
fn (mut p CellPool) ensure_cap(required int) {
	if required <= p.cap { return }
	mut capacity := if p.cap < 64 { 64 } else { p.cap }
	for capacity < required {
		increment := capacity
		if capacity > 2147483647 - increment {
			capacity = required
			break
		}
		capacity += increment
	}
	p.resize(capacity)
}

fn allocate_cells(bytes int) &Cell {
	$if !prealloc {
		$if gcboehm ? {
			// Cells contain only tags, offsets and IDs. They can never retain a
			// GC object, even when the default runtime disables general noscan
			// optimizations. The arena header retains this base allocation.
			if arena.budget_active() {
				return unsafe { &Cell(malloc_noscan(bytes)) }
			}
			data := unsafe { &Cell(C.GC_malloc_atomic(uint(bytes))) }
			if data == unsafe { nil } { panic('reader cell arena allocation failed') }
			return data
		}
	}
	// Keep other collectors, manual memory management and preallocation on
	// their matching allocator; never pass their pointers to a Boehm routine.
	return unsafe { &Cell(malloc_noscan(bytes)) }
}

// Caller has pushed its lexical standard arena. Avoid direct Boehm allocation
// here: these temporary cells must be released with that explicit owner.
fn new_scratch_cell_pool(capacity int) CellPool {
	return CellPool{ data: unsafe { &Cell(malloc_noscan(cell_allocation_bytes(capacity))) }, cap: capacity }
}
