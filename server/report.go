package server

import (
	"context"
	"encoding/json"
	"errors"
	"io/fs"
	"log/slog"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const (
	StateReceived = "received"
	StateRunning  = "running"
	StateDone     = "done"
	StateFailed   = "failed"

	metaFile   = "meta.json"
	imageFile  = "image.png"
	filesFile  = "files.json"
	statusFile = "status.json"
)

var reportID = regexp.MustCompile(`^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$`)

type Meta struct {
	ID     string    `json:"id"`
	Source string    `json:"source"`
	SentAt time.Time `json:"sent_at"`
	Text   string    `json:"text"`
	App    App       `json:"app"`
	Device Device    `json:"device"`
}

type App struct {
	BundleID    string            `json:"bundle_id"`
	Name        string            `json:"name"`
	Version     string            `json:"version"`
	WindowTitle string            `json:"window_title"`
	URL         string            `json:"url"`
	Screen      string            `json:"screen"`
	Context     map[string]string `json:"context"`
}

type Device struct {
	OS    string `json:"os"`
	Host  string `json:"host"`
	Model string `json:"model"`
}

type File struct {
	Name string `json:"name"`
	Data []byte `json:"-"`
}

type Status struct {
	State    string `json:"state"`
	IssueURL string `json:"issue_url,omitempty"`
	Error    string `json:"error,omitempty"`
}

type Reports struct {
	dir     string
	triage  *Triage
	tracker *Tracker
	queue   chan string
}

func NewReports(dir string, triage *Triage, tracker *Tracker) (*Reports, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	return &Reports{dir: dir, triage: triage, tracker: tracker, queue: make(chan string, 1000)}, nil
}

func (r *Reports) Add(id string, meta, image []byte, files []File) error {
	tmp, err := os.MkdirTemp(r.dir, ".new-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	status, err := json.Marshal(Status{State: StateReceived})
	if err != nil {
		return err
	}
	names, err := json.Marshal(files)
	if err != nil {
		return err
	}
	contents := map[string][]byte{metaFile: meta, imageFile: image, filesFile: names, statusFile: status}
	for i, f := range files {
		contents[strconv.Itoa(i)] = f.Data
	}
	for name, data := range contents {
		if err := os.WriteFile(filepath.Join(tmp, name), data, 0o600); err != nil {
			return err
		}
	}
	err = os.Rename(tmp, filepath.Join(r.dir, id))
	if errors.Is(err, fs.ErrExist) {
		return nil
	}
	if err != nil {
		return err
	}
	r.queue <- id
	return nil
}

func (r *Reports) Run(ctx context.Context) error {
	pending, err := r.pending()
	if err != nil {
		return err
	}
	for _, id := range pending {
		r.process(ctx, id)
	}
	for {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case id := <-r.queue:
			r.process(ctx, id)
		}
	}
}

func (r *Reports) pending() ([]string, error) {
	entries, err := os.ReadDir(r.dir)
	if err != nil {
		return nil, err
	}
	var ids []string
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), ".") {
			continue
		}
		status, err := r.status(e.Name())
		if err != nil {
			return nil, err
		}
		if status.State == StateReceived || status.State == StateRunning {
			ids = append(ids, e.Name())
		}
	}
	return ids, nil
}

func (r *Reports) process(ctx context.Context, id string) {
	log := slog.With("report", id)
	status, err := r.status(id)
	if err != nil {
		log.Error("read status", "err", err)
		return
	}
	if status.State == StateDone || status.State == StateFailed {
		return
	}
	if err := r.setStatus(id, Status{State: StateRunning}); err != nil {
		log.Error("write status", "err", err)
		return
	}
	url, err := r.file(ctx, id)
	if err != nil {
		log.Error("report failed", "err", err)
		if err := r.setStatus(id, Status{State: StateFailed, Error: err.Error()}); err != nil {
			log.Error("write status", "err", err)
		}
		return
	}
	if err := r.setStatus(id, Status{State: StateDone, IssueURL: url}); err != nil {
		log.Error("write status", "err", err)
		return
	}
	entries, err := os.ReadDir(filepath.Join(r.dir, id))
	if err != nil {
		log.Error("list files", "err", err)
	}
	for _, e := range entries {
		if e.Name() == statusFile {
			continue
		}
		if err := os.Remove(filepath.Join(r.dir, id, e.Name())); err != nil {
			log.Error("remove", "err", err)
		}
	}
	log.Info("issue created", "url", url)
}

func (r *Reports) file(ctx context.Context, id string) (string, error) {
	data, err := os.ReadFile(filepath.Join(r.dir, id, metaFile))
	if err != nil {
		return "", err
	}
	var meta Meta
	if err := json.Unmarshal(data, &meta); err != nil {
		return "", err
	}
	image, err := os.ReadFile(filepath.Join(r.dir, id, imageFile))
	if err != nil {
		return "", err
	}
	data, err = os.ReadFile(filepath.Join(r.dir, id, filesFile))
	if err != nil {
		return "", err
	}
	var files []File
	if err := json.Unmarshal(data, &files); err != nil {
		return "", err
	}
	for i := range files {
		files[i].Data, err = os.ReadFile(filepath.Join(r.dir, id, strconv.Itoa(i)))
		if err != nil {
			return "", err
		}
	}
	attachments := append([]File{{Name: "screenshot.png", Data: image}}, files...)
	return r.tracker.File(ctx, meta, r.triage.Choose(ctx, meta), attachments)
}

func (r *Reports) status(id string) (Status, error) {
	var status Status
	data, err := os.ReadFile(filepath.Join(r.dir, id, statusFile))
	if err != nil {
		return status, err
	}
	return status, json.Unmarshal(data, &status)
}

func (r *Reports) setStatus(id string, status Status) error {
	data, err := json.Marshal(status)
	if err != nil {
		return err
	}
	path := filepath.Join(r.dir, id, statusFile)
	if err := os.WriteFile(path+".tmp", data, 0o600); err != nil {
		return err
	}
	return os.Rename(path+".tmp", path)
}

func (r *Reports) ServeStatus(w http.ResponseWriter, req *http.Request) {
	id := req.PathValue("id")
	if !reportID.MatchString(id) {
		http.NotFound(w, req)
		return
	}
	status, err := r.status(id)
	if errors.Is(err, fs.ErrNotExist) {
		http.NotFound(w, req)
		return
	}
	if err != nil {
		slog.Error("read status", "report", id, "err", err)
		http.Error(w, "read status", http.StatusInternalServerError)
		return
	}
	writeJSON(w, http.StatusOK, status)
}
