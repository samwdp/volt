// Package user is the User Library, built as a shared library loaded by the host over a C ABI (ADR 0011).
package user

// Bumped on any breaking change to the host/User Library boundary; the host hard-errors on mismatch.
ABI_VERSION :: u32(1)

@(export)
volt_user_abi_version :: proc "c" () -> u32 {
	return ABI_VERSION
}
