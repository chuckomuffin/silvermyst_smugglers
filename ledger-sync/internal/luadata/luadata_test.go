package luadata

import (
	"os"
	"reflect"
	"testing"
)

func TestParseSavedVariablesFixture(t *testing.T) {
	src, err := os.ReadFile("../../testdata/SilvermystLedger.lua")
	if err != nil {
		t.Fatal(err)
	}
	vars, err := Parse(src)
	if err != nil {
		t.Fatal(err)
	}
	db := vars["SilvermystLedgerDB"].(map[string]any)
	g := db["guilds"].(map[string]any)["Silvermyst Smugglers"].(map[string]any)
	bonky := g["members"].(map[string]any)["Brother Bonky"].(map[string]any)
	if bonky["spec"].(map[string]any)["name"] != "Retribution" {
		t.Errorf("spec: %v", bonky["spec"])
	}
	profs := bonky["professions"].([]any)
	if len(profs) != 1 || profs[0].(map[string]any)["rank"] != 150.0 {
		t.Errorf("professions: %v", profs)
	}
	tabs := g["banks"].(map[string]any)["Guild Bank"].(map[string]any)["tabs"].([]any)
	if tabs[0].(map[string]any)["items"].(map[string]any)["2589"] != 27.0 {
		t.Errorf("bank items: %v", tabs[0])
	}
}

func TestParseSyntax(t *testing.T) {
	src := `
-- comment
A = {
	["s"] = "a\"b\\c\
d\065\n",
	plain = 1.5,
	neg = -3,
	exp = 1e+20,
	hex = 0x1F,
	yes = true, no = false, gone = nil;
	[10] = "ten",
	--[[ long
	comment ]]
	long = [[x]],
	"one", "two",
}
B = {}
C = { "a", "b", } -- list
`
	vars, err := Parse([]byte(src))
	if err != nil {
		t.Fatal(err)
	}
	a := vars["A"].(map[string]any)
	want := map[string]any{
		"s": "a\"b\\c\ndA\n", "plain": 1.5, "neg": -3.0, "exp": 1e20, "hex": 31.0,
		"yes": true, "no": false, "10": "ten", "long": "x", "1": "one", "2": "two",
	}
	if !reflect.DeepEqual(a, want) {
		t.Errorf("got %#v", a)
	}
	if !reflect.DeepEqual(vars["B"], map[string]any{}) {
		t.Errorf("B: %#v", vars["B"])
	}
	if !reflect.DeepEqual(vars["C"], []any{"a", "b"}) {
		t.Errorf("C: %#v", vars["C"])
	}
}

func TestParseErrors(t *testing.T) {
	for _, src := range []string{`A = {`, `A = "x`, `A = { [1 = 2 }`, `= 1`, `A = os.exit()`} {
		if _, err := Parse([]byte(src)); err == nil {
			t.Errorf("%q: expected an error", src)
		}
	}
}

func TestRoundTrip(t *testing.T) {
	v := map[string]any{
		"name":   "Brother \"Bonky\"\n\x01",
		"items":  map[string]any{"2589": 27.0, "13444": 5.0},
		"list":   []any{"a", map[string]any{"x": 1.25}},
		"empty":  map[string]any{},
		"flag":   true,
		"big":    1800000000.0,
		"0lead":  "keeps string key",
		"-5":     "negative numeric key",
		"nested": map[string]any{"1": "only key 1 is a list"},
	}
	out := Write("X", v)
	back, err := Parse([]byte(out))
	if err != nil {
		t.Fatalf("%v\n%s", err, out)
	}
	want := map[string]any{}
	for k, x := range v {
		want[k] = x
	}
	want["nested"] = []any{"only key 1 is a list"}
	if !reflect.DeepEqual(back["X"], want) {
		t.Errorf("round trip:\n got %#v\nwant %#v", back["X"], want)
	}
}
