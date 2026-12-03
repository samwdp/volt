package treesitter

import "core:strings"
import "core:text/regex"

// Text predicates of a highlight query. tree-sitter parses `(#eq? …)`, `(#match? …)` and
// `(#any-of? …)` but leaves applying them to the caller; without this, upstream queries such as
// `((identifier) @constant (#match? @constant "^[A-Z]"))` would colour every identifier.
// Supported: eq?, not-eq?, match?, not-match?, any-of?, not-any-of? (and the `lua-match?` /
// `vim-match?` / `not-lua-match?` spellings, read as regexes). Directives (`#set!` …) pass;
// `#set!` values are read via `pattern_set_value`.

Predicate_Op :: enum {
	Eq,
	Match,
	Any_Of,
}

Predicate :: struct {
	op:      Predicate_Op,
	negate:  bool,
	capture: u32,
	// `#eq? @a @b` compares two captures.
	other:   i64,
	// Literal argument (eq) or the values (any-of); views into query memory.
	values:  [dynamic]string,
	regex:   regex.Regular_Expression,
	has_regex: bool,
}

Query_Predicate_Step :: struct {
	type:     u32, // 0 done, 1 capture, 2 string
	value_id: u32,
}

// Reads every pattern's predicates for `query` into `out` (caller owns).
load_predicates_into :: proc(rt: ^Runtime, query: Query, out: ^[][dynamic]Predicate) {
	count := int(rt.query_pattern_count(query))
	out^ = make([][dynamic]Predicate, count)
	for pattern in 0 ..< count {
		step_count: u32
		steps := rt.query_predicates_for_pattern(query, u32(pattern), &step_count)
		start := 0
		for i in 0 ..< int(step_count) {
			if steps[i].type != 0 {
				continue
			}
			if p, ok := build_predicate(rt, query, steps[start:i]); ok {
				append(&out^[pattern], p)
			}
			start = i + 1
		}
	}
}

@(private)
load_predicates :: proc(rt: ^Runtime, lang: ^Language) {
	load_predicates_into(rt, lang.query, &lang.predicates)
}

@(private)
build_predicate :: proc(rt: ^Runtime, query: Query, steps: []Query_Predicate_Step) -> (p: Predicate, ok: bool) {
	if len(steps) < 3 || steps[0].type != 2 || steps[1].type != 1 {
		return {}, false
	}
	name := query_string(rt, query, steps[0].value_id)
	p.capture = steps[1].value_id
	p.other = -1
	switch name {
	case "eq?", "not-eq?":
		p.op = .Eq
		p.negate = name == "not-eq?"
		if steps[2].type == 1 {
			p.other = i64(steps[2].value_id)
		} else {
			append(&p.values, query_string(rt, query, steps[2].value_id))
		}
	case "match?", "not-match?", "lua-match?", "vim-match?", "not-lua-match?", "not-vim-match?":
		p.op = .Match
		p.negate = name == "not-match?" || name == "not-lua-match?" || name == "not-vim-match?"
		pattern := query_string(rt, query, steps[2].value_id)
		re, err := regex.create(pattern)
		if err != nil {
			// A pattern this engine cannot read: the predicate holds, as if absent.
			return {}, false
		}
		p.regex = re
		p.has_regex = true
	case "any-of?", "not-any-of?":
		p.op = .Any_Of
		p.negate = name == "not-any-of?"
		for step in steps[2:] {
			if step.type == 2 {
				append(&p.values, query_string(rt, query, step.value_id))
			}
		}
	case:
		return {}, false
	}
	return p, true
}

@(private)
query_string :: proc(rt: ^Runtime, query: Query, id: u32) -> string {
	length: u32
	ptr := rt.query_string_value_for_id(query, id, &length)
	if ptr == nil {
		return ""
	}
	return strings.string_from_ptr(ptr, int(length))
}

// Value of `#set! <key> "value"` on pattern `pattern` (empty when absent).
pattern_set_value :: proc(rt: ^Runtime, query: Query, pattern: u32, key: string) -> string {
	step_count: u32
	steps := rt.query_predicates_for_pattern(query, pattern, &step_count)
	start := 0
	for i in 0 ..< int(step_count) {
		if steps[i].type != 0 {
			continue
		}
		pred := steps[start:i]
		start = i + 1
		// `#set! key "value"` → string, string, string
		if len(pred) < 3 || pred[0].type != 2 || pred[1].type != 2 || pred[2].type != 2 {
			continue
		}
		if query_string(rt, query, pred[0].value_id) != "set!" {
			continue
		}
		if query_string(rt, query, pred[1].value_id) != key {
			continue
		}
		return query_string(rt, query, pred[2].value_id)
	}
	return ""
}

// Whether `match` satisfies its pattern's predicates, reading capture text from `text`.
@(private)
predicates_hold :: proc(rt: ^Runtime, lang: ^Language, match: ^Query_Match, text: string) -> bool {
	return predicates_hold_for(rt, lang.predicates, match, text)
}

predicates_hold_for :: proc(rt: ^Runtime, predicates: [][dynamic]Predicate, match: ^Query_Match, text: string) -> bool {
	if int(match.pattern_index) >= len(predicates) {
		return true
	}
	for &p in predicates[match.pattern_index] {
		subject, found := capture_text(rt, match, p.capture, text)
		if !found {
			continue
		}
		holds := false
		switch p.op {
		case .Eq:
			if p.other >= 0 {
				other, other_found := capture_text(rt, match, u32(p.other), text)
				holds = other_found && other == subject
			} else {
				holds = len(p.values) > 0 && subject == p.values[0]
			}
		case .Match:
			_, holds = regex.match_and_allocate_capture(p.regex, subject, context.temp_allocator)
		case .Any_Of:
			for v in p.values {
				if v == subject {
					holds = true
					break
				}
			}
		}
		if holds == p.negate {
			return false
		}
	}
	return true
}

@(private)
capture_text :: proc(rt: ^Runtime, match: ^Query_Match, capture: u32, text: string) -> (string, bool) {
	for i in 0 ..< int(match.capture_count) {
		c := match.captures[i]
		if c.index == capture {
			start := int(rt.node_start_byte(c.node))
			end := int(rt.node_end_byte(c.node))
			if start <= end && end <= len(text) {
				return text[start:end], true
			}
		}
	}
	return "", false
}

@(private)
free_predicates_list :: proc(predicates: ^[][dynamic]Predicate) {
	for i in 0 ..< len(predicates^) {
		list := &predicates^[i]
		for j in 0 ..< len(list^) {
			p := &list^[j]
			if p.has_regex {
				regex.destroy(p.regex)
			}
			delete(p.values)
		}
		delete(list^)
	}
	delete(predicates^)
	predicates^ = nil
}

@(private)
free_predicates :: proc(lang: ^Language) {
	free_predicates_list(&lang.predicates)
	free_predicates_list(&lang.injection_predicates)
}
