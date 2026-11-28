// Package luadata reads and writes the Lua table literals that World of
// Warcraft uses for SavedVariables files.
//
// Values map to the same Go types encoding/json produces: map[string]any for
// tables with keys, []any for tables that are plain lists (keys 1..n),
// float64, string and bool. Numeric keys in a keyed table become decimal
// strings ("12345"); Write turns them back into numeric Lua keys.
package luadata

import (
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"
)

// Parse reads a file of top-level assignments (`Name = value`) and returns
// the value assigned to each name.
func Parse(src []byte) (map[string]any, error) {
	p := &parser{src: src}
	out := map[string]any{}
	for {
		p.skipSpace()
		if p.pos >= len(p.src) {
			return out, nil
		}
		name := p.ident()
		if name == "" {
			return nil, p.errf("expected a variable name")
		}
		p.skipSpace()
		if !p.consume('=') {
			return nil, p.errf("expected '=' after %s", name)
		}
		v, err := p.value()
		if err != nil {
			return nil, err
		}
		out[name] = v
		p.skipSpace()
		p.consume(';')
	}
}

type parser struct {
	src []byte
	pos int
}

func (p *parser) errf(format string, args ...any) error {
	line := 1 + strings.Count(string(p.src[:min(p.pos, len(p.src))]), "\n")
	return fmt.Errorf("lua parse error on line %d: %s", line, fmt.Sprintf(format, args...))
}

func (p *parser) skipSpace() {
	for p.pos < len(p.src) {
		c := p.src[p.pos]
		switch {
		case c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v':
			p.pos++
		case c == '-' && p.pos+1 < len(p.src) && p.src[p.pos+1] == '-':
			p.pos += 2
			if lvl, ok := p.longBracket(); ok {
				end := "]" + strings.Repeat("=", lvl) + "]"
				i := strings.Index(string(p.src[p.pos:]), end)
				if i < 0 {
					p.pos = len(p.src)
				} else {
					p.pos += i + len(end)
				}
				continue
			}
			for p.pos < len(p.src) && p.src[p.pos] != '\n' {
				p.pos++
			}
		default:
			return
		}
	}
}

// longBracket consumes "[[" or "[==[" at the cursor and returns its level.
func (p *parser) longBracket() (int, bool) {
	if p.pos >= len(p.src) || p.src[p.pos] != '[' {
		return 0, false
	}
	i := p.pos + 1
	lvl := 0
	for i < len(p.src) && p.src[i] == '=' {
		lvl++
		i++
	}
	if i < len(p.src) && p.src[i] == '[' {
		p.pos = i + 1
		return lvl, true
	}
	return 0, false
}

func (p *parser) consume(c byte) bool {
	if p.pos < len(p.src) && p.src[p.pos] == c {
		p.pos++
		return true
	}
	return false
}

func isIdentStart(c byte) bool {
	return c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

func isIdentChar(c byte) bool { return isIdentStart(c) || (c >= '0' && c <= '9') }

func (p *parser) ident() string {
	start := p.pos
	if p.pos < len(p.src) && isIdentStart(p.src[p.pos]) {
		p.pos++
		for p.pos < len(p.src) && isIdentChar(p.src[p.pos]) {
			p.pos++
		}
	}
	return string(p.src[start:p.pos])
}

func (p *parser) value() (any, error) {
	p.skipSpace()
	if p.pos >= len(p.src) {
		return nil, p.errf("unexpected end of file")
	}
	c := p.src[p.pos]
	switch {
	case c == '{':
		return p.table()
	case c == '"' || c == '\'':
		return p.str()
	case c == '[':
		if lvl, ok := p.longBracket(); ok {
			return p.longString(lvl)
		}
		return nil, p.errf("unexpected '['")
	case c == '-' || c == '.' || (c >= '0' && c <= '9'):
		return p.number()
	case isIdentStart(c):
		switch w := p.ident(); w {
		case "true":
			return true, nil
		case "false":
			return false, nil
		case "nil":
			return nil, nil
		default:
			return nil, p.errf("unexpected word %q", w)
		}
	}
	return nil, p.errf("unexpected character %q", c)
}

func (p *parser) number() (any, error) {
	start := p.pos
	neg := p.consume('-')
	p.skipSpace()
	numStart := p.pos
	if strings.HasPrefix(string(p.src[p.pos:]), "0x") || strings.HasPrefix(string(p.src[p.pos:]), "0X") {
		p.pos += 2
		for p.pos < len(p.src) && strings.IndexByte("0123456789abcdefABCDEF", p.src[p.pos]) >= 0 {
			p.pos++
		}
		n, err := strconv.ParseUint(string(p.src[numStart+2:p.pos]), 16, 64)
		if err != nil {
			p.pos = start
			return nil, p.errf("bad hex number")
		}
		f := float64(n)
		if neg {
			f = -f
		}
		return f, nil
	}
	// inf / nan as WoW may write them (rare): "inf", "-inf", "nan", "-nan(ind)".
	if w := p.ident(); w != "" {
		switch {
		case w == "inf":
			if neg {
				return math.Inf(-1), nil
			}
			return math.Inf(1), nil
		case w == "nan":
			if p.consume('(') {
				for p.pos < len(p.src) && p.src[p.pos] != ')' {
					p.pos++
				}
				p.consume(')')
			}
			return math.NaN(), nil
		}
		p.pos = start
		return nil, p.errf("bad number %q", w)
	}
	for p.pos < len(p.src) {
		c := p.src[p.pos]
		if (c >= '0' && c <= '9') || c == '.' || c == 'e' || c == 'E' ||
			((c == '+' || c == '-') && (p.src[p.pos-1] == 'e' || p.src[p.pos-1] == 'E')) {
			p.pos++
			continue
		}
		break
	}
	f, err := strconv.ParseFloat(string(p.src[numStart:p.pos]), 64)
	if err != nil {
		p.pos = start
		return nil, p.errf("bad number %q", string(p.src[numStart:p.pos]))
	}
	if neg {
		f = -f
	}
	return f, nil
}

func (p *parser) str() (string, error) {
	quote := p.src[p.pos]
	p.pos++
	var b strings.Builder
	for {
		if p.pos >= len(p.src) {
			return "", p.errf("unfinished string")
		}
		c := p.src[p.pos]
		p.pos++
		switch {
		case c == quote:
			return b.String(), nil
		case c == '\n':
			return "", p.errf("unfinished string")
		case c != '\\':
			b.WriteByte(c)
			continue
		}
		if p.pos >= len(p.src) {
			return "", p.errf("unfinished string")
		}
		e := p.src[p.pos]
		p.pos++
		switch e {
		case 'n':
			b.WriteByte('\n')
		case 't':
			b.WriteByte('\t')
		case 'r':
			b.WriteByte('\r')
		case 'a':
			b.WriteByte('\a')
		case 'b':
			b.WriteByte('\b')
		case 'f':
			b.WriteByte('\f')
		case 'v':
			b.WriteByte('\v')
		case '\n':
			b.WriteByte('\n')
		case '\\', '"', '\'':
			b.WriteByte(e)
		default:
			if e >= '0' && e <= '9' {
				n := int(e - '0')
				for i := 0; i < 2 && p.pos < len(p.src) && p.src[p.pos] >= '0' && p.src[p.pos] <= '9'; i++ {
					n = n*10 + int(p.src[p.pos]-'0')
					p.pos++
				}
				if n > 255 {
					return "", p.errf("bad escape")
				}
				b.WriteByte(byte(n))
			} else {
				return "", p.errf("bad escape \\%c", e)
			}
		}
	}
}

func (p *parser) longString(lvl int) (string, error) {
	end := "]" + strings.Repeat("=", lvl) + "]"
	rest := string(p.src[p.pos:])
	i := strings.Index(rest, end)
	if i < 0 {
		return "", p.errf("unfinished long string")
	}
	s := rest[:i]
	p.pos += i + len(end)
	s = strings.TrimPrefix(s, "\r")
	s = strings.TrimPrefix(s, "\n")
	return s, nil
}

func (p *parser) table() (any, error) {
	p.pos++ // {
	keyed := map[string]any{}
	var list []any
	hasKeys := false
	for {
		p.skipSpace()
		if p.consume('}') {
			break
		}
		if p.pos >= len(p.src) {
			return nil, p.errf("unfinished table")
		}
		var key string
		var isKey bool
		if p.src[p.pos] == '[' {
			if _, ok := p.longBracket(); ok {
				return nil, p.errf("long string as table key is not supported")
			}
			p.pos++
			k, err := p.value()
			if err != nil {
				return nil, err
			}
			p.skipSpace()
			if !p.consume(']') {
				return nil, p.errf("expected ']'")
			}
			p.skipSpace()
			if !p.consume('=') {
				return nil, p.errf("expected '=' after key")
			}
			ks, err := keyString(k)
			if err != nil {
				return nil, p.errf("%v", err)
			}
			key, isKey = ks, true
		} else if isIdentStart(p.src[p.pos]) {
			save := p.pos
			w := p.ident()
			p.skipSpace()
			if p.consume('=') && w != "true" && w != "false" && w != "nil" {
				key, isKey = w, true
			} else {
				p.pos = save
			}
		}
		v, err := p.value()
		if err != nil {
			return nil, err
		}
		if isKey {
			hasKeys = true
			if v != nil {
				keyed[key] = v
			}
		} else {
			list = append(list, v)
		}
		p.skipSpace()
		if !p.consume(',') && !p.consume(';') {
			p.skipSpace()
			if !p.consume('}') {
				return nil, p.errf("expected ',' or '}' in table")
			}
			break
		}
	}
	if !hasKeys {
		if list == nil {
			return map[string]any{}, nil
		}
		return list, nil
	}
	// Mixed or keyed: positional entries become keys 1..n, and a keyed table
	// whose keys are exactly 1..n is a list.
	for i, v := range list {
		if v != nil {
			keyed[strconv.Itoa(i+1)] = v
		}
	}
	if l, ok := asList(keyed); ok {
		return l, nil
	}
	return keyed, nil
}

func keyString(k any) (string, error) {
	switch v := k.(type) {
	case string:
		return v, nil
	case float64:
		if v == math.Trunc(v) && math.Abs(v) < 1e15 {
			return strconv.FormatInt(int64(v), 10), nil
		}
		return strconv.FormatFloat(v, 'g', -1, 64), nil
	case bool:
		return strconv.FormatBool(v), nil
	}
	return "", fmt.Errorf("unsupported table key %v", k)
}

func asList(m map[string]any) ([]any, bool) {
	if len(m) == 0 {
		return nil, false
	}
	out := make([]any, len(m))
	for k, v := range m {
		n, err := strconv.Atoi(k)
		if err != nil || n < 1 || n > len(m) || strconv.Itoa(n) != k {
			return nil, false
		}
		out[n-1] = v
	}
	return out, true
}

// Write renders `name = value` as Lua source, sorted so output is stable.
func Write(name string, value any) string {
	var b strings.Builder
	b.WriteString(name)
	b.WriteString(" = ")
	writeValue(&b, value, 0)
	b.WriteString("\n")
	return b.String()
}

func writeValue(b *strings.Builder, v any, depth int) {
	switch x := v.(type) {
	case nil:
		b.WriteString("nil")
	case bool:
		b.WriteString(strconv.FormatBool(x))
	case float64:
		b.WriteString(Number(x))
	case int:
		b.WriteString(strconv.Itoa(x))
	case int64:
		b.WriteString(strconv.FormatInt(x, 10))
	case string:
		b.WriteString(Quote(x))
	case []any:
		if len(x) == 0 {
			b.WriteString("{}")
			return
		}
		b.WriteString("{\n")
		for _, item := range x {
			indent(b, depth+1)
			writeValue(b, item, depth+1)
			b.WriteString(",\n")
		}
		indent(b, depth)
		b.WriteString("}")
	case map[string]any:
		if len(x) == 0 {
			b.WriteString("{}")
			return
		}
		keys := make([]string, 0, len(x))
		for k := range x {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		b.WriteString("{\n")
		for _, k := range keys {
			if x[k] == nil {
				continue
			}
			indent(b, depth+1)
			b.WriteString("[")
			if isIntKey(k) {
				b.WriteString(k)
			} else {
				b.WriteString(Quote(k))
			}
			b.WriteString("] = ")
			writeValue(b, x[k], depth+1)
			b.WriteString(",\n")
		}
		indent(b, depth)
		b.WriteString("}")
	default:
		b.WriteString("nil")
	}
}

func indent(b *strings.Builder, depth int) {
	for i := 0; i < depth; i++ {
		b.WriteByte('\t')
	}
}

func isIntKey(k string) bool {
	if k == "" || len(k) > 15 {
		return false
	}
	n, err := strconv.ParseInt(k, 10, 64)
	return err == nil && strconv.FormatInt(n, 10) == k
}

// Number formats a float the way Lua 5.1 reads it back exactly.
func Number(f float64) string {
	switch {
	case math.IsNaN(f) || math.IsInf(f, 0):
		return "0"
	case f == math.Trunc(f) && math.Abs(f) < 1e15:
		return strconv.FormatInt(int64(f), 10)
	}
	return strconv.FormatFloat(f, 'g', 17, 64)
}

// Quote renders a Lua string literal.
func Quote(s string) string {
	var b strings.Builder
	b.WriteByte('"')
	for i := 0; i < len(s); i++ {
		c := s[i]
		switch c {
		case '\\':
			b.WriteString(`\\`)
		case '"':
			b.WriteString(`\"`)
		case '\n':
			b.WriteString(`\n`)
		case '\r':
			b.WriteString(`\r`)
		default:
			if c < 32 || c == 127 {
				fmt.Fprintf(&b, "\\%03d", c)
			} else {
				b.WriteByte(c)
			}
		}
	}
	b.WriteByte('"')
	return b.String()
}
