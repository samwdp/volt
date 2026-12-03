# Graph Report - odin  (2026-12-02)

## Corpus Check
- 80 files · ~158,562 words
- Verdict: corpus is large enough that graph structure adds value.

## Summary
- 998 nodes · 3117 edges · 44 communities (41 shown, 3 thin omitted)
- Extraction: 79% EXTRACTED · 21% INFERRED · 0% AMBIGUOUS · INFERRED: 654 edges (avg confidence: 0.8)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `25c6997c`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- parser.c
- subtree.h
- TSNode
- wasm_store.c
- TSLanguage
- TSTree
- TSPoint
- lexer.c
- TSQueryCursor
- query.c
- ols.json
- ts_query__analyze_patterns
- reusable_node.h
- tree.c
- api.h
- TSQueryMatch
- odinfmt.json
- ts_query__parse_pattern
- array.h
- Rust → Odin parity audit (2026-11-28)
- Flip rehearsal gate (#113)
- TSRange
- CaptureQuantifiers
- B. ACP buffer sections, navigation and output
- build.ps1
- Odin toolchain (pinned)
- tree_cursor.c
- ICU Parts
- acp_agent.ps1
- volt_webview_linux.c
- assets/browser/README.md
- dap_adapter.ps1
- forceinline
- TSInputEdit
- build.sh
- ts_query__pattern_map_insert
- dap_adapter.py
- build.sh script

## God Nodes (most connected - your core abstractions)
1. `TSLanguage` - 69 edges
2. `TSNode` - 68 edges
3. `TSParser` - 51 edges
4. `ts_parser__recover()` - 40 edges
5. `ts_query_cursor__advance()` - 34 edges
6. `ts_parser__advance()` - 33 edges
7. `TSTreeCursor` - 31 edges
8. `ts_parser__lex()` - 31 edges
9. `ts_query__parse_pattern()` - 31 edges
10. `TSQuery` - 30 edges

## Surprising Connections (you probably didn't know these)
- `stream_advance()` --calls--> `ts_decode_utf8()`  [INFERRED]
  vendor/tree-sitter/src/query.c → vendor/tree-sitter/src/unicode.h
- `ts_lexer__get_lookahead()` --calls--> `decode`  [INFERRED]
  vendor/tree-sitter/src/lexer.c → vendor/tree-sitter/include/tree_sitter/api.h
- `ts_language_copy()` --calls--> `atomic_inc()`  [INFERRED]
  vendor/tree-sitter/src/language.c → vendor/tree-sitter/src/atomic.h
- `ts_language_current_context_id()` --calls--> `atomic_inc()`  [INFERRED]
  vendor/tree-sitter/src/language.c → vendor/tree-sitter/src/atomic.h
- `ts_subtree_retain()` --calls--> `atomic_inc()`  [INFERRED]
  vendor/tree-sitter/src/subtree.c → vendor/tree-sitter/src/atomic.h

## Import Cycles
- None detected.

## Communities (44 total, 3 thin omitted)

### Community 0 - "parser.c"
Cohesion: 0.06
Nodes (127): ErrorComparison, ErrorStatus, Stack, StackCallback, StackHead, StackLink, StackNode, StackNodeArray (+119 more)

### Community 1 - "subtree.h"
Cohesion: 0.06
Nodes (113): ExternalScannerState, Iterator, IteratorComparison, MutableSubtreeArray, SubtreeHeapData, TSRangeArray, Length, Subtree (+105 more)

### Community 2 - "TSNode"
Cohesion: 0.09
Nodes (79): NodeChildIterator, QueryState, TSNode, context, id, tree, Length, Subtree (+71 more)

### Community 3 - "wasm_store.c"
Cohesion: 0.07
Nodes (75): StringData, TSWasmEngine, TSWasmError, TSWasmLanguage, TSWasmStore, atomic_dec(), atomic_inc(), TSLexer (+67 more)

### Community 4 - "TSLanguage"
Cohesion: 0.08
Nodes (67): LookaheadIterator, TSFieldMapEntry, TSSymbolMetadata, TSSymbolType, TSUnparseableLanguage, TSLanguage, TSLanguageMetadata, major_version (+59 more)

### Community 5 - "TSTree"
Cohesion: 0.21
Nodes (13): TSTree, ts_language_current_context_id(), TSInputEncoding, ts_parser_parse_string(), ts_parser_parse_string_encoding(), ts_subtree_pool_delete(), ts_subtree_pool_new(), Subtree (+5 more)

### Community 6 - "TSPoint"
Cohesion: 0.22
Nodes (16): TSPoint, column, row, ts_range_edit(), ts_string_input_read(), point_add(), point_eq(), point_gt() (+8 more)

### Community 7 - "lexer.c"
Cohesion: 0.11
Nodes (31): Lexer, TSDecodeFunction, TSInputEncoding, TSInput, decode, encoding, payload, Length (+23 more)

### Community 8 - "TSQueryCursor"
Cohesion: 0.13
Nodes (28): CaptureList, CaptureListPool, QueryStateList, TSQueryCursor, capture_list_pool_acquire(), capture_list_pool_delete(), capture_list_pool_get_mut(), capture_list_pool_is_empty() (+20 more)

### Community 9 - "query.c"
Cohesion: 0.12
Nodes (31): AnalysisSubgraphNode, SymbolTable, TSQuery, analysis_subgraph_node__compare(), TSFieldId, capture_list_pool_reset(), query_step__remove_capture(), symbol_table_delete() (+23 more)

### Community 10 - "ols.json"
Cohesion: 0.08
Nodes (23): checker_args, collections, completion_exclude_attributes, enable_checker_only_saved, enable_completion_matching, enable_completions, enable_diagnostics, enable_document_highlights (+15 more)

### Community 11 - "ts_query__analyze_patterns"
Cohesion: 0.15
Nodes (24): AnalysisState, AnalysisStateEntry, AnalysisStateSet, AnalysisSubgraphArray, QueryAnalysis, StatePredecessorMap, analysis_state__compare(), analysis_state__has_supertype() (+16 more)

### Community 12 - "reusable_node.h"
Cohesion: 0.38
Nodes (10): ReusableNode, Subtree, reusable_node_advance_past_leaf(), reusable_node_byte_offset(), reusable_node_clear(), reusable_node_delete(), reusable_node_descend(), reusable_node_new() (+2 more)

### Community 13 - "tree.c"
Cohesion: 0.17
Nodes (7): HANDLE, TSCharacterRange, set_contains(), Subtree, ts_tree_cursor_current_subtree(), _ts_dup(), ts_tree_print_dot_graph()

### Community 14 - "api.h"
Cohesion: 0.12
Nodes (16): TSQueryPredicateStepType, TSParseOptions, payload, TSParseState, current_byte_offset, has_error, payload, TSQueryCursorOptions (+8 more)

### Community 15 - "TSQueryMatch"
Cohesion: 0.25
Nodes (8): TSQueryCapture, index, node, TSQueryMatch, capture_count, captures, id, pattern_index

### Community 16 - "odinfmt.json"
Cohesion: 0.15
Nodes (12): brace_style, character_width, convert_do, indent_cases, inline_single_stmt_case, newline_limit, newline_style, $schema (+4 more)

### Community 17 - "ts_query__parse_pattern"
Cohesion: 0.29
Nodes (19): QueryStep, Stream, TSQueryError, capture_quantifiers_delete(), capture_quantifiers_new(), query_step__add_capture(), query_step__new(), stream_advance() (+11 more)

### Community 18 - "array.h"
Cohesion: 0.21
Nodes (7): ReduceAction, ReduceActionSet, _array__assign(), _array__grow(), _array__reserve(), _array__splice(), ts_reduce_action_set_add()

### Community 19 - "Rust → Odin parity audit (2026-11-28)"
Cohesion: 0.10
Nodes (20): Editing core, Fixed in pass 10: workspaces (missed by the audit), Fixed in pass 11: embedded browser, Fixed in pass 12: missing plugins (each traced in Rust first), Fixed in pass 13: key bindings, Fixed in pass 2: autocomplete and file buffers, Fixed in pass 3: Vim core and typing cost, Fixed in pass 4: panes, dock, ACP, terminal (+12 more)

### Community 20 - "Flip rehearsal gate (#113)"
Cohesion: 0.25
Nodes (7): Environment, Explicit non-goals (this ticket), Flip rehearsal gate (#113), Local Play suite (MUST paths), MUST bar → Play coverage, Real-project flip rehearsal checklist, Verdict

### Community 21 - "TSRange"
Cohesion: 0.33
Nodes (7): TSRange, end_byte, end_point, start_byte, start_point, ts_lexer_included_ranges(), ts_parser_included_ranges()

### Community 22 - "CaptureQuantifiers"
Cohesion: 0.24
Nodes (13): CaptureQuantifiers, TSQuantifier, capture_quantifier_for_id(), capture_quantifiers_add_all(), capture_quantifiers_add_for_id(), capture_quantifiers_clear(), capture_quantifiers_join_all(), capture_quantifiers_mul() (+5 more)

### Community 23 - "B. ACP buffer sections, navigation and output"
Cohesion: 0.06
Nodes (35): A. Cursors, B. ACP buffer sections, navigation and output, C. ACP dock, Constraints for implementors, D. Icon inventory, GAP-001: Text-buffer caret does not change shape between Normal and Insert, GAP-002: ACP input caret ignores the Vim mode, GAP-003: Terminal cursor shape is always a block (+27 more)

### Community 24 - "build.ps1"
Cohesion: 0.57
Nodes (6): Invoke-Odin(), Build-All(), Build-Tree-Sitter(), Build-User-Libraries(), Build-Volt-Exe(), Copy-Runtime-Tree()

### Community 25 - "Odin toolchain (pinned)"
Cohesion: 0.33
Nodes (5): Build and run (from `odin/`), Language server (OLS) and formatting, Layout, Odin toolchain (pinned), Tree-sitter grammars

### Community 26 - "tree_cursor.c"
Cohesion: 0.12
Nodes (42): CursorChildIterator, TreeCursorEntry, TreeCursorStep, TSTreeCursor, context, id, tree, ts_subtree_visible_child_count() (+34 more)

### Community 27 - "ICU Parts"
Cohesion: 0.40
Nodes (4): Contents, ICU Parts, License, Updating ICU

### Community 29 - "volt_webview_linux.c"
Cohesion: 0.08
Nodes (33): gpointer, NSObject, NSString, NSWindow, Page, Volt_Webview, dup_str(), find_page() (+25 more)

### Community 32 - "dap_adapter.ps1"
Cohesion: 0.60
Nodes (3): Respond(), Send-Event(), Send-Message()

### Community 33 - "forceinline"
Cohesion: 0.48
Nodes (7): forceinline, StackIterator, pop_all_callback(), pop_count_callback(), pop_error_callback(), pop_pending_callback(), summarize_stack_callback()

### Community 34 - "TSInputEdit"
Cohesion: 0.29
Nodes (7): TSInputEdit, new_end_byte, new_end_point, old_end_byte, old_end_point, start_byte, start_point

### Community 35 - "build.sh"
Cohesion: 0.50
Nodes (8): build_volt_webview(), copy_sdl(), build.sh script, build_all(), build_tree_sitter(), build_user_libraries(), build_volt_exe(), copy_runtime_tree()

### Community 38 - "ts_query__pattern_map_insert"
Cohesion: 0.50
Nodes (5): PatternEntry, TSSymbol, ts_query_cursor__add_state(), ts_query__pattern_map_insert(), ts_query__pattern_map_search()

### Community 40 - "dap_adapter.py"
Cohesion: 0.60
Nodes (3): event(), respond(), send()

## Knowledge Gaps
- **140 isolated node(s):** `$schema`, `character_width`, `tabs`, `tabs_width`, `newline_limit` (+135 more)
  These have ≤1 connection - possible missing edges or undocumented components.
- **3 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `TSLanguage` connect `TSLanguage` to `parser.c`, `subtree.h`, `wasm_store.c`, `TSTree`, `ts_query__analyze_patterns`, `api.h`, `ts_query__parse_pattern`?**
  _High betweenness centrality (0.064) - this node is a cross-community bridge._
- **Why does `TSNode` connect `TSNode` to `subtree.h`, `TSLanguage`, `TSTree`, `query.c`, `api.h`, `TSQueryMatch`, `tree_cursor.c`?**
  _High betweenness centrality (0.038) - this node is a cross-community bridge._
- **Why does `TSParser` connect `parser.c` to `subtree.h`, `TSTree`, `TSRange`, `api.h`?**
  _High betweenness centrality (0.022) - this node is a cross-community bridge._
- **Are the 30 inferred relationships involving `ts_parser__recover()` (e.g. with `ts_language_actions()` and `ts_language_has_actions()`) actually correct?**
  _`ts_parser__recover()` has 30 INFERRED edges - model-reasoned connections that need verification._
- **What connects `$schema`, `character_width`, `tabs` to the rest of the system?**
  _140 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `parser.c` be split into smaller, more focused modules?**
  _Cohesion score 0.06153100775193798 - nodes in this community are weakly interconnected._
- **Should `subtree.h` be split into smaller, more focused modules?**
  _Cohesion score 0.05625979205241419 - nodes in this community are weakly interconnected._