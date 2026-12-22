package legacy

import (
	"encoding/json"
	"testing"
)

func TestMediaComments(t *testing.T) {
	d := NewDraft("Playback")
	if err := d.Attach("clip.mp4", "video/mp4", "file", []byte{1}); err != nil {
		t.Fatal(err)
	}
	id := d.Manifest.Artifacts[0].ID
	start, end := int64(0), int64(250)
	c := MediaComment{
		ArtifactID: id,
		Comment:    "Here",
		Point:      &MediaPoint{0, 0.5},
		StartMS:    &start, EndMS: &end,
	}
	bad := c
	bad.EndMS = &start
	if d.Annotate([]MediaComment{c, bad}) == nil || len(d.Parts) != 1 {
		t.Fatal("invalid range modified draft")
	}
	if err := d.Annotate([]MediaComment{c}); err != nil {
		t.Fatal(err)
	}
	file := d.Manifest.Artifacts[1]
	var result struct {
		Comments []struct {
			ArtifactID string
			Time       map[string]string
			Region     MediaPoint
		}
	}
	if err := json.Unmarshal(d.Parts[file.ID], &result); err != nil {
		t.Fatal(err)
	}
	got := result.Comments[0]
	if file.Profile != "annotations" || got.ArtifactID != id.String() || got.Time["end"] != "250ms" || got.Region.Y != 0.5 {
		t.Fatal(got)
	}
}
