# Graph Report - master  (2026-12-14)

## Corpus Check
- 189 files · ~167,318 words
- Verdict: corpus is large enough that graph structure adds value.

## Summary
- 1721 nodes · 3800 edges · 161 communities (144 shown, 17 thin omitted)
- Extraction: 83% EXTRACTED · 17% INFERRED · 0% AMBIGUOUS · INFERRED: 655 edges (avg confidence: 0.8)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `30ace6cd`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- stack.c
- parser.c
- TSQueryMatch
- subtree.h
- TSLanguage
- tree_cursor.c
- TSNode
- lexer.c
- ts_parser__recover
- wasm_store.c
- ols.json
- ts_query_cursor__advance
- forceinline
- Create Volt Docs
- api.h
- subtree.c
- Notes
- tree.c
- ts_parser__advance
- odinfmt.json
- package.json
- TSPoint
- query.c
- Changelog
- oh-my-githubcopilot (OMG) - Intelligent Multi-Agent Orchestration
- Odin toolchain (pinned)
- ts_node_child_iterator_next
- search/index.ts
- compilerOptions
- volt_webview_linux.c
- HomePage.vue
- TSQueryPredicateStep
- Copilot instructions for `volt`
- Configuration
- Notes
- Build the User Package
- build-index.ts
- DocSearch.vue
- array.h
- HelpSearchPage.vue
- ACP Plugin
- Patterns beyond hello
- Notes
- Edit a User Plugin
- Volt Docs
- Tree-sitter Plugin
- Language
- Browser Plugin
- Oil Plugin
- Snippets Plugin
- Workspace Plugin
- After Scaffold — What Next?
- Plugin Concepts
- search.ts
- Pane Plugin
- Troubleshooting User Packages
- TSLanguageMetadata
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
- TSParseState
- build.sh
- TSTree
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
- Page templates
- README.md
- Odinrewrite landing review
- Image Plugin
- PDF Plugin
- Builtin Plugin Catalog
- Autocomplete Providers
- dap_adapter.py
- dap_adapter.ps1
- ICU Parts
- acp_agent.ps1
- reduce_action.h
- Change the Terminal Shell
- browser/README.md
- ACP Subagents multiplex into the parent ACP buffer
- Snippets engine in User Library; host owns mode and query primitives
- build.sh script
- TSQueryCursorState
- .cursor/skills/commit-volt-docs/SKILL.md
- .cursor/skills/update-volt-docs/SKILL.md
- 0011-odin-c-ffi-boundary.md
- Odin cutover completed; Rust product tree removed
- 0013-odin-play-harness.md
- 0014-webview2-over-com.md
- .cursor/skills/create-volt-docs/SKILL.md
- .cursor/skills/refresh-volt-docs/SKILL.md
- search.md
- env.d.ts
- 0015-ui-library.md
- Cursor and ACP gaps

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
- `ts_subtree_retain()` --calls--> `atomic_inc()`  [INFERRED]
  vendor/tree-sitter/src/subtree.c → vendor/tree-sitter/src/atomic.h
- `language_id_clone()` --calls--> `atomic_inc()`  [INFERRED]
  vendor/tree-sitter/src/wasm_store.c → vendor/tree-sitter/src/atomic.h
- `ts_wasm_language_release()` --calls--> `atomic_inc()`  [INFERRED]
  vendor/tree-sitter/src/wasm_store.c → vendor/tree-sitter/src/atomic.h

## Import Cycles
- None detected.

## Communities (161 total, 17 thin omitted)

### Community 0 - "stack.c"
Cohesion: 0.12
Nodes (52): Stack, StackCallback, StackHead, StackLink, StackNode, StackNodeArray, StackSliceArray, StackSummary (+44 more)

### Community 1 - "parser.c"
Cohesion: 0.11
Nodes (38): ErrorComparison, ErrorStatus, TSLogger, payload, TSParser, TSInputEncoding, TSLexerMode, TSParseAction (+30 more)

### Community 2 - "TSQueryMatch"
Cohesion: 0.25
Nodes (8): TSQueryCapture, index, node, TSQueryMatch, capture_count, captures, id, pattern_index

### Community 3 - "subtree.h"
Cohesion: 0.17
Nodes (33): ts_parser__breakdown_top_of_stack(), FILE, stack__subtree_is_equivalent(), ts_stack_print_dot_graph(), FILE, Subtree, TSStateId, ts_subtree_child_count() (+25 more)

### Community 4 - "TSLanguage"
Cohesion: 0.07
Nodes (68): LookaheadIterator, StatePredecessorMap, TSSymbolMetadata, TSSymbolType, TSUnparseableLanguage, TSLanguage, TSLookaheadIterator, atomic_inc() (+60 more)

### Community 5 - "tree_cursor.c"
Cohesion: 0.07
Nodes (81): CursorChildIterator, Iterator, IteratorComparison, TreeCursorEntry, TreeCursorStep, TSRangeArray, TSTreeCursor, context (+73 more)

### Community 6 - "TSNode"
Cohesion: 0.15
Nodes (34): TSNode, context, id, tree, TSStateId, TSSymbol, ts_node__alias(), ts_node_child_by_field_name() (+26 more)

### Community 7 - "lexer.c"
Cohesion: 0.11
Nodes (32): Lexer, TSDecodeFunction, TSInputEncoding, TSInput, decode, encoding, payload, Length (+24 more)

### Community 8 - "ts_parser__recover"
Cohesion: 0.16
Nodes (31): TSParseAction, ts_language_actions(), ts_language_next_state(), StackVersion, SubtreeArray, TSSymbol, ts_parser__accept(), ts_parser__better_version_exists() (+23 more)

### Community 9 - "wasm_store.c"
Cohesion: 0.07
Nodes (73): StringData, TSWasmEngine, TSWasmError, TSWasmLanguage, TSWasmStore, atomic_dec(), TSLexer, TSStateId (+65 more)

### Community 10 - "ols.json"
Cohesion: 0.08
Nodes (23): checker_args, collections, completion_exclude_attributes, enable_checker_only_saved, enable_completion_matching, enable_completions, enable_diagnostics, enable_document_highlights (+15 more)

### Community 11 - "ts_query_cursor__advance"
Cohesion: 0.15
Nodes (35): CaptureList, CaptureListPool, QueryState, QueryStateList, ts_node_edit(), ts_node_end_byte(), ts_node_end_point(), ts_node_start_byte() (+27 more)

### Community 12 - "forceinline"
Cohesion: 0.48
Nodes (7): forceinline, StackIterator, pop_all_callback(), pop_count_callback(), pop_error_callback(), pop_pending_callback(), summarize_stack_callback()

### Community 13 - "Create Volt Docs"
Cohesion: 0.06
Nodes (28): 1. Commit inside `docs/` (volt-docs), 2. Bump submodule pointer in Volt, 3. Report, Commit Volt Docs, Empty diff, Push only the docs site, Safety, Steps (+20 more)

### Community 14 - "api.h"
Cohesion: 0.20
Nodes (7): TSCharacterRange, TSParseOptions, payload, TSQueryCursorOptions, payload, wasm_engine_t, set_contains()

### Community 15 - "subtree.c"
Cohesion: 0.13
Nodes (41): ExternalScannerState, MutableSubtreeArray, SubtreeHeapData, ts_parser__balance_subtree(), Length, MutableSubtree, Subtree, SubtreePool (+33 more)

### Community 16 - "Notes"
Cohesion: 0.08
Nodes (24): Case operators and `g` motions, Command line (`:`), Commands, Comments, Counts, Delete and Page keys, Dot repeat and macros, Format operator (+16 more)

### Community 17 - "tree.c"
Cohesion: 0.33
Nodes (4): HANDLE, _ts_dup(), ts_tree_copy(), ts_tree_print_dot_graph()

### Community 18 - "ts_parser__advance"
Cohesion: 0.17
Nodes (28): TableEntry, ts_language_table_entry(), ReusableNode, Subtree, TableEntry, TSStateId, ts_parser__advance(), ts_parser__breakdown_lookahead() (+20 more)

### Community 19 - "odinfmt.json"
Cohesion: 0.15
Nodes (12): brace_style, character_width, convert_do, indent_cases, inline_single_stmt_case, newline_limit, newline_style, $schema (+4 more)

### Community 20 - "package.json"
Cohesion: 0.08
Nodes (23): description, devDependencies, tsx, @types/node, typescript, vitepress, vue, name (+15 more)

### Community 21 - "TSPoint"
Cohesion: 0.11
Nodes (30): TSInputEdit, new_end_byte, new_end_point, old_end_byte, old_end_point, start_byte, start_point, TSPoint (+22 more)

### Community 22 - "query.c"
Cohesion: 0.05
Nodes (101): AnalysisState, AnalysisStateEntry, AnalysisStateSet, AnalysisSubgraphArray, AnalysisSubgraphNode, CaptureQuantifiers, PatternEntry, QueryAnalysis (+93 more)

### Community 23 - "Changelog"
Cohesion: 0.08
Nodes (25): 2026-09-12, 2026-09-13, 2026-09-17, 2026-09-18, 2026-10-06, 2026-10-20, 2026-10-21, 2026-10-28 (+17 more)

### Community 24 - "oh-my-githubcopilot (OMG) - Intelligent Multi-Agent Orchestration"
Cohesion: 0.09
Nodes (21): Agent Catalog, Analysis Skills, Cancellation, Commit Protocol, Completion Rules, Delegation Rules, Execution Protocols, Global Rules (+13 more)

### Community 25 - "Odin toolchain (pinned)"
Cohesion: 0.33
Nodes (5): Build and run, Language server (OLS) and formatting, Layout, Odin toolchain (pinned), Tree-sitter grammars

### Community 26 - "ts_node_child_iterator_next"
Cohesion: 0.27
Nodes (19): NodeChildIterator, TSFieldMapEntry, ts_language_field_map(), TSFieldId, ts_node__child(), ts_node_child_by_field_id(), ts_node_child_count(), ts_node_child_iterator_done() (+11 more)

### Community 27 - "search/index.ts"
Cohesion: 0.20
Nodes (12): SearchOptions, Bm25Scorer, logTf(), TfIdfScorer, weightedTermFrequency(), DocumentStats, FieldTermFrequencies, FieldWeights (+4 more)

### Community 28 - "compilerOptions"
Cohesion: 0.10
Nodes (19): compilerOptions, esModuleInterop, isolatedModules, lib, module, moduleResolution, noEmit, resolveJsonModule (+11 more)

### Community 29 - "volt_webview_linux.c"
Cohesion: 0.08
Nodes (34): gpointer, NSObject, NSString, NSWindow, Page, Volt_Webview, dup_str(), ensure_gtk() (+26 more)

### Community 30 - "HomePage.vue"
Cohesion: 0.11
Nodes (13): activeSection, commands, copiedCommand, crateGroups, hubCards, insights, menuOpen, sections (+5 more)

### Community 31 - "TSQueryPredicateStep"
Cohesion: 0.50
Nodes (4): TSQueryPredicateStepType, TSQueryPredicateStep, type, value_id

### Community 32 - "Copilot instructions for `volt`"
Cohesion: 0.12
Nodes (15): Agent skills, Architecture, Build, test, and lint, caveman, Copilot instructions for `volt`, Cursor Cloud specific instructions, Docs sync (subagent), Domain docs (+7 more)

### Community 33 - "Configuration"
Cohesion: 0.20
Nodes (9): Config file, Config problems, Configuration, Hot reload, Related help topics, Sections, State directory, Themes and fonts (+1 more)

### Community 34 - "Notes"
Cohesion: 0.13
Nodes (14): Commands, Commands, Commit message, Git editor bridge, Git Plugin, Git views, Keybindings, Long operations (+6 more)

### Community 35 - "Build the User Package"
Cohesion: 0.22
Nodes (8): Build the User Package, Developer command cheat sheet, From a release User Source Tree, From the Volt git checkout, Output artifacts, Point Volt at a specific library, Related help topics, When do I need to rebuild?

### Community 36 - "build-index.ts"
Cohesion: 0.20
Nodes (15): __dirname, DOCS_ROOT, extractHeadings(), extractTitle(), filePathToUrl(), Frontmatter, main(), OUTPUT_PATH (+7 more)

### Community 37 - "DocSearch.vue"
Cohesion: 0.14
Nodes (13): SearchResult, activeIndex, index, inputEl, loadError, loading, navigateTo(), onKeydown() (+5 more)

### Community 38 - "array.h"
Cohesion: 0.36
Nodes (4): _array__assign(), _array__grow(), _array__reserve(), _array__splice()

### Community 39 - "HelpSearchPage.vue"
Cohesion: 0.14
Nodes (10): index, loadError, loading, navigateTo(), { page }, query, results, resultUrl() (+2 more)

### Community 40 - "ACP Plugin"
Cohesion: 0.13
Nodes (14): ACP Plugin, ACP Subagents, ACP wire protocol (v1 and v2), Agent catalog (`config/global.toml`), Commands, Cursor CLI methods, Keybindings, Models (+6 more)

### Community 41 - "Patterns beyond hello"
Cohesion: 0.14
Nodes (13): Checklist, Create a New User Plugin, Editor actions, Emit a hook, Language registrations, Patterns beyond hello, Related help topics, Runtime config (+5 more)

### Community 42 - "Notes"
Cohesion: 0.15
Nodes (12): Adapter catalog, Commands, Commands and keys, DAP Plugin, gcc and lldb, Keybindings, Notes, Pick a configuration (+4 more)

### Community 43 - "Edit a User Plugin"
Cohesion: 0.20
Nodes (9): Adding a command to an existing plugin, Changing keybindings, Changing the terminal shell (no rebuild), Checklist, Edit a User Plugin, Find the right file, Oil defaults (no rebuild), Related pages (+1 more)

### Community 44 - "Volt Docs"
Cohesion: 0.15
Nodes (12): Add documentation, Agent skills (this repo), Build, GitHub Pages, How search works, In-editor help, Install, Modify search weighting (+4 more)

### Community 46 - "Tree-sitter Plugin"
Cohesion: 0.18
Nodes (10): Commands, Highlight queries, Install a grammar, Keybindings, Notes, Performance, Related pages, Syntax context (+2 more)

### Community 47 - "Language"
Cohesion: 0.18
Nodes (10): Database, Debugging, External commands, Issues, Language, Language servers, Markdown presentation, User extension (+2 more)

### Community 48 - "Browser Plugin"
Cohesion: 0.18
Nodes (10): Bookmarks, Browser Dock, Browser Plugin, Commands, Inline URL input, Keybindings, Related pages, Requirements (+2 more)

### Community 49 - "Oil Plugin"
Cohesion: 0.20
Nodes (9): Commands, Edit to apply, Keybindings, Listing keys, Notes, Oil Plugin, Options, Related pages (+1 more)

### Community 50 - "Snippets Plugin"
Cohesion: 0.20
Nodes (9): Authoring `.vsnip`, Autocomplete Provider, Commands, Example (C#), Keybindings, Notes, Related pages, Snippets Plugin (+1 more)

### Community 51 - "Workspace Plugin"
Cohesion: 0.18
Nodes (10): Add a worktree (`+ new worktree`), Clone a remote (`workspace.clone`), Commands, Create a new project, Keybindings, Notes, Related pages, What it does (+2 more)

### Community 52 - "After Scaffold — What Next?"
Cohesion: 0.25
Nodes (7): 1. Export a package builder, 2. Register it, 3. Build and verify, 4. Confirm in the editor, After Scaffold — What Next?, Common misses, Related pages

### Community 53 - "Plugin Concepts"
Cohesion: 0.18
Nodes (10): ABI version, Actions, Commands, Completion sources, Hooks, Keybindings, Native actions and the Host API, Packages (+2 more)

### Community 54 - "search.ts"
Cohesion: 0.33
Nodes (9): buildDocumentStats(), fieldLength(), buildSnippet(), findBestHeading(), search(), truncate(), STOP_WORDS, termFrequencies() (+1 more)

### Community 55 - "Pane Plugin"
Cohesion: 0.22
Nodes (8): Commands, Keybindings, Mouse, Notes, Pane Plugin, Related pages, Scrollbar, What it does

### Community 56 - "Troubleshooting User Packages"
Cohesion: 0.25
Nodes (7): ABI version mismatch, Build fails, Config / theme edits do nothing, Plugin file exists but nothing happens, Related pages, Troubleshooting User Packages, Windows: cannot overwrite user.dll

### Community 57 - "TSLanguageMetadata"
Cohesion: 0.50
Nodes (4): TSLanguageMetadata, major_version, minor_version, patch_version

### Community 58 - "Agent skills"
Cohesion: 0.22
Nodes (8): Agent skills, caveman, Docs sync (subagent), Domain docs, graphify, Issue tracker, Landing review, Triage labels

### Community 59 - "Change Theme and Font"
Cohesion: 0.20
Nodes (9): Builtin themes (quick list), Change the default theme, Change Theme and Font, Edit colors, Edit font and shared options, Newer tokens, Related pages, Switch theme interactively (+1 more)

### Community 60 - "Add a Language"
Cohesion: 0.25
Nodes (7): Add a Language, LSP server, Module layout, Register the language, Related pages, Using the common helper, Verify

### Community 61 - "Calculator Plugin"
Cohesion: 0.20
Nodes (9): Calculator Plugin, Commands reference, Evaluate and switch panes, Example session, How it is built, Language surface, Open the calculator, Related pages (+1 more)

### Community 62 - "Picker Plugin"
Cohesion: 0.25
Nodes (7): Commands, Keybindings, Layout, Picker Plugin, Provider extras (examples), Related pages, What it does

### Community 63 - "Hot Reload the User Library"
Cohesion: 0.22
Nodes (8): ABI notes, Boot staging, From source (dev loop), Hot Reload the User Library, In a release install, Override library path, Related help topics, What hot-reloads without rebuilding

### Community 64 - "Autocomplete Plugin"
Cohesion: 0.29
Nodes (6): Autocomplete Plugin, Commands, Keybindings, Notes, Related pages, What it does

### Community 65 - "Buffer Plugin"
Cohesion: 0.29
Nodes (6): Buffer Plugin, Commands, Keybindings, Notes, Related pages, What it does

### Community 66 - "Compile Plugin"
Cohesion: 0.29
Nodes (6): Commands, Compile Plugin, Keybindings, Notes, Related pages, What it does

### Community 67 - "Hover Plugin"
Cohesion: 0.29
Nodes (6): Commands, Hover Plugin, Keybindings, Notes, Related pages, What it does

### Community 68 - "LSP Plugin"
Cohesion: 0.29
Nodes (6): Commands, Keybindings, LSP Plugin, Notes, Related pages, What it does

### Community 69 - "Markdown Pretty Plugin"
Cohesion: 0.25
Nodes (7): Commands, Keybindings, Markdown Pretty Plugin, Notes, Related pages, Table editing, What it does

### Community 70 - "Multicursor Plugin"
Cohesion: 0.29
Nodes (6): Commands, Keybindings, Multicursor Plugin, Notes, Related pages, What it does

### Community 71 - "Rainbow Parens Plugin"
Cohesion: 0.29
Nodes (6): Commands, Keybindings, Notes, Rainbow Parens Plugin, Related pages, What it does

### Community 72 - "Show Paren Plugin"
Cohesion: 0.29
Nodes (6): Commands, Keybindings, Notes, Related pages, Show Paren Plugin, What it does

### Community 73 - "Terminal Plugin"
Cohesion: 0.29
Nodes (6): Commands, Keybindings, Notes, Related pages, Terminal Plugin, What it does

### Community 74 - "Workspace Dock Plugin"
Cohesion: 0.29
Nodes (6): Commands, Keybindings, Notes, Related pages, What it does, Workspace Dock Plugin

### Community 75 - "ISS-owned-process-lifecycle-spec.md"
Cohesion: 0.25
Nodes (7): Further Notes, Implementation Decisions, Out of Scope, Problem Statement, Solution, Testing Decisions, User Stories

### Community 76 - "Open work (post-cutover)"
Cohesion: 0.33
Nodes (5): Cursor / ACP detail, Intentional omissions, Open work (post-cutover), Self-contained plugins (SDK ABI 4), Still open

### Community 77 - "TSParseState"
Cohesion: 0.50
Nodes (4): TSParseState, current_byte_offset, has_error, payload

### Community 78 - "build.sh"
Cohesion: 0.50
Nodes (8): build_volt_webview(), copy_sdl(), build.sh script, build_all(), build_tree_sitter(), build_user_libraries(), build_volt_exe(), copy_runtime_tree()

### Community 79 - "TSTree"
Cohesion: 0.32
Nodes (8): TSTree, Length, Subtree, ts_node_new(), ts_subtree_has_trailing_empty_descendant(), ts_tree_cursor_current_node(), ts_tree_root_node(), ts_tree_root_node_with_offset()

### Community 80 - "build.ps1"
Cohesion: 0.57
Nodes (6): Invoke-Odin(), Build-All(), Build-Tree-Sitter(), Build-User-Libraries(), Build-Volt-Exe(), Copy-Runtime-Tree()

### Community 81 - "Getting Started"
Cohesion: 0.29
Nodes (6): Clone and build, First launch, Getting Started, Next steps, Prerequisites, Where customization lives

### Community 82 - "Builtin Themes"
Cohesion: 0.33
Nodes (5): Builtin theme list, Builtin Themes, Default theme, How to switch themes, Related pages

### Community 83 - "Change Keybindings"
Cohesion: 0.33
Nodes (5): Change Keybindings, Oil listing keys, Plugin bindings, Related pages, Vim leader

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

### Community 91 - "Page templates"
Cohesion: 0.40
Nodes (4): Guide / list page, Page templates, Plugin page, User-package workflow page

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
Nodes (4): Add completions for your plugin, Autocomplete Providers, Default priority, Related pages

### Community 98 - "dap_adapter.py"
Cohesion: 0.60
Nodes (3): event(), respond(), send()

### Community 99 - "dap_adapter.ps1"
Cohesion: 0.60
Nodes (3): Respond(), Send-Event(), Send-Message()

### Community 100 - "ICU Parts"
Cohesion: 0.40
Nodes (4): Contents, ICU Parts, License, Updating ICU

### Community 102 - "reduce_action.h"
Cohesion: 0.50
Nodes (3): ReduceAction, ReduceActionSet, ts_reduce_action_set_add()

### Community 113 - "TSQueryCursorState"
Cohesion: 0.67
Nodes (3): TSQueryCursorState, current_byte_offset, payload

### Community 117 - "Odin cutover completed; Rust product tree removed"
Cohesion: 0.40
Nodes (4): After cutover, Decision record, Odin cutover completed; Rust product tree removed, What the cutover required (historical MUST bar)

## Knowledge Gaps
- **595 isolated node(s):** `*.vue`, `__dirname`, `DOCS_ROOT`, `OUTPUT_PATH`, `Frontmatter` (+590 more)
  These have ≤1 connection - possible missing edges or undocumented components.
- **17 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `TSLanguage` connect `TSLanguage` to `parser.c`, `subtree.h`, `tree_cursor.c`, `ts_parser__recover`, `wasm_store.c`, `api.h`, `subtree.c`, `ts_parser__advance`, `query.c`, `ts_node_child_iterator_next`?**
  _High betweenness centrality (0.017) - this node is a cross-community bridge._
- **Why does `TSNode` connect `TSNode` to `TSQueryMatch`, `TSLanguage`, `tree_cursor.c`, `ts_query_cursor__advance`, `api.h`, `TSTree`, `TSPoint`, `query.c`, `ts_node_child_iterator_next`?**
  _High betweenness centrality (0.013) - this node is a cross-community bridge._
- **Why does `ts_query_cursor__advance()` connect `ts_query_cursor__advance` to `TSLanguage`, `tree_cursor.c`, `TSNode`, `TSTree`, `TSPoint`, `query.c`, `ts_node_child_iterator_next`?**
  _High betweenness centrality (0.007) - this node is a cross-community bridge._
- **Are the 30 inferred relationships involving `ts_parser__recover()` (e.g. with `ts_language_actions()` and `ts_language_has_actions()`) actually correct?**
  _`ts_parser__recover()` has 30 INFERRED edges - model-reasoned connections that need verification._
- **What connects `*.vue`, `__dirname`, `DOCS_ROOT` to the rest of the system?**
  _595 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `stack.c` be split into smaller, more focused modules?**
  _Cohesion score 0.11756168359941944 - nodes in this community are weakly interconnected._
- **Should `parser.c` be split into smaller, more focused modules?**
  _Cohesion score 0.11463414634146342 - nodes in this community are weakly interconnected._