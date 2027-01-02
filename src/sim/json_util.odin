package sim

import "core:fmt"
import "core:strconv"
import "core:strings"

json_write_escaped :: proc(b: ^strings.Builder, s: string) {
	for i in 0 ..< len(s) {
		ch := s[i]
		switch ch {
		case '"': strings.write_string(b, `\"`)
		case '\\': strings.write_string(b, `\\`)
		case '\n': strings.write_string(b, `\n`)
		case '\r': strings.write_string(b, `\r`)
		case '\t': strings.write_string(b, `\t`)
		case: if ch >= 0x20 { strings.write_byte(b, ch) }
		}
	}
}

// =========================================================================
// ZERO-DEPENDENCY JSON HELPERS (Pure Odin — shared by WASM core & native host)
// =========================================================================

json_escape :: proc(s: string, allocator := context.temp_allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	for i in 0 ..< len(s) {
		ch := s[i]
		switch ch {
		case '"':  strings.write_string(&b, `\"`)
		case '\\': strings.write_string(&b, `\\`)
		case '\n': strings.write_string(&b, `\n`)
		case '\r': strings.write_string(&b, `\r`)
		case '\t': strings.write_string(&b, `\t`)
		case:
			if ch >= 0x20 {
				strings.write_byte(&b, ch)
			}
		}
	}
	return strings.to_string(b)
}

@(private="file")
skip_ws :: proc(s: string, pos: int) -> int {
	p := pos
	for p < len(s) && (s[p] == ' ' || s[p] == '\t' || s[p] == '\r' || s[p] == '\n') {
		p += 1
	}
	return p
}

// Locates the value start byte index immediately after `"key" :` at root object depth 1,
// ignoring string literal contents and nested `{...}` / `[...]` scopes so inner keys cannot shadow root keys.
@(private="file")
find_json_value_start :: proc(body, key: string) -> (val_pos: int, ok: bool) {
	p0 := skip_ws(body, 0)
	if p0 < len(body) && body[p0] == '{' {
		depth := 0
		in_str := false
		escaped := false
		i := p0
		for i < len(body) {
			ch := body[i]
			if in_str {
				if escaped { escaped = false }
				else if ch == '\\' { escaped = true }
				else if ch == '"' { in_str = false }
				i += 1
				continue
			}
			if ch == '{' || ch == '[' {
				depth += 1
				i += 1
				continue
			}
			if ch == '}' || ch == ']' {
				depth -= 1
				i += 1
				if depth <= 0 { break }
				continue
			}
			if ch == '"' {
				if depth == 1 {
					// Parse key string slice at root object depth
					k_start := i + 1
					j := k_start
					esc_k := false
					for j < len(body) {
						c2 := body[j]
						if esc_k { esc_k = false }
						else if c2 == '\\' { esc_k = true }
						else if c2 == '"' { break }
						j += 1
					}
					if j >= len(body) { return 0, false }
					after := skip_ws(body, j + 1)
					if after < len(body) && body[after] == ':' && body[k_start:j] == key {
						return skip_ws(body, after + 1), true
					}
					i = j + 1
					continue
				}
				in_str = true
			}
			i += 1
		}
		return 0, false
	}

	needle := fmt.tprintf(`"%s"`, key)
	search_off := 0
	for search_off < len(body) {
		rel := strings.index(body[search_off:], needle)
		if rel < 0 { return 0, false }
		pos := skip_ws(body, search_off + rel + len(needle))
		if pos >= len(body) || body[pos] != ':' {
			search_off = search_off + rel + len(needle)
			continue
		}
		return skip_ws(body, pos + 1), true
	}
	return 0, false
}

@(private="file")
hex_digit_val :: proc(c: byte) -> (u32, bool) {
	if c >= '0' && c <= '9' { return u32(c - '0'), true }
	if c >= 'a' && c <= 'f' { return u32(c - 'a') + 10, true }
	if c >= 'A' && c <= 'F' { return u32(c - 'A') + 10, true }
	return 0, false
}

// Extracts a decoded JSON string value supporting standard backslash and \uXXXX escapes.
json_extract_string :: proc(body, key: string, allocator := context.temp_allocator) -> (string, bool) {
	pos, ok := find_json_value_start(body, key)
	if !ok || pos >= len(body) || body[pos] != '"' { return "", false }
	pos += 1

	b: strings.Builder
	strings.builder_init(&b, allocator)
	for pos < len(body) {
		ch := body[pos]
		if ch == '\\' && pos + 1 < len(body) {
			nxt := body[pos + 1]
			switch nxt {
			case '"':  strings.write_byte(&b, '"')
			case '\\': strings.write_byte(&b, '\\')
			case '/':  strings.write_byte(&b, '/')
			case 'b':  strings.write_byte(&b, '\b')
			case 'f':  strings.write_byte(&b, '\f')
			case 'n':  strings.write_byte(&b, '\n')
			case 'r':  strings.write_byte(&b, '\r')
			case 't':  strings.write_byte(&b, '\t')
			case 'u':
				if pos + 5 >= len(body) {
					strings.builder_destroy(&b)
					return "", false
				}
				h0, ok0 := hex_digit_val(body[pos + 2])
				h1, ok1 := hex_digit_val(body[pos + 3])
				h2, ok2 := hex_digit_val(body[pos + 4])
				h3, ok3 := hex_digit_val(body[pos + 5])
				if !ok0 || !ok1 || !ok2 || !ok3 {
					strings.builder_destroy(&b)
					return "", false
				}
				cp := (h0 << 12) | (h1 << 8) | (h2 << 4) | h3
				if cp < 0x80 {
					strings.write_byte(&b, byte(cp))
				} else {
					strings.write_rune(&b, rune(cp))
				}
				pos += 6
				continue
			case:
				strings.write_byte(&b, nxt)
			}
			pos += 2
			continue
		}
		if ch == '"' {
			return strings.to_string(b), true
		}
		strings.write_byte(&b, ch)
		pos += 1
	}
	strings.builder_destroy(&b)
	return "", false
}

json_extract_i64 :: proc(body, key: string) -> (i64, bool) {
	pos, ok := find_json_value_start(body, key)
	if !ok || pos >= len(body) { return 0, false }
	rest := body[pos:]
	end := 0
	if end < len(rest) && rest[end] == '-' { end += 1 }
	for end < len(rest) && rest[end] >= '0' && rest[end] <= '9' { end += 1 }
	if end == 0 || (end == 1 && rest[0] == '-') { return 0, false }
	if end < len(rest) {
		ch := rest[end]
		if ch != ',' && ch != '}' && ch != ']' && ch != ' ' && ch != '\t' && ch != '\r' && ch != '\n' {
			return 0, false
		}
	}
	return strconv.parse_i64_of_base(rest[:end], 10)
}

json_extract_f64 :: proc(body, key: string) -> (f64, bool) {
	pos, ok := find_json_value_start(body, key)
	if !ok || pos >= len(body) { return 0, false }
	rest := body[pos:]
	end := 0
	for end < len(rest) {
		ch := rest[end]
		if (ch >= '0' && ch <= '9') || ch == '-' || ch == '+' || ch == '.' || ch == 'e' || ch == 'E' {
			end += 1
		} else {
			break
		}
	}
	if end == 0 { return 0, false }
	return strconv.parse_f64(rest[:end])
}

json_extract_bool :: proc(body, key: string) -> (val: bool, ok: bool) {
	pos, found := find_json_value_start(body, key)
	if !found || pos >= len(body) { return false, false }
	rest := body[pos:]
	if strings.has_prefix(rest, "true")  { return true, true }
	if strings.has_prefix(rest, "false") { return false, true }
	if strings.has_prefix(rest, "1")     { return true, true }
	if strings.has_prefix(rest, "0")     { return false, true }
	return false, false
}

// Extracts a raw JSON object (`{...}`) or array (`[...]`) slice while tracking escapes.
json_extract_raw_object :: proc(body, key: string, allocator := context.temp_allocator) -> (string, bool) {
	pos, ok := find_json_value_start(body, key)
	if !ok || pos >= len(body) { return "", false }
	if body[pos] != '{' && body[pos] != '[' { return "", false }

	depth := 0
	in_str := false
	escaped := false
	start := pos
	for i := start; i < len(body); i += 1 {
		ch := body[i]
		if in_str {
			if escaped { escaped = false }
			else if ch == '\\' { escaped = true }
			else if ch == '"' { in_str = false }
			continue
		}
		if ch == '"' { in_str = true }
		else if ch == '{' || ch == '[' { depth += 1 }
		else if ch == '}' || ch == ']' {
			depth -= 1
			if depth == 0 { return strings.clone(body[start:i + 1], allocator), true }
		}
	}
	return "", false
}

// Splits a top-level JSON array of objects (`[{...},{...}]`) into non-owning `{...}` slices.
json_array_objects :: proc(arr_json: string, allocator := context.temp_allocator) -> [dynamic]string {
	out := make([dynamic]string, 0, 8, allocator)
	p := skip_ws(arr_json, 0)
	if p >= len(arr_json) || arr_json[p] != '[' { return out }
	depth := 0
	in_str := false
	escaped := false
	obj_start := -1
	for i := p + 1; i < len(arr_json); i += 1 {
		ch := arr_json[i]
		if in_str {
			if escaped { escaped = false }
			else if ch == '\\' { escaped = true }
			else if ch == '"' { in_str = false }
			continue
		}
		if ch == '"' {
			in_str = true
		} else if ch == '{' {
			if depth == 0 { obj_start = i }
			depth += 1
		} else if ch == '}' {
			depth -= 1
			if depth == 0 && obj_start >= 0 {
				append(&out, arr_json[obj_start:i + 1])
				obj_start = -1
			}
		} else if ch == ']' && depth == 0 {
			break
		}
	}
	return out
}

// Parses a flat JSON array of nonnegative integers (`[12, 45, 90]`) into u64 values.
json_array_u64s :: proc(arr_json: string, allocator := context.temp_allocator) -> [dynamic]u64 {
	out := make([dynamic]u64, 0, 16, allocator)
	p := skip_ws(arr_json, 0)
	if p >= len(arr_json) || arr_json[p] != '[' { return out }
	i := p + 1
	for i < len(arr_json) {
		ch := arr_json[i]
		if ch == ']' { break }
		if ch >= '0' && ch <= '9' {
			start := i
			for i < len(arr_json) && arr_json[i] >= '0' && arr_json[i] <= '9' { i += 1 }
			if v, ok := strconv.parse_u64_of_base(arr_json[start:i], 10); ok {
				append(&out, v)
			}
			continue
		}
		i += 1
	}
	return out
}
