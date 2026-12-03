package host

// Shared library basenames next to the executable. Windows keeps .dll; Unix uses
// the platform's dynlib suffix so hot-reload and tree-sitter load the right file.

when ODIN_OS == .Windows {
	USER_LIBRARY_FILE :: "user.dll"
	TREE_SITTER_FILE :: "tree-sitter.dll"
} else when ODIN_OS == .Darwin {
	USER_LIBRARY_FILE :: "user.dylib"
	TREE_SITTER_FILE :: "tree-sitter.dylib"
} else {
	USER_LIBRARY_FILE :: "user.so"
	TREE_SITTER_FILE :: "tree-sitter.so"
}
