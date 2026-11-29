module scheme

// Each layer adds two edges to one child. Both list and vector grammar see
// repeated references to the same subtree.
fn syntax_grammar_diamond(leaf string) string {
	mut body := leaf
	for label in 1 .. 13 {
		head := if label % 2 == 0 { '(' } else { '#(' }
		body = '${head}#${label}=${body} #${label}#)'
	}
	return body
}

fn test_shared_transformer_definition_validates_pattern_template_and_repetition_drivers() {
	mut vm := new()
	pattern := syntax_grammar_diamond('_')
	template := syntax_grammar_diamond('x')
	result := vm.eval("(define-syntax recognize
  (syntax-rules () ((_ ${pattern} ...) 'recognized)))
(define-syntax project
  (syntax-rules () ((_ x ...) #(${template} ...))))
(list (recognize) (project))") or { panic(err) }
	assert write(result) or { panic(err) } == '(recognized #())'
}

fn test_shared_transformer_preserves_duplicate_variables_ellipsis_depth_and_escape_context() {
	mut vm := new()
	for item in [
		['((_ #1=#(x) #1# ...) 1)', 'duplicate syntax-rules pattern variable'],
		['((_ x ...) #(#1=#(x) #(#1# ...)))', 'pattern variable needs more template ellipses'],
		['((_) #(#1=#(...) (... #1#)))', 'misplaced ellipsis'],
	] {
		if _ := vm.eval('(define-syntax invalid (syntax-rules () ${item[0]}))') {
			panic('accepted invalid shared rule ${item[0]}')
		} else {
			assert err.msg().contains(item[1]), err.msg()
		}
	}
}

fn test_shared_transformer_rechecks_nesting_when_an_occurrence_is_deeper() {
	// Visit the shallow copy first. The same one-element vector later sits
	// at nesting 512, where validating its child must exceed the limit.
	mut tree := &SyntaxTree{
		nodes: [SyntaxTreeNode{ kind: .empty_list }, SyntaxTreeNode{ kind: .vector, car: 0, cdr: 1 }]
		elements: [i32(0)]
	}
	mut deep := i32(1)
	for _ in 0 .. 511 {
		tree.elements << deep
		deep = i32(tree.nodes.len)
		tree.nodes << SyntaxTreeNode{ kind: .vector, car: i32(tree.elements.len - 1), cdr: 1 }
	}
	root := i32(tree.nodes.len)
	tree.nodes << SyntaxTreeNode{ kind: .vector, car: i32(tree.elements.len), cdr: 2 }
	tree.elements << [deep, i32(1)]
	if _ := tree.compile_case_pattern(root, map[i32]SyntaxBinding{}) {
		panic('accepted pattern beyond nesting limit')
	} else {
		assert err.msg().contains('syntax pattern nesting limit exceeded')
	}
	if _ := tree.compile_case_template_shape(root, &SyntaxPattern{}) {
		panic('accepted template beyond nesting limit')
	} else {
		assert err.msg().contains('syntax template nesting limit exceeded')
	}
}
