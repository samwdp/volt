# Graph Report - odin  (2026-11-30)

## Corpus Check
- 56 files · ~136,095 words
- Verdict: corpus is large enough that graph structure adds value.

## Summary
- 937 nodes · 3030 edges · 38 communities (36 shown, 2 thin omitted)
- Extraction: 78% EXTRACTED · 22% INFERRED · 0% AMBIGUOUS · INFERRED: 654 edges (avg confidence: 0.8)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `b42fc05a`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- parser.c
- subtree.h
- TSNode
- wasm_store.c
- TSLanguage
- TSPoint
- subtree.c
- lexer.c
- TSQueryCursor
- query.c
- ols.json
- ts_query__parse_pattern
- ts_query__perform_analysis
- tree.c
- api.h
- CaptureQuantifiers
- odinfmt.json
- TSRange
- array.h
- Rust → Odin parity audit (2026-11-28)
- Flip rehearsal gate (#113)
- reusable_node.h
- TSQueryMatch
- B. ACP buffer sections, navigation and output
- build.ps1
- Odin toolchain (pinned)
- ICU Parts
- acp_agent.ps1
- TSQueryPredicateStep
- assets/browser/README.md
- dap_adapter.ps1
- TSLanguageMetadata
- forceinline
- TSInputEdit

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

## Communities (38 total, 2 thin omitted)

### Community 0 - "parser.c"
Cohesion: 0.06
Nodes (132): ErrorComparison, ErrorStatus, Stack, StackCallback, StackHead, StackLink, StackNode, StackNodeArray (+124 more)

### Community 1 - "subtree.h"
Cohesion: 0.05
Nodes (112): CursorChildIterator, Iterator, IteratorComparison, TreeCursorEntry, TreeCursorStep, TSRangeArray, TSTreeCursor, context (+104 more)

### Community 2 - "TSNode"
Cohesion: 0.10
Nodes (71): NodeChildIterator, TSFieldMapEntry, TSNode, context, id, tree, TSTree, ts_language_field_map() (+63 more)

### Community 3 - "wasm_store.c"
Cohesion: 0.07
Nodes (75): StringData, TSWasmEngine, TSWasmError, TSWasmLanguage, TSWasmStore, atomic_dec(), atomic_inc(), TSLexer (+67 more)

### Community 4 - "TSLanguage"
Cohesion: 0.07
Nodes (70): LookaheadIterator, StatePredecessorMap, TSSymbolMetadata, TSSymbolType, TSUnparseableLanguage, TSLanguage, TSLookaheadIterator, TableEntry (+62 more)

### Community 5 - "TSPoint"
Cohesion: 0.23
Nodes (15): TSPoint, column, row, ts_range_edit(), ts_string_input_read(), point_add(), point_eq(), point_gt() (+7 more)

### Community 6 - "subtree.c"
Cohesion: 0.09
Nodes (50): ExternalScannerState, MutableSubtreeArray, SubtreeHeapData, Length, length_is_undefined(), length_min(), length_saturating_sub(), length_sub() (+42 more)

### Community 7 - "lexer.c"
Cohesion: 0.11
Nodes (32): Lexer, TSDecodeFunction, TSInputEncoding, TSInput, decode, encoding, payload, Length (+24 more)

### Community 8 - "TSQueryCursor"
Cohesion: 0.12
Nodes (37): CaptureList, CaptureListPool, QueryState, QueryStateList, TSQueryCursor, point_lte(), capture_list_pool_acquire(), capture_list_pool_delete() (+29 more)

### Community 9 - "query.c"
Cohesion: 0.12
Nodes (32): AnalysisSubgraphNode, SymbolTable, TSQuery, TSQueryCursorOptions, payload, analysis_subgraph_node__compare(), TSFieldId, capture_list_pool_reset() (+24 more)

### Community 10 - "ols.json"
Cohesion: 0.08
Nodes (23): checker_args, collections, completion_exclude_attributes, enable_checker_only_saved, enable_completion_matching, enable_completions, enable_diagnostics, enable_document_highlights (+15 more)

### Community 11 - "ts_query__parse_pattern"
Cohesion: 0.29
Nodes (19): QueryStep, Stream, TSQueryError, capture_quantifiers_delete(), capture_quantifiers_new(), query_step__add_capture(), query_step__new(), stream_advance() (+11 more)

### Community 12 - "ts_query__perform_analysis"
Cohesion: 0.14
Nodes (22): AnalysisState, AnalysisStateEntry, AnalysisStateSet, AnalysisSubgraphArray, PatternEntry, QueryAnalysis, analysis_state__compare(), analysis_state__has_supertype() (+14 more)

### Community 13 - "tree.c"
Cohesion: 0.33
Nodes (5): HANDLE, _ts_dup(), ts_tree_copy(), ts_tree_included_ranges(), ts_tree_print_dot_graph()

### Community 14 - "api.h"
Cohesion: 0.14
Nodes (12): TSCharacterRange, TSParseOptions, payload, TSParseState, current_byte_offset, has_error, payload, TSQueryCursorState (+4 more)

### Community 15 - "CaptureQuantifiers"
Cohesion: 0.24
Nodes (13): CaptureQuantifiers, TSQuantifier, capture_quantifier_for_id(), capture_quantifiers_add_all(), capture_quantifiers_add_for_id(), capture_quantifiers_clear(), capture_quantifiers_join_all(), capture_quantifiers_mul() (+5 more)

### Community 16 - "odinfmt.json"
Cohesion: 0.15
Nodes (12): brace_style, character_width, convert_do, indent_cases, inline_single_stmt_case, newline_limit, newline_style, $schema (+4 more)

### Community 17 - "TSRange"
Cohesion: 0.29
Nodes (7): TSRange, end_byte, end_point, start_byte, start_point, point_gte(), range_within()

### Community 18 - "array.h"
Cohesion: 0.19
Nodes (7): ReduceAction, ReduceActionSet, _array__assign(), _array__grow(), _array__reserve(), _array__splice(), ts_reduce_action_set_add()

### Community 19 - "Rust → Odin parity audit (2026-11-28)"
Cohesion: 0.10
Nodes (19): Editing core, Fixed in pass 10: workspaces (missed by the audit), Fixed in pass 11: embedded browser, Fixed in pass 12: missing plugins (each traced in Rust first), Fixed in pass 13: key bindings, Fixed in pass 2: autocomplete and file buffers, Fixed in pass 3: Vim core and typing cost, Fixed in pass 4: panes, dock, ACP, terminal (+11 more)

### Community 20 - "Flip rehearsal gate (#113)"
Cohesion: 0.25
Nodes (7): Environment, Explicit non-goals (this ticket), Flip rehearsal gate (#113), Local Play suite (MUST paths), MUST bar → Play coverage, Real-project flip rehearsal checklist, Verdict

### Community 21 - "reusable_node.h"
Cohesion: 0.36
Nodes (11): ReusableNode, Subtree, reusable_node_advance(), reusable_node_advance_past_leaf(), reusable_node_byte_offset(), reusable_node_clear(), reusable_node_delete(), reusable_node_descend() (+3 more)

### Community 22 - "TSQueryMatch"
Cohesion: 0.25
Nodes (8): TSQueryCapture, index, node, TSQueryMatch, capture_count, captures, id, pattern_index

### Community 23 - "B. ACP buffer sections, navigation and output"
Cohesion: 0.06
Nodes (34): A. Cursors, B. ACP buffer sections, navigation and output, C. ACP dock, Constraints for implementors, D. Icon inventory, GAP-001: Text-buffer caret does not change shape between Normal and Insert, GAP-002: ACP input caret ignores the Vim mode, GAP-003: Terminal cursor shape is always a block (+26 more)

### Community 24 - "build.ps1"
Cohesion: 0.57
Nodes (6): Build-All(), Build-Tree-Sitter(), Build-User-Libraries(), Build-Volt-Exe(), Copy-Runtime-Tree(), Invoke-Odin()

### Community 25 - "Odin toolchain (pinned)"
Cohesion: 0.33
Nodes (5): Build and run (from `odin/`), Language server (OLS) and formatting, Layout, Odin toolchain (pinned), Tree-sitter grammars

### Community 27 - "ICU Parts"
Cohesion: 0.40
Nodes (4): Contents, ICU Parts, License, Updating ICU

### Community 29 - "TSQueryPredicateStep"
Cohesion: 0.50
Nodes (4): TSQueryPredicateStepType, TSQueryPredicateStep, type, value_id

### Community 32 - "dap_adapter.ps1"
Cohesion: 0.60
Nodes (3): Respond(), Send-Event(), Send-Message()

### Community 33 - "TSLanguageMetadata"
Cohesion: 0.50
Nodes (4): TSLanguageMetadata, major_version, minor_version, patch_version

### Community 34 - "forceinline"
Cohesion: 0.48
Nodes (7): forceinline, StackIterator, pop_all_callback(), pop_count_callback(), pop_error_callback(), pop_pending_callback(), summarize_stack_callback()

### Community 35 - "TSInputEdit"
Cohesion: 0.29
Nodes (7): TSInputEdit, new_end_byte, new_end_point, old_end_byte, old_end_point, start_byte, start_point

## Knowledge Gaps
- **135 isolated node(s):** `$schema`, `character_width`, `tabs`, `tabs_width`, `newline_limit` (+130 more)
  These have ≤1 connection - possible missing edges or undocumented components.
- **2 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `TSLanguage` connect `TSLanguage` to `parser.c`, `subtree.h`, `TSNode`, `wasm_store.c`, `subtree.c`, `ts_query__parse_pattern`, `api.h`?**
  _High betweenness centrality (0.073) - this node is a cross-community bridge._
- **Why does `TSNode` connect `TSNode` to `subtree.h`, `TSLanguage`, `query.c`, `api.h`, `TSQueryMatch`?**
  _High betweenness centrality (0.044) - this node is a cross-community bridge._
- **Why does `TSParser` connect `parser.c` to `api.h`?**
  _High betweenness centrality (0.025) - this node is a cross-community bridge._
- **Are the 30 inferred relationships involving `ts_parser__recover()` (e.g. with `ts_language_actions()` and `ts_language_has_actions()`) actually correct?**
  _`ts_parser__recover()` has 30 INFERRED edges - model-reasoned connections that need verification._
- **What connects `$schema`, `character_width`, `tabs` to the rest of the system?**
  _135 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `parser.c` be split into smaller, more focused modules?**
  _Cohesion score 0.05947705083604534 - nodes in this community are weakly interconnected._
- **Should `subtree.h` be split into smaller, more focused modules?**
  _Cohesion score 0.054179342314935534 - nodes in this community are weakly interconnected._