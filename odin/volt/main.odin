package main

import "core:fmt"
import "core:os"
import "libs:app"
import "libs:editor"
import "libs:host"
import "libs:shell"

USER_LIBRARY_NAME :: "user.dll"

main :: proc() {
	hidden := false
	user_library := ""
	args := os.args[1:]
	for i := 0; i < len(args); i += 1 {
		switch args[i] {
		case "--shell-hidden":
			hidden = true
		case "--user-library":
			if i + 1 >= len(args) {
				fmt.eprintln("volt: --user-library needs a path")
				os.exit(2)
			}
			i += 1
			user_library = args[i]
		case:
			fmt.eprintfln("volt: unknown argument %q", args[i])
			os.exit(2)
		}
	}
	if user_library == "" {
		user_library = default_user_library()
	}

	options := shell.DEFAULT_OPTIONS
	options.hidden = hidden

	a, err := app.open(options, user_library)
	if err != nil {
		report_open_error(err)
		os.exit(1)
	}
	defer app.close(&a)
	fmt.printfln(
		"volt: User Library ABI v%d loaded, %d packages, %d commands active",
		a.user.abi_version,
		len(a.user.packages),
		len(a.plugins.commands),
	)
	if a.settings.loaded_from != "" {
		fmt.printfln("volt: settings loaded from %s (font_size=%d)", a.settings.loaded_from, a.settings.font_size)
	} else {
		fmt.println("volt: settings: no config/global.toml found beside the Odin tree")
	}

	if hidden {
		// One-frame smoke path: render once and exit.
		if !app.frame(&a) {
			os.exit(1)
		}
		for message in editor.messages(&a.editor) {
			fmt.printfln("volt: %s", message)
		}
		fmt.println("volt: hidden shell rendered one frame")
		return
	}

	for app.frame(&a) {}
}

default_user_library :: proc() -> string {
	dir, err := os.get_executable_directory(context.allocator)
	if err != nil {
		return USER_LIBRARY_NAME
	}
	path, _ := os.join_path({dir, USER_LIBRARY_NAME}, context.allocator)
	return path
}

report_open_error :: proc(err: app.Open_Error) {
	switch e in err {
	case app.Shell_Open_Failed:
		fmt.eprintln("volt: failed to open the shell")
	case host.Load_Error:
		fmt.eprintfln("volt: %s", host.load_error_message(e))
	case host.Register_Error:
		fmt.eprintfln("volt: User Library packages failed to register: %v", e)
	}
}
