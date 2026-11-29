module scheme

import arena
import reader

struct SyntaxTemplateRegion {
	key      u32
	captures bool
}

struct SyntaxTemplateSharing {
	regions []SyntaxTemplateRegion
	dynamic bool
}

fn template_sharing(tree &SyntaxTree, traits []u8, dynamic_only bool) &SyntaxTemplateSharing {
	mut count := 0
	mut dynamic := false
	for id, node in tree.nodes {
		if node.kind !in [.pair, .vector] { continue }
		for escaped in 0 .. 2 {
			flags := traits[id * 2 + escaped]
			if flags & 16 == 0 || (dynamic_only && flags & 2 == 0) { continue }
			count++
			if flags & 2 != 0 { dynamic = true }
		}
	}
	if count == 0 { return unsafe { nil } }
	mut regions := []SyntaxTemplateRegion{cap: count}
	for id, node in tree.nodes {
		if node.kind !in [.pair, .vector] { continue }
		for escaped in 0 .. 2 {
			flags := traits[id * 2 + escaped]
			if flags & 16 == 0 || (dynamic_only && flags & 2 == 0) { continue }
			regions << SyntaxTemplateRegion{u32(id * 2 + escaped), flags & 2 != 0}
		}
	}
	return &SyntaxTemplateSharing{regions, dynamic}
}

const no_template_memo_key = ~u64(0)

struct SyntaxTemplateSpine[T] {
mut:
	keys     []u64
	previous []T
}

struct SyntaxTemplateMemo[T] {
	storage arena.Arena
	sharing &SyntaxTemplateSharing
mut:
	completed map[u64]T
	paths     map[u64]u32
	path      u32
	next_path u32 = 1
	spines    []&SyntaxTemplateSpine[T]
	depth     int
}

fn new_syntax_template_memo[T](storage arena.Arena, sharing &SyntaxTemplateSharing) &SyntaxTemplateMemo[T] {
	storage.push()
	defer { storage.pop() }
	return &SyntaxTemplateMemo[T]{ storage: storage, sharing: sharing }
}

@[inline]
fn (memo &SyntaxTemplateMemo[T]) key(id i32, escaped bool) u64 {
	region := template_region_key(id, escaped)
	mut low := 0
	mut high := memo.sharing.regions.len
	for low < high {
		middle := low + (high - low) / 2
		if memo.sharing.regions[middle].key < u32(region) { low = middle + 1 } else { high = middle }
	}
	if low == memo.sharing.regions.len || memo.sharing.regions[low].key != u32(region) { return no_template_memo_key }
	coordinate := if memo.sharing.regions[low].captures { memo.path } else { u32(0) }
	return (region << 32) | u64(coordinate)
}

fn (mut memo SyntaxTemplateMemo[T]) keep(key u64, value T) {
	if key == no_template_memo_key { return }
	memo.storage.push()
	defer { memo.storage.pop() }
	memo.completed[key] = value
}

fn (mut memo SyntaxTemplateMemo[T]) enter(index int) !u32 {
	previous := memo.path
	if !memo.sharing.dynamic { return previous }
	key := (u64(previous) << 32) | u64(u32(index))
	if path := memo.paths[key] {
		memo.path = path
		return previous
	}
	if memo.next_path >= u32(2147483647) { return failure('expanded syntax template exceeds supported range') }
	memo.path = memo.next_path
	memo.next_path++
	memo.storage.push()
	defer { memo.storage.pop() }
	memo.paths[key] = memo.path
	return previous
}

fn (mut memo SyntaxTemplateMemo[T]) acquire_spine() &SyntaxTemplateSpine[T] {
	if memo.depth == memo.spines.len {
		memo.add_spine()
	}
	mut spine := memo.spines[memo.depth]
	memo.depth++
	spine.keys.clear()
	spine.previous.clear()
	return spine
}

fn (mut memo SyntaxTemplateMemo[T]) note_spine(mut spine SyntaxTemplateSpine[T], key u64, previous T) {
	memo.storage.push()
	defer { memo.storage.pop() }
	spine.keys << key
	spine.previous << previous
}

// Region traits: ready=1, captures=2, escape removal=4, collected=8, shared=16.
fn (tree &SyntaxTree) template_region_traits(root i32, pattern &SyntaxPattern, storage arena.Arena) !([]u8, []i64) {
	mut traits, mut pending := new_template_analysis(storage, tree.nodes.len)
	template_analysis_push(mut pending, storage, i64(template_region_key(root, false)))
	for pending.len > 0 {
		visit := pending.pop()
		key := if visit < 0 { ~visit } else { visit }
		if traits[key] & 1 != 0 {
			if visit >= 0 { traits[key] |= 16 }
			continue
		}
		id := i32(key >> 1)
		escaped := key & 1 != 0
		node := tree.nodes[id]
		if visit < 0 {
			mut flags := u8(1)
			if node.kind == .pair {
				if !escaped && tree.ellipsis(node.car) {
					flags |= (traits[template_region_key(tree.escaped_template(id)!, true)] & 2) | 4
				} else {
					after := tree.template_region_tail(node.cdr, escaped)
					flags |= (traits[template_region_key(node.car, escaped)] | traits[template_region_key(after, escaped)]) & 6
				}
			} else if node.kind == .vector {
				for i in 0 .. node.cdr {
					flags |= traits[template_region_key(tree.elements[node.car + i], escaped)] & 6
				}
			} else if node.kind == .symbol && node.car in pattern.indices {
				flags |= 2
			}
			traits[key] = flags
			continue
		}
		template_analysis_push(mut pending, storage, ~key)
		if node.kind == .pair {
			if !escaped && tree.ellipsis(node.car) {
				template_analysis_push(mut pending, storage, i64(template_region_key(tree.escaped_template(id)!, true)))
			} else {
				template_analysis_push(mut pending, storage, i64(template_region_key(tree.template_region_tail(node.cdr, escaped), escaped)))
				template_analysis_push(mut pending, storage, i64(template_region_key(node.car, escaped)))
			}
		} else if node.kind == .vector {
			for i in 0 .. node.cdr {
				template_analysis_push(mut pending, storage, i64(template_region_key(tree.elements[node.car + i], escaped)))
			}
		}
	}
	return traits, pending
}

fn (mut memo SyntaxTemplateMemo[T]) add_spine() {
	memo.storage.push()
	defer { memo.storage.pop() }
	memo.spines << &SyntaxTemplateSpine[T]{}
}
