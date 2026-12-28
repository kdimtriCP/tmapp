package server

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
)

type fakeGitea struct {
	issues   []map[string]any
	broken   bool
	created  int
	attached []File
	labels   []any
}

func (g *fakeGitea) tracker(t *testing.T) *Tracker {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /issues", func(w http.ResponseWriter, _ *http.Request) {
		if g.broken {
			http.Error(w, "down", http.StatusBadGateway)
			return
		}
		json.NewEncoder(w).Encode(g.issues)
	})
	mux.HandleFunc("GET /labels", func(w http.ResponseWriter, _ *http.Request) {
		io.WriteString(w, `[{"id":1,"name":"p/inbox"},{"id":7,"name":"p/shop"}]`)
	})
	mux.HandleFunc("POST /issues", func(w http.ResponseWriter, req *http.Request) {
		var issue map[string]any
		json.NewDecoder(req.Body).Decode(&issue)
		g.created++
		g.labels = issue["labels"].([]any)
		issue["number"], issue["html_url"] = 1, "http://tracker/1"
		w.WriteHeader(http.StatusCreated)
		json.NewEncoder(w).Encode(issue)
	})
	mux.HandleFunc("POST /issues/1/assets", func(w http.ResponseWriter, req *http.Request) {
		file, header, err := req.FormFile("attachment")
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		data, _ := io.ReadAll(file)
		g.attached = append(g.attached, File{header.Filename, data})
		w.WriteHeader(http.StatusCreated)
		io.WriteString(w, `{}`)
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return NewTracker(srv.URL, "t")
}

func TestTrackerFile(t *testing.T) {
	var meta Meta
	if err := json.Unmarshal([]byte(testMeta), &meta); err != nil {
		t.Fatal(err)
	}
	files := []File{{"screenshot.png", testPNG}, {"a.log", []byte("one")}, {"a.log", []byte("two")}}
	existing := func(assets ...any) []map[string]any {
		return []map[string]any{{"number": 1, "html_url": "http://tracker/1", "body": "x\n" + marker(testID), "assets": assets}}
	}
	for name, tc := range map[string]struct {
		issues   []map[string]any
		label    string
		created  int
		attached int
		labelID  float64
	}{
		"new":           {nil, "p/shop", 1, 3, 7},
		"no label":      {nil, "p/gone", 1, 3, 1},
		"already filed": {existing(1, 2, 3), "p/shop", 0, 0, 0},
		"extra asset":   {existing(1, 2, 3, 4), "p/shop", 0, 0, 0},
		"without files": {existing(1), "p/shop", 0, 2, 0},
		"without image": {existing(), "p/shop", 0, 3, 0},
	} {
		gitea := &fakeGitea{issues: tc.issues}
		url, err := gitea.tracker(t).File(t.Context(), meta, Verdict{Label: tc.label}, files)
		if err != nil || url != "http://tracker/1" {
			t.Errorf("%s: %q, %v", name, url, err)
		}
		if gitea.created != tc.created || !reflect.DeepEqual(gitea.attached, append([]File(nil), files[len(files)-tc.attached:]...)) {
			t.Errorf("%s: created %d, attached %v", name, gitea.created, gitea.attached)
		}
		if tc.created > 0 && gitea.labels[0] != tc.labelID {
			t.Errorf("%s: labels %v", name, gitea.labels)
		}
	}
}

func TestIssueText(t *testing.T) {
	var meta Meta
	if err := json.Unmarshal([]byte(testMeta), &meta); err != nil {
		t.Fatal(err)
	}
	body := issueBody(meta, Verdict{Label: "p/shop"})
	for _, want := range []string{"кнопка не нажимается\n\n", `| Окно | Заказы \| KS |`, "\n" + marker(testID)} {
		if !strings.Contains(body, want) {
			t.Errorf("no %q in\n%s", want, body)
		}
	}
	if strings.Contains(body, "Экран") || strings.Contains(body, "не опознан") {
		t.Errorf("extra rows in\n%s", body)
	}
	meta.Text = strings.Repeat("я", 100) + "\nвторая"
	if title := []rune(issueTitle(meta)); len(title) != maxTitle {
		t.Errorf("title length %d", len(title))
	}
	meta.Text = ""
	if title := issueTitle(meta); title != "Снимок: Google Chrome" {
		t.Errorf("title %q", title)
	}
}
