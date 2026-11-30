package calculator

// Autocomplete / hover catalog for the calculator buffer (Rust CALCULATOR_SYMBOLS parity).

Symbol :: struct {
	label:         string,
	replacement:   string,
	detail:        string,
	documentation: string,
}

SYMBOLS :: [?]Symbol {
	{"sqrt(x)", "sqrt", "Square root", "Returns the square root of x."},
	{"cbrt(x)", "cbrt", "Cube root", "Returns the cube root of x."},
	{"abs(x)", "abs", "Absolute value", "Returns the absolute value of x."},
	{"floor(x)", "floor", "Round down", "Rounds x down to the nearest integer."},
	{"ceil(x)", "ceil", "Round up", "Rounds x up to the nearest integer."},
	{"round(x)", "round", "Round to nearest integer", "Rounds x to the nearest integer."},
	{"sin(x)", "sin", "Sine", "Returns the sine of x in radians."},
	{"cos(x)", "cos", "Cosine", "Returns the cosine of x in radians."},
	{"tan(x)", "tan", "Tangent", "Returns the tangent of x in radians."},
	{"asin(x)", "asin", "Arcsine", "Returns the arcsine of x in radians."},
	{"acos(x)", "acos", "Arccosine", "Returns the arccosine of x in radians."},
	{"atan(x)", "atan", "Arctangent", "Returns the arctangent of x in radians."},
	{"atan2(y, x)", "atan2", "Two-argument arctangent", "Returns the angle for the point (x, y) in radians."},
	{"ln(x)", "ln", "Natural logarithm", "Returns the natural logarithm of x."},
	{"log(x)", "log", "Base-10 logarithm", "Returns the base-10 logarithm of x."},
	{"log2(x)", "log2", "Base-2 logarithm", "Returns the base-2 logarithm of x."},
	{"log10(x)", "log10", "Base-10 logarithm", "Returns the base-10 logarithm of x."},
	{"exp(x)", "exp", "Exponential", "Returns e raised to the power of x."},
	{"pow(base, exponent)", "pow", "Power", "Returns base raised to exponent."},
	{"min(a, b)", "min", "Minimum", "Returns the smaller of a and b."},
	{"max(a, b)", "max", "Maximum", "Returns the larger of a and b."},
	{"pi", "pi", "Circle constant π", "Built-in constant for π."},
	{"e", "e", "Euler's number", "Built-in constant for Euler's number."},
	{"tau", "tau", "Circle constant τ", "Built-in constant for τ (2π)."},
	{"inf", "inf", "Infinity", "Built-in constant for positive infinity."},
	{"nan", "nan", "Not a number", "Built-in constant for NaN."},
}
