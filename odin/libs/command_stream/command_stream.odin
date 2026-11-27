// Package command_stream writes live stdout and stderr of an Owned Process into a Buffer.
package command_stream

import "libs:buffer"
import "libs:model"
import "libs:process"

// One Command Stream bound to the Owned Process that feeds it.
Stream :: struct {
	open:    bool,
	process: process.Owned_Process_Id,
	buffer:  model.Buffer_Id,
}

// Appends any new process output onto `text`.
poll :: proc(registry: ^process.Process_Registry, stream: Stream, text: ^buffer.Buffer) {
	if !stream.open || text == nil {
		return
	}
	chunk, drained := process.drain(registry, stream.process)
	if !drained {
		return
	}
	defer delete(chunk)
	if len(chunk) == 0 {
		return
	}
	buffer.insert(text, buffer.length(text), chunk)
}
