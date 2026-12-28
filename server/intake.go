package server

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
)

const maxBody = 20 << 20

func Handler(token string, reports *Reports) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/reports", reports.ServeIntake)
	mux.HandleFunc("GET /v1/reports/{id}", reports.ServeStatus)
	want := []byte("Bearer " + token)
	return http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if subtle.ConstantTimeCompare([]byte(req.Header.Get("Authorization")), want) != 1 {
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		mux.ServeHTTP(w, req)
	})
}

func (r *Reports) ServeIntake(w http.ResponseWriter, req *http.Request) {
	req.Body = http.MaxBytesReader(w, req.Body, maxBody)
	id, meta, image, files, err := readReport(req)
	if tooLarge := (*http.MaxBytesError)(nil); errors.As(err, &tooLarge) {
		http.Error(w, "report is larger than 20 MB", http.StatusRequestEntityTooLarge)
		return
	}
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	if err := r.Add(id, meta, image, files); err != nil {
		slog.Error("save report", "report", id, "err", err)
		http.Error(w, "save report", http.StatusInternalServerError)
		return
	}
	writeJSON(w, http.StatusAccepted, map[string]string{"id": id})
}

func readReport(req *http.Request) (id string, meta, image []byte, files []File, err error) {
	parts, err := req.MultipartReader()
	if err != nil {
		return "", nil, nil, nil, err
	}
	for {
		part, err := parts.NextPart()
		if err == io.EOF {
			break
		}
		if err != nil {
			return "", nil, nil, nil, err
		}
		data, err := io.ReadAll(part)
		if err != nil {
			return "", nil, nil, nil, err
		}
		switch part.FormName() {
		case "meta":
			meta = data
		case "image":
			image = data
		case "file":
			if part.FileName() == "" {
				return "", nil, nil, nil, errors.New("file: no filename")
			}
			files = append(files, File{Name: part.FileName(), Data: data})
		}
	}
	var parsed Meta
	if err := json.Unmarshal(meta, &parsed); err != nil {
		return "", nil, nil, nil, fmt.Errorf("meta: %w", err)
	}
	if !reportID.MatchString(parsed.ID) {
		return "", nil, nil, nil, errors.New("meta: id is not a UUID")
	}
	if http.DetectContentType(image) != "image/png" {
		return "", nil, nil, nil, errors.New("image: not a PNG")
	}
	return parsed.ID, meta, image, files, nil
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	if err := json.NewEncoder(w).Encode(v); err != nil {
		slog.Error("write response", "err", err)
	}
}
