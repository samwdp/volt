package calculator

import "core:strings"
import "core:testing"

@(private = "file")
eval_joined :: proc(input: string) -> string {
	lines := evaluate(input, context.temp_allocator)
	return strings.join(lines, "\n", context.temp_allocator)
}

@(test)
evaluates_arithmetic_precedence_and_power :: proc(t: ^testing.T) {
	testing.expect_value(t, eval_joined("1 + 2 * 3"), "7")
	testing.expect_value(t, eval_joined("(1 + 2) * 3"), "9")
	testing.expect_value(t, eval_joined("2 ^ 3 ^ 2"), "512")
	testing.expect_value(t, eval_joined("-2 ^ 2"), "-4")
	testing.expect_value(t, eval_joined("7 % 4"), "3")
	testing.expect_value(t, eval_joined("1 / 4"), "0.25")
}

@(test)
assignments_comments_and_functions :: proc(t: ^testing.T) {
	testing.expect_value(t, eval_joined("# note\n\na = 1\nb = 2\nsqrt(a + b + 6)"), "a = 1\nb = 2\n3")
	testing.expect_value(t, eval_joined("max(2, 9) + min(4, 1)"), "10")
	testing.expect_value(t, eval_joined("floor(2.7) + ceil(2.1)"), "5")
}

@(test)
reports_errors_per_line :: proc(t: ^testing.T) {
	testing.expect_value(t, eval_joined("1 / 0"), "error: division by zero")
	testing.expect_value(t, eval_joined("zz"), "error: undefined variable `zz`")
	testing.expect_value(t, eval_joined("foo(1)"), "error: unknown function `foo`")
	testing.expect_value(t, eval_joined("sqrt(1, 2)"), "error: `sqrt` expects 1 argument, got 2")
	testing.expect_value(t, eval_joined("1 +\n2"), "error: unexpected end of expression\n2")
	testing.expect_value(t, eval_joined(""), NO_EXPRESSIONS)
}
