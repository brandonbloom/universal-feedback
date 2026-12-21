package receiver

import (
	"encoding/json"
	"net/http"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/google/uuid"
	bolt "go.etcd.io/bbolt"
)

// Use positions rather than filenames or matched text in notices.
type privacyCheck struct {
	Location string   `json:"location"`
	Index    int      `json:"index,omitempty"`
	Status   string   `json:"status"`
	Flags    []string `json:"flags"`
}

func textCheck(location string, index int, data []byte) privacyCheck {
	review := ufb.Screening{Flags: []string{}}
	review.ScanText(data)
	return privacyCheck{Location: location, Index: index, Status: "screened", Flags: review.Flags}
}

func (r *Receiver) privacy(w http.ResponseWriter, req *http.Request) {
	id, err := uuid.Parse(req.PathValue("id"))
	if err != nil {
		w.WriteHeader(422)
		return
	}
	status := 200
	var checks []privacyCheck
	err = r.db.View(func(tx *bolt.Tx) error {
		b := tx.Bucket(id[:])
		if b == nil {
			status = 404
			return nil
		}
		v, err := load(b)
		if err != nil {
			return err
		}
		if v.ErasedAt != "" {
			status = 410
			return nil
		}
		metadata, err := json.Marshal(v.Manifest)
		if err != nil {
			return err
		}
		checks = append(checks, textCheck("manifest", 0, metadata))
		for i, a := range v.Manifest.Artifacts {
			check := privacyCheck{Location: "attachment", Index: i + 1, Status: "pending", Flags: []string{}}
			if v.Transfers[i].Complete {
				data, err := payload(b, a)
				if err != nil {
					return err
				}
				if ufb.CanScan(a, data) {
					check = textCheck("attachment", i+1, data)
				} else {
					check.Status = "unchecked"
				}
			}
			checks = append(checks, check)
		}
		for i, n := range v.Notes {
			checks = append(checks, textCheck("note", i+1, []byte(n.Message)))
		}
		return nil
	})
	if err != nil {
		w.WriteHeader(500)
		return
	}
	if status != 200 {
		w.WriteHeader(status)
		return
	}
	respond(w, checks)
}
