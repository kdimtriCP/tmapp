package server

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"maps"
	"mime/multipart"
	"net/http"
	"slices"
	"strings"
	"time"
)

const maxTitle = 80

type Tracker struct {
	repo   string
	token  string
	client *http.Client
}

type issue struct {
	Number  int64             `json:"number"`
	HTMLURL string            `json:"html_url"`
	Body    string            `json:"body"`
	Assets  []json.RawMessage `json:"assets"`
}

func NewTracker(repo, token string) *Tracker {
	return &Tracker{repo: repo, token: token, client: &http.Client{Timeout: 30 * time.Second}}
}

func (t *Tracker) File(ctx context.Context, meta Meta, verdict Verdict, files []File) (string, error) {
	found, err := t.find(ctx, meta.ID)
	if err != nil {
		return "", err
	}
	if found == nil {
		found, err = t.create(ctx, meta, verdict)
		if err != nil {
			return "", err
		}
	}
	for _, f := range files[min(len(found.Assets), len(files)):] {
		if err := t.attach(ctx, found.Number, f); err != nil {
			return "", err
		}
	}
	return found.HTMLURL, nil
}

func (t *Tracker) find(ctx context.Context, id string) (*issue, error) {
	var issues []issue
	if err := t.call(ctx, http.MethodGet, "/issues?state=all&created_by=troublemaker&limit=50", "", nil, &issues); err != nil {
		return nil, err
	}
	for _, i := range issues {
		if strings.Contains(i.Body, marker(id)) {
			return &i, nil
		}
	}
	return nil, nil
}

func (t *Tracker) create(ctx context.Context, meta Meta, verdict Verdict) (*issue, error) {
	var labels []struct {
		ID   int64  `json:"id"`
		Name string `json:"name"`
	}
	if err := t.call(ctx, http.MethodGet, "/labels?limit=50", "", nil, &labels); err != nil {
		return nil, err
	}
	ids := map[string]int64{}
	for _, l := range labels {
		ids[l.Name] = l.ID
	}
	id, ok := ids[verdict.Label]
	if !ok {
		verdict.Unknown = "в трекере нет метки " + verdict.Label
		id = ids["p/inbox"]
	}
	body, err := json.Marshal(map[string]any{
		"title":  issueTitle(meta),
		"body":   issueBody(meta, verdict),
		"labels": []int64{id},
	})
	if err != nil {
		return nil, err
	}
	var created issue
	return &created, t.call(ctx, http.MethodPost, "/issues", "application/json", bytes.NewReader(body), &created)
}

func (t *Tracker) attach(ctx context.Context, number int64, file File) error {
	var body bytes.Buffer
	form := multipart.NewWriter(&body)
	part, err := form.CreateFormFile("attachment", file.Name)
	if err != nil {
		return err
	}
	if _, err := part.Write(file.Data); err != nil {
		return err
	}
	if err := form.Close(); err != nil {
		return err
	}
	return t.call(ctx, http.MethodPost, fmt.Sprintf("/issues/%d/assets", number), form.FormDataContentType(), &body, nil)
}

func (t *Tracker) call(ctx context.Context, method, path, contentType string, body io.Reader, out any) error {
	req, err := http.NewRequestWithContext(ctx, method, t.repo+path, body)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "token "+t.token)
	if contentType != "" {
		req.Header.Set("Content-Type", contentType)
	}
	resp, err := t.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		return err
	}
	if resp.StatusCode/100 != 2 {
		return fmt.Errorf("tracker: %s %s: %s: %s", method, path, resp.Status, data)
	}
	if out == nil {
		return nil
	}
	return json.Unmarshal(data, out)
}

func marker(id string) string {
	return "<!-- tm:" + id + " -->"
}

func issueTitle(meta Meta) string {
	line, _, _ := strings.Cut(strings.TrimSpace(meta.Text), "\n")
	line = strings.TrimSpace(line)
	if line == "" {
		return "Снимок: " + meta.App.Name
	}
	if runes := []rune(line); len(runes) > maxTitle {
		return string(runes[:maxTitle-1]) + "…"
	}
	return line
}

func issueBody(meta Meta, verdict Verdict) string {
	var b strings.Builder
	if meta.Text != "" {
		b.WriteString(meta.Text + "\n\n")
	}
	if verdict.Unknown != "" {
		b.WriteString("Проект не опознан: " + verdict.Unknown + ".\n\n")
	}
	b.WriteString("| | |\n|---|---|\n")
	row := func(name, value string) {
		if value != "" {
			value = strings.NewReplacer("|", `\|`, "\r", " ", "\n", " ").Replace(value)
			b.WriteString("| " + name + " | " + value + " |\n")
		}
	}
	row("Приложение", strings.TrimSpace(meta.App.Name+" "+meta.App.Version))
	row("Bundle id", meta.App.BundleID)
	row("Окно", meta.App.WindowTitle)
	row("Экран", meta.App.Screen)
	row("URL", meta.App.URL)
	for _, key := range slices.Sorted(maps.Keys(meta.App.Context)) {
		row(strings.ReplaceAll(key, "|", `\|`), meta.App.Context[key])
	}
	row("Устройство", strings.TrimSpace(meta.Device.Host+" "+meta.Device.Model))
	row("ОС", meta.Device.OS)
	if !meta.SentAt.IsZero() {
		row("Время", meta.SentAt.Local().Format("2006-01-02 15:04:05 MST"))
	}
	b.WriteString("\n" + marker(meta.ID))
	return b.String()
}
