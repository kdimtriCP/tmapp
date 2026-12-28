package server

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"time"

	"gopkg.in/yaml.v3"
)

const noProject = "none"

type Registry struct {
	Fallback string    `yaml:"fallback"`
	Projects []Project `yaml:"projects"`
}

type Project struct {
	Name    string `yaml:"name"`
	Tracker struct {
		Label string `yaml:"label"`
	} `yaml:"tracker"`
	Hints map[string]any `yaml:"hints"`
}

type Verdict struct {
	Label   string
	Unknown string
}

type JevConfig struct {
	URL           string
	Key           string
	Model         string
	MinConfidence float64
}

type Triage struct {
	jev      JevConfig
	client   *http.Client
	labels   map[string]string
	criteria map[string]any
	fallback string
}

func LoadRegistry(path string) (Registry, error) {
	var reg Registry
	data, err := os.ReadFile(path)
	if err != nil {
		return reg, err
	}
	return reg, yaml.Unmarshal(data, &reg)
}

func NewTriage(reg Registry, jev JevConfig) (*Triage, error) {
	t := &Triage{
		jev:      jev,
		client:   &http.Client{Timeout: 10 * time.Second},
		labels:   map[string]string{},
		criteria: map[string]any{noProject: "No listed project fits the evidence"},
	}
	for _, p := range reg.Projects {
		if p.Name == "" || p.Tracker.Label == "" {
			return nil, fmt.Errorf("registry: project %q needs name and tracker.label", p.Name)
		}
		if p.Name == reg.Fallback {
			t.fallback = p.Tracker.Label
			continue
		}
		t.labels[p.Name] = p.Tracker.Label
		t.criteria[p.Name] = p.Hints
	}
	if t.fallback == "" {
		return nil, fmt.Errorf("registry: fallback project %q is not listed", reg.Fallback)
	}
	return t, nil
}

func (t *Triage) Choose(ctx context.Context, meta Meta) Verdict {
	choice, confidence, err := t.ask(ctx, meta)
	log := slog.With("report", meta.ID)
	if err != nil {
		log.Error("jev", "err", err)
		return Verdict{Label: t.fallback, Unknown: "Jev не ответил"}
	}
	log.Info("jev", "choice", choice, "confidence", confidence)
	label, ok := t.labels[choice]
	if !ok {
		return Verdict{Label: t.fallback, Unknown: "ни один проект не подошел"}
	}
	if confidence < t.jev.MinConfidence {
		return Verdict{Label: t.fallback, Unknown: fmt.Sprintf("Jev предлагает %s, уверенность %.2f", choice, confidence)}
	}
	return Verdict{Label: label}
}

func (t *Triage) ask(ctx context.Context, meta Meta) (string, float64, error) {
	app := map[string]string{}
	for name, value := range map[string]string{
		"bundle_id":    meta.App.BundleID,
		"name":         meta.App.Name,
		"window_title": meta.App.WindowTitle,
		"url":          pageAddress(meta.App.URL),
		"screen":       meta.App.Screen,
	} {
		if value != "" {
			app[name] = value
		}
	}
	body, err := json.Marshal(map[string]any{
		"model": t.jev.Model,
		"state": map[string]any{"report_text": meta.Text, "app": app},
		"questions": map[string]any{"project": map[string]any{
			"type": "choice",
			"instructions": "A user reported a bug. `app` is the application that was active, `report_text` is what the user wrote (Russian)." +
				" Which project does the bug belong to?",
			"criteria": t.criteria,
		}},
	})
	if err != nil {
		return "", 0, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, t.jev.URL, bytes.NewReader(body))
	if err != nil {
		return "", 0, err
	}
	req.Header.Set("Authorization", "Bearer "+t.jev.Key)
	req.Header.Set("Content-Type", "application/json")
	resp, err := t.client.Do(req)
	if err != nil {
		return "", 0, err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		return "", 0, err
	}
	if resp.StatusCode != http.StatusOK {
		return "", 0, fmt.Errorf("%s: %s", resp.Status, data)
	}
	var out struct {
		Answers map[string]struct {
			Choice     string  `json:"choice"`
			Confidence float64 `json:"confidence"`
		} `json:"answers"`
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return "", 0, err
	}
	answer := out.Answers["project"]
	return answer.Choice, answer.Confidence, nil
}

func pageAddress(raw string) string {
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" {
		return ""
	}
	return u.Scheme + "://" + u.Host + u.Path
}
