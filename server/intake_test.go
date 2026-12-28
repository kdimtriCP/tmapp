package server

import (
	"bytes"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const (
	testID   = "6F1B0C1E-6B0B-4B53-9C55-0B7E0C3C2F11"
	testMeta = `{"v":1,"id":"` + testID + `","source":"mac","sent_at":"2026-12-27T07:40:00Z","text":"кнопка не нажимается",
		"app":{"bundle_id":"com.google.Chrome","name":"Google Chrome","version":"143.0","window_title":"Заказы | KS","url":"https://shop.example/orders?token=secret#x"},
		"device":{"os":"macOS 27.3.1","host":"mbp"}}`
)

var testPNG = []byte("\x89PNG\r\n\x1a\nrest")

func post(t *testing.T, h http.Handler, token, meta string, image []byte, files ...File) *httptest.ResponseRecorder {
	t.Helper()
	var body bytes.Buffer
	form := multipart.NewWriter(&body)
	if err := form.WriteField("meta", meta); err != nil {
		t.Fatal(err)
	}
	part, err := form.CreateFormFile("image", "image.png")
	if err != nil {
		t.Fatal(err)
	}
	part.Write(image)
	for _, f := range files {
		part, err := form.CreateFormFile("file", f.Name)
		if err != nil {
			t.Fatal(err)
		}
		part.Write(f.Data)
	}
	form.Close()
	return send(h, token, http.MethodPost, "/v1/reports", form.FormDataContentType(), &body)
}

func send(h http.Handler, token, method, path, contentType string, body io.Reader) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, body)
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Content-Type", contentType)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestIntake(t *testing.T) {
	r := newReports(t, &fakeGitea{}, jevAnswer("shop", 0.9))
	h := Handler("secret", r)

	if rec := send(h, "secret", http.MethodGet, "/v1/reports/"+testID, "", nil); rec.Code != http.StatusNotFound {
		t.Errorf("unknown report: %d", rec.Code)
	}
	for range 2 {
		rec := post(t, h, "secret", testMeta, testPNG, File{"../a.log", []byte("one")}, File{"a.log", []byte("two")})
		if rec.Code != http.StatusAccepted || strings.TrimSpace(rec.Body.String()) != `{"id":"`+testID+`"}` {
			t.Fatalf("post: %d %s", rec.Code, rec.Body)
		}
	}
	if len(r.queue) != 1 {
		t.Errorf("queue = %d, want 1", len(r.queue))
	}
	for name, want := range map[string][]byte{metaFile: []byte(testMeta), imageFile: testPNG,
		filesFile: []byte(`[{"name":"a.log"},{"name":"a.log"}]`), "0": []byte("one"), "1": []byte("two")} {
		got, err := os.ReadFile(filepath.Join(r.dir, testID, name))
		if err != nil || !bytes.Equal(got, want) {
			t.Errorf("%s: %q, %v", name, got, err)
		}
	}
	rec := send(h, "secret", http.MethodGet, "/v1/reports/"+testID, "", nil)
	if rec.Code != http.StatusOK || strings.TrimSpace(rec.Body.String()) != `{"state":"received"}` {
		t.Errorf("status: %d %s", rec.Code, rec.Body)
	}
}

func TestIntakeRejects(t *testing.T) {
	r := newReports(t, &fakeGitea{}, jevAnswer("shop", 0.9))
	h := Handler("secret", r)
	for name, tc := range map[string]struct {
		token, meta string
		image       []byte
		want        int
	}{
		"token":     {"wrong", testMeta, testPNG, http.StatusUnauthorized},
		"meta":      {"secret", "{", testPNG, http.StatusBadRequest},
		"id":        {"secret", `{"id":"../../x"}`, testPNG, http.StatusBadRequest},
		"not png":   {"secret", testMeta, []byte("GIF89a"), http.StatusBadRequest},
		"too large": {"secret", testMeta, append(testPNG[:len(testPNG):len(testPNG)], make([]byte, maxBody)...), http.StatusRequestEntityTooLarge},
	} {
		if rec := post(t, h, tc.token, tc.meta, tc.image); rec.Code != tc.want {
			t.Errorf("%s: %d, want %d: %s", name, rec.Code, tc.want, rec.Body)
		}
	}
	if rec := post(t, h, "secret", testMeta, testPNG, File{"", []byte("x")}); rec.Code != http.StatusBadRequest {
		t.Errorf("file without name: %d", rec.Code)
	}
	if rec := send(h, "secret", http.MethodPost, "/v1/reports", "text/plain", strings.NewReader("x")); rec.Code != http.StatusBadRequest {
		t.Errorf("not multipart: %d", rec.Code)
	}
	if len(r.queue) != 0 {
		t.Errorf("queue = %d", len(r.queue))
	}
}
