// Package calculator evaluates the calculator buffer's newline-separated expressions.
// It mirrors the Rust `user/calculator.rs` evaluator: `#` comments, `name = expr` assignments,
// `+ - * / % ^`, parentheses and the math functions/constants below.
package calculator

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"

NO_EXPRESSIONS :: "(no expressions)"

// Initial lines of a freshly opened calculator Input section.
INITIAL_INPUT :: "# Write expressions below. Press ctrl+c ctrl+c to evaluate, or ctrl+tab to switch panes.\n\na = 1\nb = 2\nsqrt(a + b)"
INITIAL_OUTPUT :: "(press ctrl+c ctrl+c to evaluate)"

// Evaluates `input` and returns one output line per expression. The returned slice and its
// strings are owned by the caller (allocated with `allocator`).
evaluate :: proc(input: string, allocator := context.allocator) -> []string {
	env: Env
	env.vars.allocator = context.temp_allocator
	out := make([dynamic]string, allocator)
	remaining := input
	for raw in strings.split_lines_iterator(&remaining) {
		line := strings.trim_space(raw)
		if len(line) == 0 || line[0] == '#' {
			continue
		}
		name, rhs, assigned := split_assignment(line)
		if assigned && valid_ident(name) {
			value, err := parse(rhs, &env)
			if err != "" {
				append(&out, fmt.aprintf("error: %s", err, allocator = allocator))
				continue
			}
			env_set(&env, name, value)
			append(&out, fmt.aprintf("%s = %s", name, format_value(value, context.temp_allocator), allocator = allocator))
			continue
		}
		value, err := parse(line, &env)
		if err != "" {
			append(&out, fmt.aprintf("error: %s", err, allocator = allocator))
		} else {
			append(&out, format_value(value, allocator))
		}
	}
	if len(out) == 0 {
		append(&out, strings.clone(NO_EXPRESSIONS, allocator))
	}
	return out[:]
}

// Frees the result of `evaluate`.
destroy_lines :: proc(lines: []string, allocator := context.allocator) {
	for line in lines {
		delete(line, allocator)
	}
	delete(lines, allocator)
}

// Integers below 1e15 print without a fraction; everything else uses the shortest round-trip form.
format_value :: proc(v: f64, allocator := context.allocator) -> string {
	switch {
	case math.is_nan(v):
		return strings.clone("nan", allocator)
	case math.is_inf(v, 1):
		return strings.clone("inf", allocator)
	case math.is_inf(v, -1):
		return strings.clone("-inf", allocator)
	case v == math.trunc(v) && abs(v) < 1e15:
		return fmt.aprintf("%d", i64(v), allocator = allocator)
	}
	return fmt.aprintf("%v", v, allocator = allocator)
}

@(private)
Var :: struct {
	name:  string,
	value: f64,
}

@(private)
Env :: struct {
	vars: [dynamic]Var,
}

@(private)
env_get :: proc(env: ^Env, name: string) -> (f64, bool) {
	for v in env.vars {
		if v.name == name {
			return v.value, true
		}
	}
	return 0, false
}

@(private)
env_set :: proc(env: ^Env, name: string, value: f64) {
	for &v in env.vars {
		if v.name == name {
			v.value = value
			return
		}
	}
	append(&env.vars, Var{strings.clone(name, context.temp_allocator), value})
}

@(private)
split_assignment :: proc(line: string) -> (lhs, rhs: string, ok: bool) {
	for i in 1 ..< len(line) {
		if line[i] != '=' {
			continue
		}
		switch line[i - 1] {
		case '<', '>', '!', '=':
			continue
		}
		if i + 1 < len(line) && line[i + 1] == '=' {
			continue
		}
		return strings.trim_right_space(line[:i]), strings.trim_left_space(line[i + 1:]), true
	}
	return "", "", false
}

@(private)
is_alpha :: proc(c: u8) -> bool {
	return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '_'
}

@(private)
is_digit :: proc(c: u8) -> bool {
	return c >= '0' && c <= '9'
}

@(private)
valid_ident :: proc(s: string) -> bool {
	if len(s) == 0 || !is_alpha(s[0]) {
		return false
	}
	for i in 1 ..< len(s) {
		if !is_alpha(s[i]) && !is_digit(s[i]) {
			return false
		}
	}
	return true
}

@(private)
Token :: enum {
	Eof,
	Number,
	Ident,
	Plus,
	Minus,
	Star,
	Slash,
	Percent,
	Caret,
	LParen,
	RParen,
	Comma,
}

@(private)
Parser :: struct {
	input:  string,
	pos:    int,
	tok:    Token,
	number: f64,
	ident:  string,
	err:    string,
	env:    ^Env,
}

// Error text lives in the temp allocator; `evaluate` copies it into the output line.
@(private)
fail :: proc(p: ^Parser, format: string, args: ..any) {
	if p.err == "" {
		p.err = fmt.tprintf(format, ..args)
	}
}

@(private)
parse :: proc(input: string, env: ^Env) -> (value: f64, err: string) {
	p := Parser {
		input = input,
		env   = env,
	}
	advance(&p)
	value = expr(&p)
	if p.err == "" && p.tok != .Eof {
		fail(&p, "unexpected token after expression: %q", p.input[p.pos:])
	}
	return value, p.err
}

@(private)
advance :: proc(p: ^Parser) {
	for p.pos < len(p.input) && (p.input[p.pos] == ' ' || p.input[p.pos] == '\t' || p.input[p.pos] == '\r') {
		p.pos += 1
	}
	if p.pos >= len(p.input) {
		p.tok = .Eof
		return
	}
	c := p.input[p.pos]
	single := true
	switch c {
	case '+':
		p.tok = .Plus
	case '-':
		p.tok = .Minus
	case '*':
		p.tok = .Star
	case '/':
		p.tok = .Slash
	case '%':
		p.tok = .Percent
	case '^':
		p.tok = .Caret
	case '(':
		p.tok = .LParen
	case ')':
		p.tok = .RParen
	case ',':
		p.tok = .Comma
	case:
		single = false
	}
	if single {
		p.pos += 1
		return
	}
	switch {
	case is_digit(c) || c == '.':
		start := p.pos
		for p.pos < len(p.input) && (is_digit(p.input[p.pos]) || p.input[p.pos] == '.') {
			p.pos += 1
		}
		if p.pos < len(p.input) && (p.input[p.pos] == 'e' || p.input[p.pos] == 'E') {
			p.pos += 1
			if p.pos < len(p.input) && (p.input[p.pos] == '+' || p.input[p.pos] == '-') {
				p.pos += 1
			}
			for p.pos < len(p.input) && is_digit(p.input[p.pos]) {
				p.pos += 1
			}
		}
		text := p.input[start:p.pos]
		number, ok := strconv.parse_f64(text)
		if !ok {
			fail(p, "invalid number `%s`", text)
			p.tok = .Eof
			return
		}
		p.tok = .Number
		p.number = number
	case is_alpha(c):
		start := p.pos
		for p.pos < len(p.input) && (is_alpha(p.input[p.pos]) || is_digit(p.input[p.pos])) {
			p.pos += 1
		}
		p.tok = .Ident
		p.ident = p.input[start:p.pos]
	case:
		fail(p, "unexpected character `%c`", rune(c))
		p.tok = .Eof
	}
}

@(private)
expr :: proc(p: ^Parser) -> f64 {
	left := multiplicative(p)
	for p.err == "" {
		#partial switch p.tok {
		case .Plus:
			advance(p)
			left += multiplicative(p)
		case .Minus:
			advance(p)
			left -= multiplicative(p)
		case:
			return left
		}
	}
	return left
}

@(private)
multiplicative :: proc(p: ^Parser) -> f64 {
	left := unary(p)
	for p.err == "" {
		#partial switch p.tok {
		case .Star:
			advance(p)
			left *= unary(p)
		case .Slash:
			advance(p)
			right := unary(p)
			if right == 0 {
				fail(p, "division by zero")
				return 0
			}
			left /= right
		case .Percent:
			advance(p)
			right := unary(p)
			if right == 0 {
				fail(p, "modulo by zero")
				return 0
			}
			left = math.mod(left, right)
		case:
			return left
		}
	}
	return left
}

@(private)
unary :: proc(p: ^Parser) -> f64 {
	if p.tok == .Minus {
		advance(p)
		return -unary(p)
	}
	return power(p)
}

@(private)
power :: proc(p: ^Parser) -> f64 {
	base := primary(p)
	if p.tok == .Caret {
		advance(p)
		return math.pow(base, unary(p))
	}
	return base
}

@(private)
primary :: proc(p: ^Parser) -> f64 {
	#partial switch p.tok {
	case .Number:
		value := p.number
		advance(p)
		return value
	case .Ident:
		name := p.ident
		advance(p)
		if p.tok == .LParen {
			advance(p)
			args: [2]f64
			count := arg_list(p, &args)
			if p.err != "" {
				return 0
			}
			if p.tok != .RParen {
				fail(p, "expected `)` after arguments of `%s`", name)
				return 0
			}
			advance(p)
			return call_function(p, name, args[:min(count, 2)], count)
		}
		return lookup(p, name)
	case .LParen:
		advance(p)
		value := expr(p)
		if p.err == "" && p.tok != .RParen {
			fail(p, "expected closing `)`")
			return 0
		}
		advance(p)
		return value
	case .Eof:
		fail(p, "unexpected end of expression")
	case:
		fail(p, "unexpected token `%v`", p.tok)
	}
	return 0
}

// Parses up to two arguments into `args`; returns how many were given (extras are parsed and counted).
@(private)
arg_list :: proc(p: ^Parser, args: ^[2]f64) -> (count: int) {
	if p.tok == .RParen {
		return 0
	}
	for {
		value := expr(p)
		if p.err != "" {
			return count
		}
		if count < len(args) {
			args[count] = value
		}
		count += 1
		if p.tok != .Comma {
			return count
		}
		advance(p)
	}
}

@(private)
lookup :: proc(p: ^Parser, name: string) -> f64 {
	switch name {
	case "pi", "PI":
		return math.PI
	case "e", "E":
		return math.E
	case "tau", "TAU":
		return math.TAU
	case "inf", "INF", "infinity":
		return math.inf_f64(1)
	case "nan", "NAN":
		return math.nan_f64()
	}
	if value, ok := env_get(p.env, name); ok {
		return value
	}
	fail(p, "undefined variable `%s`", name)
	return 0
}

@(private)
call_function :: proc(p: ^Parser, name: string, args: []f64, count: int) -> f64 {
	arity := 1
	switch name {
	case "atan2", "pow", "min", "max":
		arity = 2
	case "sqrt", "cbrt", "abs", "floor", "ceil", "round", "sin", "cos", "tan", "asin", "acos", "atan", "ln", "log", "log2", "log10", "exp":
	case:
		fail(p, "unknown function `%s`", name)
		return 0
	}
	if count != arity {
		fail(p, "`%s` expects %d argument%s, got %d", name, arity, arity == 1 ? "" : "s", count)
		return 0
	}
	x := args[0]
	switch name {
	case "sqrt":
		return math.sqrt(x)
	case "cbrt":
		return math.sign(x) * math.pow(abs(x), 1.0 / 3.0)
	case "abs":
		return abs(x)
	case "floor":
		return math.floor(x)
	case "ceil":
		return math.ceil(x)
	case "round":
		return math.round(x)
	case "sin":
		return math.sin(x)
	case "cos":
		return math.cos(x)
	case "tan":
		return math.tan(x)
	case "asin":
		return math.asin(x)
	case "acos":
		return math.acos(x)
	case "atan":
		return math.atan(x)
	case "atan2":
		return math.atan2(x, args[1])
	case "ln":
		return math.ln(x)
	case "log", "log10":
		return math.log10(x)
	case "log2":
		return math.log2(x)
	case "exp":
		return math.exp(x)
	case "pow":
		return math.pow(x, args[1])
	case "min":
		return min(x, args[1])
	case "max":
		return max(x, args[1])
	}
	return 0
}
