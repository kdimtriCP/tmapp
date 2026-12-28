package main

import (
	"context"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/kdimtriCP/tmapp/server"
)

func main() {
	if err := run(); err != nil {
		slog.Error("tm", "err", err)
		os.Exit(1)
	}
}

func run() error {
	env := map[string]string{}
	for _, name := range []string{
		"TM_ADDR", "TM_DATA", "TM_JEV_URL", "TM_JEV_MODEL", "TM_MIN_CONFIDENCE", "TM_TRACKER_REPO", "TM_TRACKER_TOKEN_FILE",
		"TROUBLEMAKER_PASSWORD", "TYPESAFEAPIKEY_PASSWORD",
	} {
		env[name] = os.Getenv(name)
		if env[name] == "" {
			return fmt.Errorf("%s is not set", name)
		}
	}
	minConfidence, err := strconv.ParseFloat(env["TM_MIN_CONFIDENCE"], 64)
	if err != nil {
		return err
	}
	trackerToken, err := os.ReadFile(env["TM_TRACKER_TOKEN_FILE"])
	if err != nil {
		return err
	}
	registry, err := server.LoadRegistry(filepath.Join(env["TM_DATA"], "projects.yaml"))
	if err != nil {
		return err
	}
	triage, err := server.NewTriage(registry, server.JevConfig{
		URL:           env["TM_JEV_URL"],
		Key:           env["TYPESAFEAPIKEY_PASSWORD"],
		Model:         env["TM_JEV_MODEL"],
		MinConfidence: minConfidence,
	})
	if err != nil {
		return err
	}
	tracker := server.NewTracker(env["TM_TRACKER_REPO"], strings.TrimSpace(string(trackerToken)))
	reports, err := server.NewReports(filepath.Join(env["TM_DATA"], "reports"), triage, tracker)
	if err != nil {
		return err
	}

	failed := make(chan error, 2)
	go func() { failed <- reports.Run(context.Background()) }()
	srv := &http.Server{
		Addr:              env["TM_ADDR"],
		Handler:           server.Handler(env["TROUBLEMAKER_PASSWORD"], reports),
		ReadHeaderTimeout: 10 * time.Second,
	}
	go func() { failed <- srv.ListenAndServe() }()
	slog.Info("listening", "addr", srv.Addr)
	return <-failed
}
