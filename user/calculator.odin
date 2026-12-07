package user

import "base:runtime"
import "core:strings"
import "calculator"
import "sdk"

// The `calculator` Builtin Plugin: an Input Buffer of expressions evaluated into an Output Buffer.
// Self-contained: the evaluator (`calculator/`), commands, keys and completion items all live in
// the User Library and drive the editor only through the Plugin SDK Host_Api.

CALCULATOR_INPUT :: "*calculator*"
CALCULATOR_OUTPUT :: "*calculator output*"
CALCULATOR_PANEL_TITLE :: "Output  (ctrl+c ctrl+c evaluate, ctrl+tab switch)"
CALCULATOR_ICON :: "\uea51"

@(private)
calculator_actions := [?]sdk.Action {
	{kind = .Native, handler = calculator_open},
	{kind = .Native, handler = calculator_evaluate},
	{kind = .Native, handler = calculator_switch_pane},
}

@(private)
calculator_commands: [len(calculator_actions)]sdk.Command

// Plugin_Buffer scope: these win over Workspace bindings only inside the calculator's Buffers,
// so `image.toggle-mode` keeps ctrl+c ctrl+c everywhere else.
@(private)
calculator_key_bindings := [?]sdk.Key_Binding {
	kb("calculator.evaluate", .Plugin_Buffer, .Any, kc('c', MOD_CTRL), kc('c', MOD_CTRL)),
	kb("calculator.switch-pane", .Plugin_Buffer, .Any, kc(TAB, MOD_CTRL)),
}

@(private)
calculator_items := [?]sdk.Completion_Item {
	{"sqrt(x)", "sqrt", "Square root", "Returns the square root of x.", "Function"},
	{"cbrt(x)", "cbrt", "Cube root", "Returns the cube root of x.", "Function"},
	{"abs(x)", "abs", "Absolute value", "Returns the absolute value of x.", "Function"},
	{"floor(x)", "floor", "Round down", "Rounds x down to the nearest integer.", "Function"},
	{"ceil(x)", "ceil", "Round up", "Rounds x up to the nearest integer.", "Function"},
	{"round(x)", "round", "Round to nearest integer", "Rounds x to the nearest integer.", "Function"},
	{"sin(x)", "sin", "Sine", "Returns the sine of x in radians.", "Function"},
	{"cos(x)", "cos", "Cosine", "Returns the cosine of x in radians.", "Function"},
	{"tan(x)", "tan", "Tangent", "Returns the tangent of x in radians.", "Function"},
	{"asin(x)", "asin", "Arcsine", "Returns the arcsine of x in radians.", "Function"},
	{"acos(x)", "acos", "Arccosine", "Returns the arccosine of x in radians.", "Function"},
	{"atan(x)", "atan", "Arctangent", "Returns the arctangent of x in radians.", "Function"},
	{"atan2(y, x)", "atan2", "Two-argument arctangent", "Returns the angle for the point (x, y) in radians.", "Function"},
	{"ln(x)", "ln", "Natural logarithm", "Returns the natural logarithm of x.", "Function"},
	{"log(x)", "log", "Base-10 logarithm", "Returns the base-10 logarithm of x.", "Function"},
	{"log2(x)", "log2", "Base-2 logarithm", "Returns the base-2 logarithm of x.", "Function"},
	{"log10(x)", "log10", "Base-10 logarithm", "Returns the base-10 logarithm of x.", "Function"},
	{"exp(x)", "exp", "Exponential", "Returns e raised to the power of x.", "Function"},
	{"pow(base, exponent)", "pow", "Power", "Returns base raised to exponent.", "Function"},
	{"min(a, b)", "min", "Minimum", "Returns the smaller of a and b.", "Function"},
	{"max(a, b)", "max", "Maximum", "Returns the larger of a and b.", "Function"},
	{"pi", "pi", "Circle constant π", "Built-in constant for π.", "Constant"},
	{"e", "e", "Euler's number", "Built-in constant for Euler's number.", "Constant"},
	{"tau", "tau", "Circle constant τ", "Built-in constant for τ (2π).", "Constant"},
	{"inf", "inf", "Infinity", "Built-in constant for positive infinity.", "Constant"},
	{"nan", "nan", "Not a number", "Built-in constant for NaN.", "Constant"},
}

@(private)
calculator_sources: [1]sdk.Completion_Source

@(private)
build_calculator_package :: proc "contextless" () -> sdk.Package {
	calculator_commands[0] = sdk.command("calculator.open", "Open the calculator buffer in the active pane", calculator_actions[0:1])
	calculator_commands[1] = sdk.command(
		"calculator.evaluate",
		"Evaluate the calculator input and write results to the output section",
		calculator_actions[1:2],
	)
	calculator_commands[2] = sdk.command(
		"calculator.switch-pane",
		"Switch focus between the calculator input and output panes",
		calculator_actions[2:3],
	)
	calculator_sources[0] = sdk.completion_source(CALCULATOR_INPUT, "Calculator", CALCULATOR_ICON, calculator_items[:])
	return sdk.make_package(
		"calculator",
		"Builtin: Expression evaluator buffer",
		true,
		calculator_commands[:],
		calculator_key_bindings[:],
		completion_sources = calculator_sources[:],
	)
}

@(private)
calculator_show :: proc(api: ^sdk.Host_Api, output: string) {
	api.set_buffer_text(api.ctx, sdk.text_of(CALCULATOR_OUTPUT), sdk.text_of(output))
	api.set_buffer_panel(api.ctx, sdk.text_of(CALCULATOR_INPUT), sdk.text_of(CALCULATOR_PANEL_TITLE), sdk.text_of(output))
}

@(private)
calculator_focused :: proc(api: ^sdk.Host_Api) -> string {
	return sdk.text_string(api.focused_buffer(api.ctx))
}

// calculator.open: surfaces the Input in the active Pane, creating both sections once.
@(private)
calculator_open :: proc "c" (api: ^sdk.Host_Api) {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	existing: sdk.Text
	if !api.buffer_text(api.ctx, sdk.text_of(CALCULATOR_INPUT), &existing) {
		api.set_buffer_text(api.ctx, sdk.text_of(CALCULATOR_INPUT), sdk.text_of(calculator.INITIAL_INPUT))
		calculator_show(api, calculator.INITIAL_OUTPUT)
	}
	api.focus_buffer(api.ctx, sdk.text_of(CALCULATOR_INPUT))
}

// calculator.evaluate: evaluates the Input Buffer into the Output Buffer and the Input's panel.
@(private)
calculator_evaluate :: proc "c" (api: ^sdk.Host_Api) {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	focused := calculator_focused(api)
	source: sdk.Text
	if (focused != CALCULATOR_INPUT && focused != CALCULATOR_OUTPUT) ||
	   !api.buffer_text(api.ctx, sdk.text_of(CALCULATOR_INPUT), &source) {
		api.log(api.ctx, sdk.text_of("calculator.evaluate: not in a calculator buffer"))
		return
	}
	lines := calculator.evaluate(sdk.text_string(source), context.temp_allocator)
	calculator_show(api, strings.join(lines, "\n", context.temp_allocator))
}

// calculator.switch-pane: moves the Pane between the Input and Output Buffers.
@(private)
calculator_switch_pane :: proc "c" (api: ^sdk.Host_Api) {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	switch calculator_focused(api) {
	case CALCULATOR_INPUT:
		api.focus_buffer(api.ctx, sdk.text_of(CALCULATOR_OUTPUT))
	case CALCULATOR_OUTPUT:
		api.focus_buffer(api.ctx, sdk.text_of(CALCULATOR_INPUT))
	case:
		api.log(api.ctx, sdk.text_of("calculator.switch-pane: not in a calculator buffer"))
	}
}
