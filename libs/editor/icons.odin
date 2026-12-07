package editor

import "core:path/filepath"
import "core:strings"
import "core:unicode/utf8"
import nfs "libs:editor/nerd_font_symbols"

// Oil / modeline / ACP helpers over the full `nerd_font_symbols` catalog.
// Script-layer packages (`user.dll`) must use `user:sdk` glyph constants, not this host catalog.

// Back-compat aliases used across the editor (same glyphs as the catalog names Rust uses).
SETI_FOLDER :: nfs.CUSTOM_FOLDER
SETI_FOLDER_GIT :: nfs.CUSTOM_FOLDER_GIT
SETI_FOLDER_GITHUB :: nfs.CUSTOM_FOLDER_GITHUB
SETI_FOLDER_NPM :: nfs.CUSTOM_FOLDER_NPM
SETI_FOLDER_CONFIG :: nfs.CUSTOM_FOLDER_CONFIG
SETI_DEFAULT :: nfs.CUSTOM_DEFAULT
SETI_TOML :: nfs.CUSTOM_TOML
SETI_RUST :: nfs.SETI_RUST
SETI_MARKDOWN :: nfs.SETI_MARKDOWN
SETI_JSON :: nfs.SETI_JSON
SETI_CONFIG :: nfs.SETI_CONFIG
SETI_HTML :: nfs.SETI_HTML
SETI_CSS :: nfs.SETI_CSS
SETI_JS :: nfs.SETI_JAVASCRIPT
SETI_TS :: nfs.SETI_TYPESCRIPT
SETI_SHELL :: nfs.SETI_SHELL
SETI_IMAGE :: nfs.SETI_IMAGE
SETI_C :: nfs.SETI_C
SETI_CPP :: nfs.SETI_CPP
SETI_CSHARP :: nfs.SETI_C_SHARP
SETI_GO :: nfs.SETI_GO
SETI_JAVA :: nfs.SETI_JAVA
SETI_PYTHON :: nfs.SETI_PYTHON
SETI_DOCKER :: nfs.SETI_DOCKER
SETI_GIT :: nfs.SETI_GIT
SETI_LOCK :: nfs.SETI_LOCK
SETI_LICENSE :: nfs.SETI_LICENSE
SETI_MAKEFILE :: nfs.SETI_MAKEFILE
SETI_XML :: nfs.SETI_XML
SETI_CSV :: nfs.SETI_CSV
SETI_PDF :: nfs.SETI_PDF
SETI_ZIG :: nfs.SETI_ZIG
COD_FILETYPE :: nfs.COD_FILE
COD_DATABASE :: nfs.COD_DATABASE
COD_GIT_COMMIT :: nfs.COD_GIT_COMMIT
COD_DIFF_MODIFIED :: nfs.COD_DIFF_MODIFIED
COD_DIFF_ADDED :: nfs.COD_DIFF_ADDED
COD_DIFF_REMOVED :: nfs.COD_DIFF_REMOVED
COD_DIFF_RENAMED :: nfs.COD_DIFF_RENAMED
COD_FILE_ZIP :: nfs.COD_FILE_ZIP
COD_FILE_MEDIA :: nfs.COD_FILE_MEDIA
COD_TERMINAL :: nfs.COD_TERMINAL
COD_LOADING :: nfs.COD_LOADING
COD_HISTORY :: nfs.COD_HISTORY
COD_INFO :: nfs.COD_INFO
COD_LIGHTBULB :: nfs.COD_LIGHTBULB
COD_SEARCH :: nfs.COD_SEARCH
COD_SYNC :: nfs.COD_SYNC
COD_EDIT :: nfs.COD_EDIT
COD_TOOLS :: nfs.COD_TOOLS
COD_NOTEBOOK :: nfs.COD_NOTEBOOK
COD_CHEVRON_RIGHT :: nfs.COD_CHEVRON_RIGHT
COD_CHEVRON_DOWN :: nfs.COD_CHEVRON_DOWN
DEV_GIT_BRANCH :: nfs.DEV_GIT_BRANCH
COD_ARROW_UP :: nfs.COD_ARROW_UP
COD_ARROW_DOWN :: nfs.COD_ARROW_DOWN
MD_LSP :: nfs.MD_LAN_CONNECT
COD_ERROR :: nfs.COD_ERROR
COD_WARNING :: nfs.COD_WARNING
FA_CHECK :: nfs.FA_CHECK
FA_SPINNER :: nfs.FA_SPINNER
FA_PLUS :: nfs.FA_PLUS
DEV_CIRCLECI :: nfs.DEV_CIRCLECI
PL_BRANCH :: nfs.PL_BRANCH

// Seti-style directory icon for oil rows (Rust `seti_directory_icon`).
oil_directory_icon :: proc(name: string) -> string {
	switch strings.to_lower(name, context.temp_allocator) {
	case ".git":
		return nfs.CUSTOM_FOLDER_GIT
	case ".github":
		return nfs.CUSTOM_FOLDER_GITHUB
	case "node_modules":
		return nfs.CUSTOM_FOLDER_NPM
	case ".cargo", ".config", ".vscode":
		return nfs.CUSTOM_FOLDER_CONFIG
	}
	return nfs.CUSTOM_FOLDER
}

// Seti-style file icon for oil rows / modeline language (Rust `seti_file_icon`).
oil_file_icon :: proc(path_or_name: string) -> string {
	base := filepath.base(path_or_name)
	lower := strings.to_lower(base, context.temp_allocator)
	switch lower {
	case "cargo.toml":
		return nfs.CUSTOM_TOML
	case "cargo.lock", "package-lock.json", "yarn.lock", "pnpm-lock.yaml":
		return nfs.SETI_LOCK
	case "dockerfile", "docker-compose.yml", "docker-compose.yaml":
		return nfs.SETI_DOCKER
	case "makefile":
		return nfs.SETI_MAKEFILE
	case "license", "license.md", "copying":
		return nfs.SETI_LICENSE
	case "readme", "readme.md", "readme.txt":
		return nfs.SETI_MARKDOWN
	case ".gitignore", ".gitattributes", ".gitmodules":
		return nfs.SETI_GIT
	}
	ext := strings.to_lower(filepath.ext(base), context.temp_allocator)
	if strings.has_prefix(ext, ".") {
		ext = ext[1:]
	}
	switch ext {
	case "rs":
		return nfs.SETI_RUST
	case "md", "markdown":
		return nfs.SETI_MARKDOWN
	case "toml":
		return nfs.CUSTOM_TOML
	case "json", "jsonc":
		return nfs.SETI_JSON
	case "yaml", "yml", "ini", "cfg", "conf", "env":
		return nfs.SETI_CONFIG
	case "html", "htm":
		return nfs.SETI_HTML
	case "css", "scss", "less":
		return nfs.SETI_CSS
	case "js", "mjs", "cjs", "jsx":
		return nfs.SETI_JAVASCRIPT
	case "ts", "tsx":
		return nfs.SETI_TYPESCRIPT
	case "sh", "bash", "zsh", "fish", "ps1", "psm1", "psd1", "bat", "cmd":
		return nfs.SETI_SHELL
	case "png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "bmp", "tif", "tiff":
		return nfs.SETI_IMAGE
	case "pdf":
		return nfs.SETI_PDF
	case "xml":
		return nfs.SETI_XML
	case "csv":
		return nfs.SETI_CSV
	case "c", "h":
		return nfs.SETI_C
	case "cs":
		return nfs.SETI_C_SHARP
	case "cc", "cpp", "cxx", "hpp", "hh", "hxx":
		return nfs.SETI_CPP
	case "go":
		return nfs.SETI_GO
	case "java":
		return nfs.SETI_JAVA
	case "py", "pyi", "pyw":
		return nfs.SETI_PYTHON
	case "zip", "7z", "gz", "xz", "rar", "tar":
		return nfs.COD_FILE_ZIP
	case "mp3", "wav", "ogg", "mp4", "mov", "mkv":
		return nfs.COD_FILE_MEDIA
	case "lock":
		return nfs.SETI_LOCK
	case "zig":
		return nfs.SETI_ZIG
	case "odin":
		return nfs.COD_FILE
	}
	return nfs.CUSTOM_DEFAULT
}

// Theme token for an oil listing row (Rust `oil_entry_theme_token`).
oil_entry_theme_token :: proc(path_or_name: string, is_dir: bool) -> string {
	if is_dir {
		return oil_directory_theme_token(path_or_name)
	}
	return oil_file_theme_token(path_or_name)
}

@(private)
oil_directory_theme_token :: proc(path_or_name: string) -> string {
	name := strings.to_lower(filepath.base(path_or_name), context.temp_allocator)
	switch name {
	case ".git":
		return "oil.directory.git"
	case ".github":
		return "oil.directory.github"
	case "node_modules":
		return "oil.directory.node"
	case ".cargo", ".config", ".vscode":
		return "oil.directory.config"
	}
	return "oil.directory"
}

@(private)
oil_file_theme_token :: proc(path_or_name: string) -> string {
	base := filepath.base(path_or_name)
	lower := strings.to_lower(base, context.temp_allocator)
	switch lower {
	case "cargo.lock", "package-lock.json", "yarn.lock", "pnpm-lock.yaml":
		return "oil.file.lock"
	case ".gitignore", ".gitattributes", ".gitmodules":
		return "oil.file.git"
	case "cargo.toml", "dockerfile", "docker-compose.yml", "docker-compose.yaml", "makefile":
		return "oil.file.config"
	case "license", "license.md", "copying", "readme", "readme.md", "readme.txt":
		return "oil.file.document"
	}
	ext := strings.to_lower(filepath.ext(base), context.temp_allocator)
	if strings.has_prefix(ext, ".") {
		ext = ext[1:]
	}
	switch ext {
	case "rs", "c", "h", "cs", "cc", "cpp", "cxx", "hpp", "hh", "hxx", "go", "java",
	     "py", "pyi", "pyw", "js", "mjs", "cjs", "jsx", "ts", "tsx", "odin", "zig",
	     "sh", "bash", "zsh", "fish", "ps1", "bat", "cmd":
		return "oil.file.code"
	case "json", "jsonc", "yaml", "yml", "toml", "ini", "cfg", "conf", "env":
		return "oil.file.config"
	case "md", "markdown", "txt", "pdf", "html", "htm", "css", "scss", "less", "xml", "csv":
		return "oil.file.document"
	case "png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "bmp", "tif", "tiff":
		return "oil.file.image"
	case "zip", "7z", "gz", "xz", "rar", "tar":
		return "oil.file.archive"
	case "mp3", "wav", "ogg", "mp4", "mov", "mkv":
		return "oil.file.media"
	case "lock":
		return "oil.file.lock"
	}
	return "oil.file"
}

// Language id → modeline filetype glyph.
language_icon :: proc(language_id: string) -> string {
	switch language_id {
	case "c":
		return nfs.SETI_C
	case "cpp":
		return nfs.SETI_CPP
	case "css":
		return nfs.SETI_CSS
	case "csharp":
		return nfs.SETI_C_SHARP
	case "go":
		return nfs.SETI_GO
	case "html":
		return nfs.SETI_HTML
	case "javascript", "jsx":
		return nfs.SETI_JAVASCRIPT
	case "json":
		return nfs.SETI_JSON
	case "rust":
		return nfs.SETI_RUST
	case "python":
		return nfs.SETI_PYTHON
	case "markdown", "markdown-inline":
		return nfs.SETI_MARKDOWN
	case "toml":
		return nfs.CUSTOM_TOML
	case "sql":
		return nfs.COD_DATABASE
	case "typescript", "tsx":
		return nfs.SETI_TYPESCRIPT
	case "zig":
		return nfs.SETI_ZIG
	case "gitcommit":
		return nfs.COD_GIT_COMMIT
	case "odin":
		return nfs.COD_FILE
	case "":
		return ""
	}
	return nfs.COD_FILE
}

// Strips a leading "icon " prefix from an oil listing line (icon is one UTF-8 glyph).
oil_strip_icon :: proc(line: string) -> string {
	trimmed := strings.trim_space(line)
	if len(trimmed) == 0 {
		return trimmed
	}
	r, size := utf8.decode_rune_in_string(trimmed)
	if size <= 0 || size >= len(trimmed) {
		return trimmed
	}
	c := u32(r)
	is_icon :=
		(c >= 0xE000 && c <= 0xF8FF) ||
		(c >= 0xF0000 && c <= 0xFFFFD) ||
		(c >= 0x100000 && c <= 0x10FFFD)
	if !is_icon {
		return trimmed
	}
	rest := trimmed[size:]
	if len(rest) > 0 && rest[0] == ' ' {
		return strings.trim_space(rest[1:])
	}
	return strings.trim_space(rest)
}

// Formats an oil row: `icon name` or `icon name/`.
oil_row_label :: proc(name: string, is_dir: bool) -> string {
	icon := oil_directory_icon(name) if is_dir else oil_file_icon(name)
	if is_dir {
		return strings.concatenate({icon, " ", name, "/"}, context.temp_allocator)
	}
	return strings.concatenate({icon, " ", name}, context.temp_allocator)
}
