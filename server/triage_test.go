package server

import (
	"encoding/json"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func testRegistry(t *testing.T) Registry {
	t.Helper()
	path := filepath.Join(t.TempDir(), "projects.yaml")
	err := os.WriteFile(path, []byte(`
fallback: inbox
projects:
  - name: shop
    tracker: {label: p/shop}
    hints: {url_hosts: [shop.example]}
  - name: inbox
    tracker: {label: p/inbox}
`), 0o600)
	if err != nil {
		t.Fatal(err)
	}
	reg, err := LoadRegistry(path)
	if err != nil {
		t.Fatal(err)
	}
	return reg
}

func jevAnswer(choice string, confidence float64) http.HandlerFunc {
	return func(w http.ResponseWriter, req *http.Request) {
		json.NewEncoder(w).Encode(map[string]any{"answers": map[string]any{
			"project": map[string]any{"type": "choice", "choice": choice, "confidence": confidence},
		}})
	}
}

func TestChoose(t *testing.T) {
	var meta Meta
	if err := json.Unmarshal([]byte(testMeta), &meta); err != nil {
		t.Fatal(err)
	}
	for name, tc := range map[string]struct {
		jev     http.HandlerFunc
		label   string
		unknown bool
	}{
		"confident": {jevAnswer("shop", 0.9), "p/shop", false},
		"unsure":    {jevAnswer("shop", 0.4), "p/inbox", true},
		"none":      {jevAnswer(noProject, 0.9), "p/inbox", true},
		"down": {func(w http.ResponseWriter, _ *http.Request) {
			http.Error(w, "overloaded", 529)
		}, "p/inbox", true},
	} {
		got := newReports(t, &fakeGitea{}, tc.jev).triage.Choose(t.Context(), meta)
		if got.Label != tc.label || (got.Unknown != "") != tc.unknown {
			t.Errorf("%s: %+v", name, got)
		}
	}
}

func TestJevRequest(t *testing.T) {
	var meta Meta
	if err := json.Unmarshal([]byte(testMeta), &meta); err != nil {
		t.Fatal(err)
	}
	var sent string
	r := newReports(t, &fakeGitea{}, func(w http.ResponseWriter, req *http.Request) {
		data, _ := io.ReadAll(req.Body)
		sent = string(data)
		jevAnswer("shop", 1)(w, req)
	})
	r.triage.Choose(t.Context(), meta)
	for _, want := range []string{`"url":"https://shop.example/orders"`, `"shop":{"url_hosts":["shop.example"]}`, `"none":`} {
		if !strings.Contains(sent, want) {
			t.Errorf("no %s in %s", want, sent)
		}
	}
	for _, leak := range []string{"token=secret", `"inbox"`} {
		if strings.Contains(sent, leak) {
			t.Errorf("%s sent: %s", leak, sent)
		}
	}
}
