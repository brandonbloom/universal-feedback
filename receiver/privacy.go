package receiver

import (
	"encoding/json"
	"errors"
	"net/http"
	"slices"

	"github.com/brandonbloom/universal-feedback/legacy"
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
	review := legacy.Screening{Flags: []string{}}
	review.ScanText(data)
	return privacyCheck{Location: location, Index: index, Status: "screened", Flags: review.Flags}
}

// Increment when screening rules or supported encodings change.
const screeningVersion = 1

type fileReview struct {
	Version   int
	Digest    string
	Screening legacy.Screening
}

func (v *record) screen(a legacy.Artifact, data []byte) fileReview {
	f := fileReview{
		Version:   screeningVersion,
		Digest:    a.SHA256,
		Screening: legacy.Screening{Flags: []string{}},
	}
	f.Screening.ScanFile(a, data)
	if v.Files == nil {
		v.Files = make(map[uuid.UUID]fileReview)
	}
	if previous, ok := v.Files[a.ID]; ok {
		v.Review.Unchecked -= previous.Screening.Unchecked
	}
	v.Files[a.ID] = f
	for _, flag := range f.Screening.Flags {
		if !slices.Contains(v.Review.Flags, flag) {
			v.Review.Flags = append(v.Review.Flags, flag)
		}
	}
	slices.Sort(v.Review.Flags)
	v.Review.Unchecked += f.Screening.Unchecked
	return f
}

var errNeedsScreening = errors.New("missing file screening")

func (r *Receiver) privacy(w http.ResponseWriter, req *http.Request) {
	id, err := uuid.Parse(req.PathValue("id"))
	if err != nil {
		w.WriteHeader(422)
		return
	}
	status := 200
	var checks []privacyCheck
	review := func(tx *bolt.Tx) error {
		checks = nil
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
				f := v.Files[a.ID]
				if f.Version != screeningVersion || f.Digest != a.SHA256 || f.Screening.Flags == nil {
					if !tx.Writable() {
						return errNeedsScreening
					}
					data, err := payload(b, a)
					if err != nil {
						return err
					}
					f = v.screen(a, data)
				}
				if f.Screening.Unchecked != 0 {
					check.Status = "unchecked"
				} else {
					check.Status = "screened"
					check.Flags = f.Screening.Flags
				}
			}
			checks = append(checks, check)
		}
		for i, n := range v.Notes {
			checks = append(checks, textCheck("note", i+1, []byte(n.Message)))
		}
		if tx.Writable() {
			// Replace the legacy aggregate only after every complete file was verified or cached.
			v.Review = legacy.Screening{}
			for _, check := range checks {
				if check.Status == "unchecked" {
					v.Review.Unchecked++
				}
				v.Review.Flags = append(v.Review.Flags, check.Flags...)
			}
			slices.Sort(v.Review.Flags)
			v.Review.Flags = slices.Compact(v.Review.Flags)
			return save(b, v)
		}
		return nil
	}
	if err = r.db.View(review); errors.Is(err, errNeedsScreening) {
		// Reload under the writer lock so excision or late evidence wins.
		err = r.db.Update(review)
	}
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
