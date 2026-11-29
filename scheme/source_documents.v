module scheme

import os
import reader

// Additional sources retain their immutable reader arenas. Positive virtual
// ranges translate links without copying cells or growing the reader's arena.
struct SourceDocument {
	doc      &reader.Document
	path     string
	identity string
	base     int
	end      int
	parent   int = -1
}

@[heap]
struct SourceDocuments {
	first         int
	root_identity string
	library_root  string
	graph_seed    u64
mut:
	documents []SourceDocument
	next      int
}

fn (sources &SourceDocuments) find(id reader.NodeId) ?int {
	mut low := 0
	mut high := sources.documents.len
	for low < high {
		middle := low + (high - low) / 2
		if int(id) >= sources.documents[middle].end { low = middle + 1 } else { high = middle }
	}
	if low < sources.documents.len && int(id) >= sources.documents[low].base { return low }
	return none
}

fn (code &Code) source_document(id reader.NodeId) ?int {
	if isnil(code.sources) || int(id) < code.sources.first { return none }
	return code.sources.find(id)
}

fn (code &Code) reader_source(id reader.NodeId) !(&reader.Document, reader.NodeId, int) {
	if !isnil(code.sources) && int(id) >= code.sources.first {
		index := code.sources.find(id) or { return failure('invalid included source node') }
		source := code.sources.documents[index]
		return source.doc, reader.NodeId(int(id) - source.base), source.base
	}
	return &code.doc, id, 0
}

fn source_node(base int, id reader.NodeId) reader.NodeId {
	return if id >= reader.nil_node { reader.NodeId(base + int(id)) } else { id }
}

fn (code &Code) reader_node(id reader.NodeId) !reader.Node {
	doc, local, base := code.reader_source(id)!
	node := doc.arena.node(local)!
	if base == 0 || node.kind != .pair { return node }
	return reader.Node{ ...node, car: source_node(base, node.car), cdr: source_node(base, node.cdr) }
}

fn (code &Code) source_file(id reader.NodeId) string {
	origin := code.source_origin(id)
	if index := code.source_document(origin) { return code.sources.documents[index].path }
	return code.source_path
}

fn (mut code Code) add_source(doc reader.Document, path string, including reader.NodeId) ![]reader.NodeId {
	if isnil(code.sources) {
		code.sources = source_documents(code.doc, code.source_path, '', code.syntax_seed)
	}
	mut sources := code.sources
	parent := code.source_document(code.source_origin(including)) or { -1 }
	identity := os.real_path(path)
	mut ancestor := parent
	for ancestor >= 0 {
		if sources.documents[ancestor].identity == identity {
			return failure('cyclic source inclusion: ${path}')
		}
		ancestor = sources.documents[ancestor].parent
	}
	if sources.root_identity != '' && identity == sources.root_identity {
		return failure('cyclic source inclusion: ${path}')
	}
	if doc.arena.has_labels() { code.enable_datum_graphs() }
	count := doc.arena.len()
	if count > 2147483647 - sources.next {
		return failure('included source exceeds supported node range')
	}
	base := sources.next
	sources.next += count
	sources.documents << SourceDocument{ doc: &reader.Document{ ...doc }, path: path, identity: identity, base: base, end: sources.next, parent: parent }
	mut forms := filled_storage(doc.forms.len, reader.NodeId(0))
	for i, id in doc.forms { container_store_validated(mut forms, i, source_node(base, id)) }
	return forms
}

fn (code &Code) source_failure(id reader.NodeId, cause IError) IError {
	if is_control_transfer(cause) { return cause }
	if cause is EvalError {
		if cause.line > 0 || cause.source_path != '' { return cause }
	}
	node := code.reader_node(code.source_origin(id)) or { return cause }
	return EvalError{ message: cause.msg(), source_path: code.source_file(id), offset: node.start, line: node.line, column: node.column }
}

fn source_documents(doc reader.Document, path string, library_root string, graph_seed u64) &SourceDocuments {
	first := if doc.arena.len() > 0 { doc.arena.len() } else { 1 }
	return &SourceDocuments{
		first:         first
		next:          first
		library_root:  library_root
		graph_seed:    graph_seed
		root_identity: if path == '' {
			''
		} else {
			os.real_path(path)
		}
	}
}

fn (code &Code) source_library_root() string {
	return if isnil(code.sources) { '' } else { code.sources.library_root }
}
