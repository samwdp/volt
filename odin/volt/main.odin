package main

import "core:fmt"
import "core:os"
import "libs:shell"

main :: proc() {
	hidden := false
	for arg in os.args[1:] {
		switch arg {
		case "--shell-hidden":
			hidden = true
		case:
			fmt.eprintfln("volt: unknown argument %q", arg)
			os.exit(2)
		}
	}

	options := shell.DEFAULT_OPTIONS
	options.hidden = hidden

	s, ok := shell.open(options)
	if !ok {
		os.exit(1)
	}
	defer shell.close(&s)

	if hidden {
		// One-frame smoke path: render once and exit.
		if !shell.frame(&s) {
			os.exit(1)
		}
		fmt.println("volt: hidden shell rendered one frame")
		return
	}

	for shell.frame(&s) {}
}
