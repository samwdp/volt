package user

import "user:sdk"

// The `calculator` Builtin Plugin: an Input Buffer of expressions evaluated into an Output Buffer.

@(private)
calculator_specs := [?]Command_Spec {
	{"calculator.open", "Open the calculator buffer in the active pane", "calculator_open"},
	{"calculator.evaluate", "Evaluate the calculator input and write results to the output section", "calculator_evaluate"},
	{"calculator.switch-pane", "Switch focus between the calculator input and output panes", "calculator_switch_pane"},
}

// Both commands do nothing outside a calculator buffer.
@(private)
calculator_key_bindings := [?]sdk.Key_Binding {
	{chord = "ctrl+c ctrl+c", command = "calculator.evaluate", scope = .Workspace, vim_mode = .Any},
	{chord = "ctrl+tab", command = "calculator.switch-pane", scope = .Workspace, vim_mode = .Any},
}

@(private)
calculator_actions: [len(calculator_specs)]sdk.Action

@(private)
calculator_commands: [len(calculator_specs)]sdk.Command

@(private)
build_calculator_package :: proc "contextless" () -> sdk.Package {
	fill_commands(calculator_specs[:], calculator_commands[:], calculator_actions[:])
	return sdk.make_package(
		"calculator",
		"Builtin: Expression evaluator buffer",
		true,
		calculator_commands[:],
		calculator_key_bindings[:],
	)
}
