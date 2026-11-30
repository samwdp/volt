package lang

import "user:sdk"

TERRAFORM_HIGHLIGHT_QUERY :: #load("../../assets/grammars/queries/terraform/highlights.scm", cstring)

@(private)
terraform_extensions := [?]cstring{"tf", "tfvars", "tofu"}

terraform :: proc "contextless" () -> sdk.Language {
	return sdk.make_language(
		"terraform",
		terraform_extensions[:],
		"tree-sitter-terraform",
		"tree_sitter_terraform",
		TERRAFORM_HIGHLIGHT_QUERY,
		standard_capture_mappings(),
	)
}