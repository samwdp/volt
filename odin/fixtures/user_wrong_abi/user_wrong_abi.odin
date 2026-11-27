// A User Library built against a future ABI, used to prove the host hard-errors on mismatch.
// It still exports a package list so a host that skipped the version check would load it.
package user_wrong_abi

import "core:c"
import "user:sdk"

WRONG_ABI_VERSION :: sdk.ABI_VERSION + 1

@(export)
volt_user_abi_version :: proc "c" () -> u32 {
	return WRONG_ABI_VERSION
}

@(private)
packages := [?]sdk.Package{{name = "wrong-abi", description = "Must never load", auto_load = true}}

@(export)
volt_user_packages :: proc "c" (count: ^c.size_t) -> [^]sdk.Package {
	count^ = len(packages)
	return raw_data(packages[:])
}
