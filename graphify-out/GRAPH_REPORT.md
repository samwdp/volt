# Graph Report - odinrewrite  (2026-12-03)

## Corpus Check
- 187 files · ~165,636 words
- Verdict: corpus is large enough that graph structure adds value.

## Summary
- 1744 nodes · 3272 edges · 231 communities (148 shown, 83 thin omitted)
- Extraction: 80% EXTRACTED · 20% INFERRED · 0% AMBIGUOUS · INFERRED: 655 edges (avg confidence: 0.8)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `0a70385d`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- stack.c
- tree_cursor.c
- node.c
- wasm_store.c
- language.c
- subtree.h
- ts_wasm_store_load_language
- lexer.c
- ts_wasm_store__instantiate
- query.c
- ols.json
- ts_query__analyze_patterns
- parser.c
- Create Volt Docs
- TSQueryPredicateStep
- subtree.c
- Odin editor
- ts_query__parse_pattern
- array.h
- ts_query_cursor__capture
- package.json
- ts_parser__recover
- CaptureQuantifiers
- Changelog
- oh-my-githubcopilot (OMG) - Intelligent Multi-Agent Orchestration
- Odin toolchain (pinned)
- wasm_trap_t
- search/index.ts
- compilerOptions
- volt_webview_linux.c
- HomePage.vue
- forceinline
- Copilot instructions for `volt`
- Configuration
- Odin editor
- Build the User Package
- build-index.ts
- DocSearch.vue
- TSQueryCursor
- HelpSearchPage.vue
- ACP Plugin
- Patterns beyond hello
- DAP Plugin
- Edit a User Plugin
- Volt Docs
- odinfmt.json
- Tree-sitter Plugin
- Language
- Browser Plugin
- Oil Plugin
- Snippets Plugin
- Workspace Plugin
- After Scaffolding a Plugin — What Next?
- Plugin Concepts
- search.ts
- Pane Plugin
- User Package Troubleshooting
- build.sh
- Agent skills
- Change Theme and Font
- Add a Language
- Calculator Plugin
- Picker Plugin
- Hot Reload the User Library
- Autocomplete Plugin
- Buffer Plugin
- Compile Plugin
- Hover Plugin
- LSP Plugin
- Markdown Pretty Plugin
- Multicursor Plugin
- Rainbow Parens Plugin
- Show Paren Plugin
- Terminal Plugin
- Workspace Dock Plugin
- ISS-owned-process-lifecycle-spec.md
- Open work (post-cutover)
- api.h
- TSRange
- TSQueryMatch
- build.ps1
- Getting Started
- Builtin Themes
- Change Keybindings
- DB Plugin
- Dotnet Plugin
- Help Plugin
- Interactive Plugin
- Issues Plugin
- Undotree Plugin
- User Packages Overview
- TSInputEdit
- README.md
- Odinrewrite landing review
- Image Plugin
- PDF Plugin
- Builtin Plugin Catalog
- Autocomplete Providers
- dap_adapter.ps1
- dap_adapter.py
- TSInput
- TSLanguageMetadata
- TSNode
- ICU Parts
- Change the Terminal Shell
- acp_agent.ps1
- TSParseState
- TSTreeCursor
- ACP Subagents multiplex into the parent ACP buffer
- Snippets engine in User Library; host owns mode and query primitives
- TSQueryCursorState
- .cursor/skills/commit-volt-docs/SKILL.md
- .cursor/skills/update-volt-docs/SKILL.md
- 0011-odin-c-ffi-boundary.md
- 0012-odin-dark-rewrite-cutover.md
- 0013-odin-play-harness.md
- 0014-webview2-over-com.md
- .cursor/skills/create-volt-docs/SKILL.md
- .cursor/skills/refresh-volt-docs/SKILL.md
- search.md
- env.d.ts
- Browser dock icons
- user/build.sh
- TSInputEncoding
- Length
- Subtree
- TreeCursor
- TSSymbol
- TableEntry
- TSFieldId
- TSLexerMode
- TSStateId
- TSSymbol
- FILE
- TSParseAction
- TSStateId
- TSSymbol
- Length
- Length
- TSLexer
- Length
- Subtree
- TSFieldId
- TSStateId
- TSSymbol
- ReusableNode
- StackVersion
- Subtree
- SubtreeArray
- TableEntry
- TSInputEncoding
- TSLexerMode
- TSParseAction
- TSStateId
- TSSymbol
- TSFieldId
- TSStateId
- TSSymbol
- ReusableNode
- Subtree
- FILE
- Length
- StackVersion
- Subtree
- SubtreeArray
- SubtreePool
- TSStateId
- FILE
- Length
- MutableSubtree
- Subtree
- SubtreeArray
- SubtreePool
- TSStateId
- TSSymbol
- Length
- MutableSubtree
- Subtree
- TSStateId
- TSSymbol
- Subtree
- Length
- TreeCursor
- TSFieldId
- TSSymbol
- Subtree
- TSLexer
- TSStateId
- Volt_Webview
- Volt_Webview
- Cursor and ACP gaps

## God Nodes (most connected - your core abstractions)
1. `TSParser` - 51 edges
2. `ts_parser__recover()` - 38 edges
3. `ts_query_cursor__advance()` - 34 edges
4. `ts_parser__advance()` - 32 edges
5. `ts_query__parse_pattern()` - 31 edges
6. `TSQuery` - 30 edges
7. `TSQueryCursor` - 28 edges
8. `ts_parser__lex()` - 28 edges
9. `ts_subtree_summarize_children()` - 28 edges
10. `ts_subtree_child_count()` - 27 edges

## Surprising Connections (you probably didn't know these)
- `ts_lexer__get_lookahead()` --calls--> `decode`  [INFERRED]
  vendor/tree-sitter/src/lexer.c → vendor/tree-sitter/include/tree_sitter/api.h
- `ts_node_symbol()` --calls--> `ts_language_public_symbol()`  [INFERRED]
  vendor/tree-sitter/src/node.c → vendor/tree-sitter/src/language.c
- `ts_parser__external_scanner_scan()` --calls--> `ts_language_enabled_external_tokens()`  [INFERRED]
  vendor/tree-sitter/src/parser.c → vendor/tree-sitter/src/language.h
- `ts_parser_new()` --calls--> `reusable_node_new()`  [INFERRED]
  vendor/tree-sitter/src/parser.c → vendor/tree-sitter/src/reusable_node.h
- `stream_advance()` --calls--> `ts_decode_utf8()`  [INFERRED]
  vendor/tree-sitter/src/query.c → vendor/tree-sitter/src/unicode.h

## Import Cycles
- None detected.

## Communities (231 total, 83 thin omitted)

### Community 0 - "stack.c"
Cohesion: 0.11
Nodes (47): ts_parser__condense_stack(), ts_parser__version_status(), stack_head_delete(), stack__iter(), stack_node_add_link(), stack_node_new(), stack_node_release(), stack_node_retain() (+39 more)

### Community 1 - "tree_cursor.c"
Cohesion: 0.06
Nodes (75): CursorChildIterator, HANDLE, Iterator, IteratorComparison, iterator_advance(), iterator_ascend(), iterator_compare(), iterator_descend() (+67 more)

### Community 2 - "node.c"
Cohesion: 0.06
Nodes (96): CaptureList, CaptureListPool, NodeChildIterator, ts_range_edit(), ts_language_field_map(), ts_node__alias(), ts_node__child(), ts_node_child_by_field_id() (+88 more)

### Community 3 - "wasm_store.c"
Cohesion: 0.13
Nodes (22): set_contains(), ts_wasm_store__call(), ts_wasm_store__call_lex_function(), ts_wasm_store_call_lex_keyword(), ts_wasm_store_call_lex_main(), ts_wasm_store_call_scanner_create(), ts_wasm_store_call_scanner_deserialize(), ts_wasm_store_call_scanner_destroy() (+14 more)

### Community 4 - "language.c"
Cohesion: 0.09
Nodes (32): LookaheadIterator, TSLookaheadIterator, atomic_inc(), ts_language_copy(), ts_language_copy_without_callbacks(), ts_language_delete(), ts_language_field_count(), ts_language_field_id_for_name() (+24 more)

### Community 5 - "subtree.h"
Cohesion: 0.08
Nodes (54): ts_language_actions(), ts_language_alias_sequence(), ts_language_enabled_external_tokens(), ts_language_has_actions(), ts_language_has_reduce_action(), ts_language_is_reserved_word(), ts_language_lex_mode_for_state(), ts_language_lookup() (+46 more)

### Community 6 - "ts_wasm_store_load_language"
Cohesion: 0.19
Nodes (20): atomic_dec(), copy(), copy_string(), copy_strings(), copy_unsized_static_array(), delete_partially_loaded_language(), language_id_clone(), language_id_delete() (+12 more)

### Community 7 - "lexer.c"
Cohesion: 0.14
Nodes (21): Lexer, ts_lexer__advance(), ts_lexer__clear_chunk(), ts_lexer__do_advance(), ts_lexer__eof(), ts_lexer_finish(), ts_lexer__get_chunk(), ts_lexer__get_column() (+13 more)

### Community 8 - "ts_wasm_store__instantiate"
Cohesion: 0.19
Nodes (16): get_builtin_extern(), name_eq(), ts_wasm_store__call_module_initializer(), ts_wasm_store__instantiate(), ts_wasm_store_new(), ts_wasm_store__provide_builtin_import(), wasm_functype_new_4_0(), TSWasmEngine (+8 more)

### Community 9 - "query.c"
Cohesion: 0.16
Nodes (24): AnalysisSubgraphNode, TSQuery, analysis_subgraph_node__compare(), capture_list_pool_reset(), symbol_table_name_for_id(), ts_query__add_negated_fields(), ts_query_capture_count(), ts_query_capture_name_for_id() (+16 more)

### Community 10 - "ols.json"
Cohesion: 0.08
Nodes (23): checker_args, collections, completion_exclude_attributes, enable_checker_only_saved, enable_completion_matching, enable_completions, enable_diagnostics, enable_document_highlights (+15 more)

### Community 11 - "ts_query__analyze_patterns"
Cohesion: 0.14
Nodes (25): AnalysisState, AnalysisStateEntry, AnalysisStateSet, AnalysisSubgraphArray, ts_language_aliases_for_symbol(), ts_language_state_is_primary(), analysis_state__compare(), analysis_state__has_supertype() (+17 more)

### Community 12 - "parser.c"
Cohesion: 0.11
Nodes (44): ErrorComparison, ErrorStatus, TSLogger, payload, TSParser, ts_lexer_delete(), ts_parser__balance_subtree(), ts_parser__call_keyword_lex_fn() (+36 more)

### Community 13 - "Create Volt Docs"
Cohesion: 0.06
Nodes (28): 1. Commit inside `docs/` (volt-docs), 2. Bump submodule pointer in Volt, 3. Report, Commit Volt Docs, Empty diff, Push only the docs site, Safety, Steps (+20 more)

### Community 14 - "TSQueryPredicateStep"
Cohesion: 0.50
Nodes (4): TSQueryPredicateStep, type, value_id, TSQueryPredicateStepType

### Community 15 - "subtree.c"
Cohesion: 0.13
Nodes (27): ExternalScannerState, MutableSubtreeArray, ts_stack_set_last_external_token(), ts_external_scanner_state_copy(), ts_external_scanner_state_data(), ts_external_scanner_state_delete(), ts_external_scanner_state_eq(), ts_external_scanner_state_init() (+19 more)

### Community 16 - "Odin editor"
Cohesion: 0.08
Nodes (25): Case operators and `g` motions, Command line (`:`), Commands, Comments, Counts, Delete and Page keys, Dot repeat and macros, Format operator (+17 more)

### Community 17 - "ts_query__parse_pattern"
Cohesion: 0.34
Nodes (17): capture_quantifiers_delete(), query_step__new(), stream_advance(), stream_is_ident_start(), stream_new(), stream_offset(), stream_reset(), stream_scan_identifier() (+9 more)

### Community 18 - "array.h"
Cohesion: 0.13
Nodes (7): _array__assign(), _array__grow(), _array__reserve(), _array__splice(), ts_reduce_action_set_add(), ReduceAction, ReduceActionSet

### Community 19 - "ts_query_cursor__capture"
Cohesion: 0.18
Nodes (11): capture_quantifiers_new(), query_step__add_capture(), query_step__remove_capture(), symbol_table_delete(), symbol_table_id_for_name(), symbol_table_new(), ts_query_copy(), ts_query_cursor__capture() (+3 more)

### Community 20 - "package.json"
Cohesion: 0.08
Nodes (23): description, devDependencies, tsx, @types/node, typescript, vitepress, vue, name (+15 more)

### Community 21 - "ts_parser__recover"
Cohesion: 0.21
Nodes (24): ts_parser__accept(), ts_parser__better_version_exists(), ts_parser__do_all_potential_reductions(), ts_parser__handle_error(), ts_parser__recover(), ts_parser__recover_to_state(), ts_parser__reduce(), ts_parser__select_children() (+16 more)

### Community 22 - "CaptureQuantifiers"
Cohesion: 0.24
Nodes (13): CaptureQuantifiers, capture_quantifier_for_id(), capture_quantifiers_add_all(), capture_quantifiers_add_for_id(), capture_quantifiers_clear(), capture_quantifiers_join_all(), capture_quantifiers_mul(), capture_quantifiers_replace() (+5 more)

### Community 23 - "Changelog"
Cohesion: 0.09
Nodes (21): 2026-09-12, 2026-09-13, 2026-09-17, 2026-09-18, 2026-10-06, 2026-10-20, 2026-10-21, 2026-10-28 (+13 more)

### Community 24 - "oh-my-githubcopilot (OMG) - Intelligent Multi-Agent Orchestration"
Cohesion: 0.09
Nodes (21): Agent Catalog, Analysis Skills, Cancellation, Commit Protocol, Completion Rules, Delegation Rules, Execution Protocols, Global Rules (+13 more)

### Community 25 - "Odin toolchain (pinned)"
Cohesion: 0.33
Nodes (5): Build and run, Language server (OLS) and formatting, Layout, Odin toolchain (pinned), Tree-sitter grammars

### Community 26 - "wasm_trap_t"
Cohesion: 0.44
Nodes (11): callback__abort(), callback__debug_message(), callback__lexer_advance(), callback__lexer_eof(), callback__lexer_get_column(), callback__lexer_is_at_included_range_start(), callback__lexer_mark_end(), callback__noop() (+3 more)

### Community 27 - "search/index.ts"
Cohesion: 0.20
Nodes (12): SearchOptions, Bm25Scorer, logTf(), TfIdfScorer, weightedTermFrequency(), DocumentStats, FieldTermFrequencies, FieldWeights (+4 more)

### Community 28 - "compilerOptions"
Cohesion: 0.10
Nodes (19): compilerOptions, esModuleInterop, isolatedModules, lib, module, moduleResolution, noEmit, resolveJsonModule (+11 more)

### Community 29 - "volt_webview_linux.c"
Cohesion: 0.09
Nodes (31): gpointer, NSObject, NSString, NSWindow, dup_str(), find_page(), on_load_changed(), push_event() (+23 more)

### Community 30 - "HomePage.vue"
Cohesion: 0.11
Nodes (13): activeSection, commands, copiedCommand, crateGroups, hubCards, insights, menuOpen, sections (+5 more)

### Community 31 - "forceinline"
Cohesion: 0.48
Nodes (7): forceinline, pop_all_callback(), pop_count_callback(), pop_error_callback(), pop_pending_callback(), summarize_stack_callback(), StackIterator

### Community 32 - "Copilot instructions for `volt`"
Cohesion: 0.12
Nodes (15): Agent skills, Architecture, Build, test, and lint, caveman, Copilot instructions for `volt`, Cursor Cloud specific instructions, Docs sync (subagent), Domain docs (+7 more)

### Community 33 - "Configuration"
Cohesion: 0.12
Nodes (15): ACP clients, Add config to your own plugin, Config file, Config problems, Config sections, Configuration, Hot reload, Master config file (+7 more)

### Community 34 - "Odin editor"
Cohesion: 0.12
Nodes (15): Commands, Commands, Commit message, Git editor bridge, Git Plugin, Git views, Keybindings, Long operations (+7 more)

### Community 35 - "Build the User Package"
Cohesion: 0.12
Nodes (15): Build the User Package, Debug build, Developer command cheat sheet, Editor + user library together, From a release User Source Tree, From the Volt git checkout, Lint policy, Odin editor (+7 more)

### Community 36 - "build-index.ts"
Cohesion: 0.20
Nodes (15): __dirname, DOCS_ROOT, extractHeadings(), extractTitle(), filePathToUrl(), Frontmatter, main(), OUTPUT_PATH (+7 more)

### Community 37 - "DocSearch.vue"
Cohesion: 0.14
Nodes (13): SearchResult, activeIndex, index, inputEl, loadError, loading, navigateTo(), onKeydown() (+5 more)

### Community 38 - "TSQueryCursor"
Cohesion: 0.11
Nodes (20): TSQueryCursor, point_gt(), capture_list_pool_delete(), capture_list_pool_new(), ts_query_cursor__add_state(), ts_query_cursor_delete(), ts_query_cursor_did_exceed_match_limit(), ts_query_cursor_match_limit() (+12 more)

### Community 39 - "HelpSearchPage.vue"
Cohesion: 0.14
Nodes (10): index, loadError, loading, navigateTo(), { page }, query, results, resultUrl() (+2 more)

### Community 40 - "ACP Plugin"
Cohesion: 0.14
Nodes (13): ACP Plugin, ACP Subagents, Agent catalog (`config/global.toml`), Commands, Cursor CLI methods, Keybindings, Notes, Odin editor (+5 more)

### Community 41 - "Patterns beyond hello"
Cohesion: 0.14
Nodes (13): Autocomplete providers, Buffer + evaluator, Checklist, Create a New User Plugin, Hook-only commands, Language packages, Patterns beyond hello, Related help topics (+5 more)

### Community 42 - "DAP Plugin"
Cohesion: 0.15
Nodes (12): Adapter catalog, Commands, Commands and keys, DAP Plugin, gcc and lldb, Keybindings, Notes, Odin editor (+4 more)

### Community 43 - "Edit a User Plugin"
Cohesion: 0.15
Nodes (12): Adding a build command for a language, Adding a command to an existing plugin, After you edit, Changing keybindings, Changing the terminal shell (no rebuild), Edit a User Plugin, Editing the statusline, Find the right file (+4 more)

### Community 44 - "Volt Docs"
Cohesion: 0.15
Nodes (12): Add documentation, Agent skills (this repo), Build, GitHub Pages, How search works, In-editor help, Install, Modify search weighting (+4 more)

### Community 45 - "odinfmt.json"
Cohesion: 0.15
Nodes (12): brace_style, character_width, convert_do, indent_cases, inline_single_stmt_case, newline_limit, newline_style, $schema (+4 more)

### Community 46 - "Tree-sitter Plugin"
Cohesion: 0.17
Nodes (11): Commands, Highlight queries, Install a grammar, Keybindings, Notes, Odin editor, Performance, Related pages (+3 more)

### Community 47 - "Language"
Cohesion: 0.18
Nodes (10): Database, Debugging, External commands, Issues, Language, Language servers, Markdown presentation, User extension (+2 more)

### Community 48 - "Browser Plugin"
Cohesion: 0.18
Nodes (10): Bookmarks, Browser Plugin, Commands, Commands, Keybindings, Notes, Odin editor, Related pages (+2 more)

### Community 49 - "Oil Plugin"
Cohesion: 0.18
Nodes (10): Commands, Edit to apply, Keybindings, Listing keys, Notes, Odin editor, Oil Plugin, Options (+2 more)

### Community 50 - "Snippets Plugin"
Cohesion: 0.18
Nodes (10): Authoring `.vsnip`, Autocomplete Provider, Commands, Example (C#), Keybindings, Notes, Odin editor, Related pages (+2 more)

### Community 51 - "Workspace Plugin"
Cohesion: 0.18
Nodes (10): Add a worktree (`+ new worktree`), Commands, Create a new project, Keybindings, Notes, Odin editor, Related pages, What it does (+2 more)

### Community 52 - "After Scaffolding a Plugin — What Next?"
Cohesion: 0.18
Nodes (10): 1. Confirm the module exports `package()`, 2. Register the module in `user/lib.rs`, 3. Wire optional host callbacks, 4. Build the user package, 5. Verify registration, 6. Iterate safely, 7. Common "scaffold done but broken" fixes, After Scaffolding a Plugin — What Next? (+2 more)

### Community 53 - "Plugin Concepts"
Cohesion: 0.18
Nodes (10): Actions, Commands, Hooks, In-process Volt API, Keybindings, Packages, Plugin buffers, Plugin Concepts (+2 more)

### Community 54 - "search.ts"
Cohesion: 0.33
Nodes (9): buildDocumentStats(), fieldLength(), buildSnippet(), findBestHeading(), search(), truncate(), STOP_WORDS, termFrequencies() (+1 more)

### Community 55 - "Pane Plugin"
Cohesion: 0.20
Nodes (9): Commands, Keybindings, Mouse, Notes, Odin editor, Pane Plugin, Related pages, Scrollbar (+1 more)

### Community 56 - "User Package Troubleshooting"
Cohesion: 0.20
Nodes (9): Build failures, Command missing from palette, Config not applying, Evaluate / buffer plugin broken, Hot reload / Windows DLL issues, Keybinding does nothing, Plugin does not appear, Still stuck? (+1 more)

### Community 57 - "build.sh"
Cohesion: 0.50
Nodes (8): build_all(), build_tree_sitter(), build_user_libraries(), build_volt_exe(), copy_runtime_tree(), build_volt_webview(), copy_sdl(), build.sh script

### Community 58 - "Agent skills"
Cohesion: 0.22
Nodes (8): Agent skills, caveman, Docs sync (subagent), Domain docs, graphify, Issue tracker, Landing review, Triage labels

### Community 59 - "Change Theme and Font"
Cohesion: 0.22
Nodes (8): Builtin themes (quick list), Change the default theme, Change Theme and Font, Edit colors, Edit font and shared options, Odin editor, Related pages, Switch theme interactively

### Community 60 - "Add a Language"
Cohesion: 0.22
Nodes (8): Add a Language, LSP server, Manual package sketch, Module layout, Related pages, Syntax-only languages, Using the common helper, Verify

### Community 61 - "Calculator Plugin"
Cohesion: 0.22
Nodes (8): Calculator Plugin, Commands reference, Evaluate and switch panes, Example session, Language surface, Open the calculator, Related pages, What it does

### Community 62 - "Picker Plugin"
Cohesion: 0.22
Nodes (8): Commands, Keybindings, Layout, Odin editor, Picker Plugin, Provider extras (examples), Related pages, What it does

### Community 63 - "Hot Reload the User Library"
Cohesion: 0.22
Nodes (8): ABI notes, From source (dev loop), Hot Reload the User Library, In a release install (Rust editor), Odin editor, Override library path, Related help topics, What hot-reloads without rebuilding

### Community 64 - "Autocomplete Plugin"
Cohesion: 0.25
Nodes (7): Autocomplete Plugin, Commands, Keybindings, Notes, Odin editor, Related pages, What it does

### Community 65 - "Buffer Plugin"
Cohesion: 0.25
Nodes (7): Buffer Plugin, Commands, Keybindings, Notes, Odin editor, Related pages, What it does

### Community 66 - "Compile Plugin"
Cohesion: 0.25
Nodes (7): Commands, Compile Plugin, Keybindings, Notes, Odin editor, Related pages, What it does

### Community 67 - "Hover Plugin"
Cohesion: 0.25
Nodes (7): Commands, Hover Plugin, Keybindings, Notes, Odin editor, Related pages, What it does

### Community 68 - "LSP Plugin"
Cohesion: 0.25
Nodes (7): Commands, Keybindings, LSP Plugin, Notes, Odin editor, Related pages, What it does

### Community 69 - "Markdown Pretty Plugin"
Cohesion: 0.25
Nodes (7): Commands, Keybindings, Markdown Pretty Plugin, Notes, Odin editor, Related pages, What it does

### Community 70 - "Multicursor Plugin"
Cohesion: 0.25
Nodes (7): Commands, Keybindings, Multicursor Plugin, Notes, Odin editor, Related pages, What it does

### Community 71 - "Rainbow Parens Plugin"
Cohesion: 0.25
Nodes (7): Commands, Keybindings, Notes, Odin editor, Rainbow Parens Plugin, Related pages, What it does

### Community 72 - "Show Paren Plugin"
Cohesion: 0.25
Nodes (7): Commands, Keybindings, Notes, Odin editor, Related pages, Show Paren Plugin, What it does

### Community 73 - "Terminal Plugin"
Cohesion: 0.25
Nodes (7): Commands, Keybindings, Notes, Odin editor, Related pages, Terminal Plugin, What it does

### Community 74 - "Workspace Dock Plugin"
Cohesion: 0.25
Nodes (7): Commands, Keybindings, Notes, Odin editor, Related pages, What it does, Workspace Dock Plugin

### Community 75 - "ISS-owned-process-lifecycle-spec.md"
Cohesion: 0.25
Nodes (7): Further Notes, Implementation Decisions, Out of Scope, Problem Statement, Solution, Testing Decisions, User Stories

### Community 76 - "Open work (post-cutover)"
Cohesion: 0.40
Nodes (4): Cursor / ACP detail, Intentional omissions, Open work (post-cutover), Still open

### Community 77 - "api.h"
Cohesion: 0.25
Nodes (7): TSLanguage, TSParseOptions, payload, TSQueryCursorOptions, payload, TSWasmStore, wasm_engine_t

### Community 78 - "TSRange"
Cohesion: 0.25
Nodes (8): TSPoint, column, row, TSRange, end_byte, end_point, start_byte, start_point

### Community 79 - "TSQueryMatch"
Cohesion: 0.25
Nodes (8): TSQueryCapture, index, node, TSQueryMatch, capture_count, captures, id, pattern_index

### Community 80 - "build.ps1"
Cohesion: 0.57
Nodes (6): Build-All(), Build-Tree-Sitter(), Build-User-Libraries(), Build-Volt-Exe(), Copy-Runtime-Tree(), Invoke-Odin()

### Community 81 - "Getting Started"
Cohesion: 0.29
Nodes (6): Clone and build, First launch, Getting Started, Next steps, Prerequisites, Where customization lives

### Community 82 - "Builtin Themes"
Cohesion: 0.29
Nodes (6): Builtin theme list, Builtin Themes, Default theme, How to switch themes, Not a theme: `global.toml`, Related pages

### Community 83 - "Change Keybindings"
Cohesion: 0.29
Nodes (6): Change Keybindings, Odin editor, Oil keybindings (YAML), Related pages, Rust plugin bindings, Scope matters

### Community 84 - "DB Plugin"
Cohesion: 0.29
Nodes (6): Commands, DB Plugin, Keybindings, Notes, Related pages, What it does

### Community 85 - "Dotnet Plugin"
Cohesion: 0.29
Nodes (6): Dotnet Plugin, Open and refresh, Packages buffer keybindings, Related pages, Search buffer, What it does

### Community 86 - "Help Plugin"
Cohesion: 0.29
Nodes (6): Commands, Help Plugin, Keybindings, Notes, Related pages, What it does

### Community 87 - "Interactive Plugin"
Cohesion: 0.29
Nodes (6): Commands, Interactive Plugin, Keybindings, Notes, Related pages, What it does

### Community 88 - "Issues Plugin"
Cohesion: 0.29
Nodes (6): Commands, Issues Plugin, Keybindings, Notes, Related pages, What it does

### Community 89 - "Undotree Plugin"
Cohesion: 0.29
Nodes (6): Commands, Keybindings, Notes, Related pages, Undotree Plugin, What it does

### Community 90 - "User Packages Overview"
Cohesion: 0.29
Nodes (6): Architecture, Common help questions, Related pages, User Packages Overview, User Source Tree (release installs), What lives in the user package

### Community 91 - "TSInputEdit"
Cohesion: 0.29
Nodes (7): TSInputEdit, new_end_byte, new_end_point, old_end_byte, old_end_point, start_byte, start_point

### Community 92 - "README.md"
Cohesion: 0.29
Nodes (6): Current status, Developer commands, License, Linux native dependencies, Release-style out dir, Workspace layout

### Community 93 - "Odinrewrite landing review"
Cohesion: 0.33
Nodes (5): Completion, Non-goals, Odinrewrite landing review, Steps, When

### Community 94 - "Image Plugin"
Cohesion: 0.33
Nodes (5): Commands, Image Plugin, Keybindings, Related pages, What it does

### Community 95 - "PDF Plugin"
Cohesion: 0.33
Nodes (5): Commands, Keybindings, PDF Plugin, Related pages, What it does

### Community 96 - "Builtin Plugin Catalog"
Cohesion: 0.40
Nodes (4): Builtin Plugin Catalog, Feature plugins, Related pages, Supporting modules (not packages)

### Community 97 - "Autocomplete Providers"
Cohesion: 0.40
Nodes (4): Add a provider for your plugin, Autocomplete Providers, Default priority, Related pages

### Community 98 - "dap_adapter.ps1"
Cohesion: 0.60
Nodes (3): Respond(), Send-Event(), Send-Message()

### Community 99 - "dap_adapter.py"
Cohesion: 0.60
Nodes (3): respond(), event(), send()

### Community 100 - "TSInput"
Cohesion: 0.40
Nodes (5): TSInput, decode, encoding, payload, TSDecodeFunction

### Community 101 - "TSLanguageMetadata"
Cohesion: 0.40
Nodes (5): TSLanguageMetadata, major_version, minor_version, patch_version, ts_language_metadata()

### Community 102 - "TSNode"
Cohesion: 0.40
Nodes (5): TSNode, context, id, tree, TSTree

### Community 103 - "ICU Parts"
Cohesion: 0.40
Nodes (4): Contents, ICU Parts, License, Updating ICU

### Community 104 - "Change the Terminal Shell"
Cohesion: 0.50
Nodes (3): Change the Terminal Shell, Odin editor, Related pages

### Community 106 - "TSParseState"
Cohesion: 0.50
Nodes (4): TSParseState, current_byte_offset, has_error, payload

### Community 107 - "TSTreeCursor"
Cohesion: 0.50
Nodes (4): TSTreeCursor, context, id, tree

### Community 113 - "TSQueryCursorState"
Cohesion: 0.67
Nodes (3): TSQueryCursorState, current_byte_offset, payload

## Knowledge Gaps
- **620 isolated node(s):** `*.vue`, `__dirname`, `DOCS_ROOT`, `OUTPUT_PATH`, `Frontmatter` (+615 more)
  These have ≤1 connection - possible missing edges or undocumented components.
- **83 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `TSParser` connect `parser.c` to `stack.c`, `ts_parser__recover`, `subtree.h`, `api.h`?**
  _High betweenness centrality (0.013) - this node is a cross-community bridge._
- **Why does `ts_query_cursor__advance()` connect `node.c` to `tree_cursor.c`, `language.c`, `TSQueryCursor`, `query.c`, `ts_query_cursor__capture`?**
  _High betweenness centrality (0.009) - this node is a cross-community bridge._
- **Why does `TSQueryCursor` connect `TSQueryCursor` to `query.c`, `node.c`, `ts_query_cursor__capture`, `api.h`?**
  _High betweenness centrality (0.006) - this node is a cross-community bridge._
- **Are the 30 inferred relationships involving `ts_parser__recover()` (e.g. with `ts_language_actions()` and `ts_language_has_actions()`) actually correct?**
  _`ts_parser__recover()` has 30 INFERRED edges - model-reasoned connections that need verification._
- **Are the 17 inferred relationships involving `ts_query_cursor__advance()` (e.g. with `ts_language_field_name_for_id()` and `ts_node_child_by_field_id()`) actually correct?**
  _`ts_query_cursor__advance()` has 17 INFERRED edges - model-reasoned connections that need verification._
- **Are the 18 inferred relationships involving `ts_parser__advance()` (e.g. with `ts_language_is_reserved_word()` and `ts_language_next_state()`) actually correct?**
  _`ts_parser__advance()` has 18 INFERRED edges - model-reasoned connections that need verification._
- **What connects `*.vue`, `__dirname`, `DOCS_ROOT` to the rest of the system?**
  _620 weakly-connected nodes found - possible documentation gaps or missing edges._