package receiver

import (
	"io"
	"mime"
	"net/http"
	"strconv"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/google/uuid"
)

// Bound the complete multipart body, including headers and delimiters.
const formLimit = 8 << 20

// form builds an inventory on behalf of a sender with only an HTTP form.
func (r *Receiver) form(w http.ResponseWriter, req *http.Request) {
	kind, _, err := mime.ParseMediaType(req.Header.Get("Content-Type"))
	if err != nil || kind != "multipart/form-data" {
		w.WriteHeader(415)
		return
	}
	reader, err := req.MultipartReader()
	if err != nil {
		w.WriteHeader(415)
		return
	}
	draft := legacy.NewDraft("")
	if keys := req.Header.Values("Idempotency-Key"); len(keys) > 0 {
		id, err := uuid.Parse(keys[0])
		if len(keys) != 1 || err != nil || id == uuid.Nil || id.String() != keys[0] {
			w.WriteHeader(422)
			return
		}
		draft.Manifest.ID = id
	}
	fields := map[string]*string{
		"message":             &draft.Manifest.Message,
		"title":               &draft.Manifest.Subject,
		"titleSource":         &draft.Manifest.SubjectSource,
		"subject":             &draft.Manifest.Subject,
		"subjectSource":       &draft.Manifest.SubjectSource,
		"app":                 &draft.Manifest.App,
		"reportingApp":        &draft.Manifest.ReportingApp,
		"reportingAppVersion": &draft.Manifest.ReportingAppVersion,
		"component":           &draft.Manifest.Component,
		"traceId":             &draft.Manifest.TraceID,
	}
	for {
		part, err := reader.NextRawPart()
		if err == io.EOF {
			break
		}
		if err != nil || part.Header.Get("Content-Transfer-Encoding") != "" {
			w.WriteHeader(422)
			return
		}
		name := part.FormName()
		data, err := io.ReadAll(part)
		if err != nil {
			w.WriteHeader(422)
			return
		}
		if name != "file" {
			dst := fields[name]
			// Accept either spelling for the entire form, never a mixture.
			required := true
			switch name {
			case "subject", "subjectSource":
				delete(fields, "title")
				delete(fields, "titleSource")
			case "title", "titleSource":
				delete(fields, "subject")
				delete(fields, "subjectSource")
			default:
				required = name == "reportingApp" || name == "reportingAppVersion"
			}
			if (required && len(data) == 0) || dst == nil || part.FileName() != "" {
				w.WriteHeader(422)
				return
			}
			*dst = string(data)
			delete(fields, name)
			continue
		}
		mediaType := "application/octet-stream"
		if header := part.Header.Get("Content-Type"); header != "" {
			mediaType, _, err = mime.ParseMediaType(header)
			if err != nil {
				w.WriteHeader(422)
				return
			}
		}
		if err := draft.Attach(part.FileName(), mediaType, "file", data); err != nil {
			w.WriteHeader(422)
			return
		}
		// A repeated form has the same ordered slots, even with a new MIME boundary.
		index := len(draft.Manifest.Artifacts) - 1
		a := &draft.Manifest.Artifacts[index]
		delete(draft.Parts, a.ID)
		a.ID = uuid.NewSHA1(draft.Manifest.ID, []byte(strconv.Itoa(index)))
		draft.Parts[a.ID] = data
	}
	if err := draft.Manifest.Validate(); err != nil {
		w.WriteHeader(422)
		return
	}
	r.store(w, req, draft.Manifest, draft.Parts)
}
