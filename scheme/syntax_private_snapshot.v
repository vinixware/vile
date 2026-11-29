module scheme

// Published runs and rows never change. The compiler-only latest index is not
// reachable from a syntax context; it is discarded with compilation borrows.
struct SyntaxPrivateRow {
	name    string
	binding SyntaxBinding
	deleted bool
}

struct SyntaxPrivateRun {
	rows map[string]&SyntaxPrivateRow
}

struct SyntaxPrivateSnapshot {
	runs []&SyntaxPrivateRun
}

struct SyntaxPrivateCache {
mut:
	latest   map[string]&SyntaxPrivateRow
	snapshot &SyntaxPrivateSnapshot = unsafe { nil }
}

fn (snapshot &SyntaxPrivateSnapshot) binding(name string) ?SyntaxBinding {
	for run in snapshot.runs {
		if isnil(run) { continue }
		if row := run.rows[name] {
			if row.deleted { return none }
			return row.binding
		}
	}
	return none
}

// Like carrying a binary counter, each occupied level represents an older
// batch. Merge the new carry over it; ascending levels stay newest-first.
fn append_syntax_private_row(mut runs []&SyntaxPrivateRun, row &SyntaxPrivateRow) {
	mut carry := &SyntaxPrivateRun{
		rows: {
			row.name: row
		}
	}
	mut level := 0
	for level < runs.len && !isnil(runs[level]) {
		older := runs[level]
		mut merged := map[string]&SyntaxPrivateRow{}
		capacity := older.rows.len + carry.rows.len
		if u64(capacity) <= u64(~u32(0)) { merged.reserve(u32(capacity)) }
		for _, value in older.rows { merged[value.name] = value }
		for _, value in carry.rows { merged[value.name] = value }
		carry = &SyntaxPrivateRun{ rows: merged }
		runs[level] = unsafe { nil }
		level++
	}
	if level == runs.len { runs << carry } else { runs[level] = carry }
}

fn (mut cache SyntaxPrivateCache) changed(name string, binding SyntaxBinding) bool {
	if prior := cache.latest[name] {
		return prior.deleted || !same_syntax_transport(prior.binding, binding)
	}
	return true
}

fn (mut cache SyntaxPrivateCache) retain(name string, binding SyntaxBinding, mut runs []&SyntaxPrivateRun) ! {
	detached := freeze_syntax_binding(binding)!
	if !cache.changed(name, detached) { return }
	// Unlike map iteration, the compiler label index borrows its spelling.
	// Own it once for the row and all maps that reference that row.
	key := name.clone()
	row := &SyntaxPrivateRow{ name: key, binding: own_context_binding(detached, key)! }
	cache.latest[name] = row
	append_syntax_private_row(mut runs, row)
}

fn (mut b Builder) capture_private_syntax_bindings() !&SyntaxPrivateSnapshot {
	if isnil(b.code.generated) { return unsafe { nil } }
	mut generated := b.code.generated
	generated.prepare_binding_labels()
	if generated.aliases.len == 0 && generated.globals.len == 0 && (isnil(b.code.procedural) || isnil(b.code.procedural.private_cache)) {
		return unsafe { nil }
	}
	mut metadata := b.code.procedural_syntax()
	if isnil(metadata.private_cache) { metadata.private_cache = &SyntaxPrivateCache{} }
	mut cache := metadata.private_cache
	mut committed := false
	// A later invalid binding can fail after earlier rows were staged. Never let
	// a recovered compiler compare against rows absent from its published root.
	defer { if !committed { metadata.private_cache = unsafe { nil } } }
	// Build a private candidate array. Runs and older published arrays stay immutable.
	mut runs := if isnil(cache.snapshot) {
		[]&SyntaxPrivateRun{}
	} else {
		cache.snapshot.runs.clone()
	}
	before := cache.latest.len
	mut changes := false
	for name in generated.alias_labels {
		if name in generated.globals { continue }
		binding := b.freeze_resolved_syntax_binding(name)!
		if cache.changed(name, binding) {
			cache.retain(name, binding, mut runs)!
			changes = true
		}
	}
	for name in generated.global_labels {
		binding := freeze_syntax_binding(b.global_syntax_binding(name))!
		if cache.changed(name, binding) {
			cache.retain(name, binding, mut runs)!
			changes = true
		}
	}
	// Direct host preparations can remove keys too. Tombstones reveal the base
	// map again without making older contexts observe a future deletion.
	for _, prior in cache.latest {
		if prior.deleted || prior.name in generated.aliases || prior.name in generated.globals {
			continue
		}
		row := &SyntaxPrivateRow{ name: prior.name, deleted: true }
		cache.latest[prior.name] = row
		append_syntax_private_row(mut runs, row)
		changes = true
	}
	if !changes && !isnil(cache.snapshot) {
		committed = true
		return cache.snapshot
	}
	if before == 0 && !changes {
		committed = true
		return unsafe { nil }
	}
	snapshot := &SyntaxPrivateSnapshot{ runs: runs }
	cache.snapshot = snapshot
	committed = true
	return snapshot
}
