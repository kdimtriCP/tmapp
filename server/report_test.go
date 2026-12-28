package server

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func newReports(t *testing.T, gitea *fakeGitea, jev http.HandlerFunc) *Reports {
	t.Helper()
	jevServer := httptest.NewServer(jev)
	t.Cleanup(jevServer.Close)
	triage, err := NewTriage(testRegistry(t), JevConfig{URL: jevServer.URL, Key: "k", Model: "m", MinConfidence: 0.5})
	if err != nil {
		t.Fatal(err)
	}
	reports, err := NewReports(t.TempDir(), triage, gitea.tracker(t))
	if err != nil {
		t.Fatal(err)
	}
	return reports
}

func waitState(t *testing.T, r *Reports, id, want string) Status {
	t.Helper()
	for range 200 {
		status, err := r.status(id)
		if err != nil {
			t.Fatal(err)
		}
		if status.State == want {
			return status
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("report did not reach %q", want)
	return Status{}
}

func startQueue(t *testing.T, r *Reports) {
	ctx, cancel := context.WithCancel(context.Background())
	stopped := make(chan struct{})
	go func() { r.Run(ctx); close(stopped) }()
	t.Cleanup(func() { cancel(); <-stopped })
}

func TestReportDoneRemovesFiles(t *testing.T) {
	gitea := &fakeGitea{}
	r := newReports(t, gitea, jevAnswer("shop", 0.9))
	startQueue(t, r)
	if err := r.Add(testID, []byte(testMeta), testPNG, []File{{"a.log", []byte("one")}}); err != nil {
		t.Fatal(err)
	}
	status := waitState(t, r, testID, StateDone)
	if status.IssueURL != "http://tracker/1" {
		t.Errorf("issue url = %q", status.IssueURL)
	}
	for range 100 {
		if entries, err := os.ReadDir(filepath.Join(r.dir, testID)); err == nil && len(entries) == 1 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	entries, err := os.ReadDir(filepath.Join(r.dir, testID))
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) != 1 || entries[0].Name() != statusFile {
		t.Errorf("files left: %v", entries)
	}
	if err := r.Add(testID, []byte(testMeta), testPNG, []File{{"a.log", []byte("one")}}); err != nil {
		t.Fatal(err)
	}
	waitState(t, r, testID, StateDone)
	if len(gitea.attached) != 2 || gitea.attached[1].Name != "a.log" || string(gitea.attached[1].Data) != "one" {
		t.Errorf("attached %v", gitea.attached)
	}
	if len(r.queue) != 0 || gitea.created != 1 {
		t.Errorf("repeat started again: queue %d, created %d", len(r.queue), gitea.created)
	}
}

func TestReportFailedKeepsFiles(t *testing.T) {
	gitea := &fakeGitea{broken: true}
	r := newReports(t, gitea, jevAnswer("shop", 0.9))
	startQueue(t, r)
	if err := r.Add(testID, []byte(testMeta), testPNG, []File{{"a.log", []byte("one")}}); err != nil {
		t.Fatal(err)
	}
	if status := waitState(t, r, testID, StateFailed); status.Error == "" {
		t.Error("no error text")
	}
	for _, name := range []string{metaFile, imageFile, filesFile, "0"} {
		if _, err := os.Stat(filepath.Join(r.dir, testID, name)); err != nil {
			t.Error(err)
		}
	}
}

func TestReportResumesAfterRestart(t *testing.T) {
	for _, state := range []string{StateReceived, StateRunning} {
		gitea := &fakeGitea{}
		r := newReports(t, gitea, jevAnswer("shop", 0.9))
		if err := r.Add(testID, []byte(testMeta), testPNG, []File{{"a.log", []byte("one")}}); err != nil {
			t.Fatal(err)
		}
		<-r.queue
		if err := r.setStatus(testID, Status{State: state}); err != nil {
			t.Fatal(err)
		}
		startQueue(t, r)
		waitState(t, r, testID, StateDone)
	}
}
