package editor

import "core:strings"
import "libs:buffer"
import "libs:calculator"
import "libs:model"

// The calculator plugin: an Input Buffer of expressions and an Output Buffer of results, both in
// the active Workspace. `calculator.switch-pane` flips the Pane between them; libs/app draws the
// Output under the Input while the Input is focused.

CALCULATOR_NAME :: "*calculator*"
CALCULATOR_OUTPUT_NAME :: "*calculator output*"

@(private)
find_buffer_of_kind :: proc(w: ^model.Workspace, kind: model.Buffer_Kind) -> ^model.Buffer {
	for &b in w.buffers {
		if b.kind == kind {
			return &b
		}
	}
	return nil
}

// The calculator Output Buffer of the active Workspace, or nil.
calculator_output :: proc(e: ^Editor) -> ^model.Buffer {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return nil
	}
	return find_buffer_of_kind(workspace, .Calculator_Output)
}

// calculator.open: surfaces the calculator Input in the active Pane, creating both sections once.
@(private)
calculator_open :: proc(e: ^Editor) {
	workspace := model.active_workspace(&e.model)
	if workspace == nil {
		return
	}
	input := find_buffer_of_kind(workspace, .Calculator)
	if input == nil {
		input_id := model.create_buffer(&e.model, workspace, CALCULATOR_NAME, .Calculator)
		output_id := model.create_buffer(&e.model, workspace, CALCULATOR_OUTPUT_NAME, .Calculator_Output)
		// create_buffer may move the Buffer array: look both up again.
		buffer.load(&model.find_buffer(workspace, input_id).text, calculator.INITIAL_INPUT)
		buffer.load(&model.find_buffer(workspace, output_id).text, calculator.INITIAL_OUTPUT)
		calculator_set_text(e, calculator.INITIAL_OUTPUT)
		input = model.find_buffer(workspace, input_id)
	}
	reset_vim_pending(e)
	model.focus_buffer(workspace, input.id)
}

// calculator.evaluate: evaluates the Input Buffer into the Output Buffer.
// Shares Ctrl+c Ctrl+c with image.toggle-mode: SVG Image Buffers toggle instead.
@(private)
calculator_evaluate :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	workspace := model.active_workspace(&e.model)
	if focused != nil && focused.kind == .Image && focused.image_format == .Svg {
		_ = image_toggle_mode(e)
		return
	}
	if focused == nil || workspace == nil || (focused.kind != .Calculator && focused.kind != .Calculator_Output) {
		log_message(e, "calculator.evaluate: not in a calculator buffer")
		return
	}
	input := find_buffer_of_kind(workspace, .Calculator)
	output := find_buffer_of_kind(workspace, .Calculator_Output)
	if input == nil || output == nil {
		return
	}
	source := buffer.contents(&input.text, context.temp_allocator)
	lines := calculator.evaluate(source, context.temp_allocator)
	joined := strings.join(lines, "\n", context.temp_allocator)
	buffer.load(&output.text, joined)
	calculator_set_text(e, joined)
}

@(private)
calculator_set_text :: proc(e: ^Editor, text: string) {
	delete(e.calc_text, e.model.allocator)
	e.calc_text = strings.clone(text, e.model.allocator)
}

// Results of the last evaluation (a view of Editor memory): drawn under the calculator Input.
calculator_text :: proc(e: ^Editor) -> string {
	return e.calc_text
}

// calculator.switch-pane: moves the Pane between the Input and Output Buffers.
@(private)
calculator_switch_pane :: proc(e: ^Editor) {
	focused := model.focused_buffer(&e.model)
	workspace := model.active_workspace(&e.model)
	if focused == nil || workspace == nil {
		return
	}
	// ctrl+tab is "next section" in every sectioned Buffer: an ACP Buffer cycles Plan, Output, Input.
	if focused.kind == .Acp {
		acp_section_command(e, 1)
		return
	}
	target_kind: model.Buffer_Kind
	#partial switch focused.kind {
	case .Calculator:
		target_kind = .Calculator_Output
	case .Calculator_Output:
		target_kind = .Calculator
	case:
		log_message(e, "calculator.switch-pane: not in a calculator buffer")
		return
	}
	target := find_buffer_of_kind(workspace, target_kind)
	if target == nil {
		return
	}
	target_id := target.id
	if e.vim.mode != .Normal {
		apply(e, &focused.text, .Normal_Enter)
	}
	model.focus_buffer(workspace, target_id)
}
