package legacy

import (
	"encoding/json"
	"errors"
	"fmt"
	"strings"

	"github.com/google/uuid"
)

// MediaPoint locates a point in the displayed frame, measured from the top left.
type MediaPoint struct {
	X float64 `json:"x"`
	Y float64 `json:"y"`
}

// MediaComment targets selected media. Times are offsets in milliseconds.
// Omit EndMS for an instant. A range excludes its end.
type MediaComment struct {
	ArtifactID     uuid.UUID
	Comment        string
	Point          *MediaPoint
	StartMS, EndMS *int64
}

// Annotate adds a single annotations artifact after checking all references.
// Prepare it once after selecting media and reuse the draft for retries.
func (d *Draft) Annotate(comments []MediaComment) error {
	if len(comments) < 1 || len(comments) > 256 {
		return errors.New("expected 1 to 256 media comments")
	}
	kinds := make(map[uuid.UUID]string)
	for _, a := range d.Manifest.Artifacts {
		kinds[a.ID], _, _ = strings.Cut(a.MediaType, "/")
	}
	entries := make([]map[string]any, 0, len(comments))
	for i, c := range comments {
		kind := kinds[c.ArtifactID]
		if !valid(c.Comment, 4096) || (kind != "image" && kind != "video" && kind != "audio") {
			return fmt.Errorf("invalid comment or target at index %d", i)
		}
		e := map[string]any{
			"id":         uuid.New(),
			"comment":    c.Comment,
			"artifactId": c.ArtifactID,
		}
		if p := c.Point; p != nil {
			if kind == "audio" || !(p.X >= 0 && p.X < 1 && p.Y >= 0 && p.Y < 1) {
				return fmt.Errorf("invalid media point at index %d", i)
			}
			e["region"] = p
		}
		if c.StartMS != nil || c.EndMS != nil {
			const maxMS = 1<<53 - 1
			if kind == "image" || c.StartMS == nil || *c.StartMS < 0 || *c.StartMS > maxMS {
				return fmt.Errorf("invalid media start at index %d", i)
			}
			span := map[string]string{"start": fmt.Sprintf("%dms", *c.StartMS)}
			if end := c.EndMS; end != nil {
				if *end <= *c.StartMS || *end > maxMS {
					return fmt.Errorf("invalid media end at index %d", i)
				}
				span["end"] = fmt.Sprintf("%dms", *end)
			}
			e["time"] = span
		}
		entries = append(entries, e)
	}
	data, err := json.Marshal(map[string]any{
		"$schema":  schemaPrefix + "annotations.schema.json",
		"comments": entries,
	})
	if err != nil {
		return err
	}
	return d.Attach("annotations.json", "application/json", "annotations", data)
}
