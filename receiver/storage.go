package receiver

import (
	"bytes"
	"encoding/binary"
	"errors"

	"github.com/brandonbloom/universal-feedback/legacy"
	"github.com/google/uuid"
	bolt "go.etcd.io/bbolt"
)

// The history bucket's sequence tracks logical reservations. Charge the
// full declaration up front so partial transfers never compete for quota.
const inboxBudget uint64 = 4 << 30

var historyBucket = []byte("history-v1")

func (v *record) reservation() uint64 {
	size := uint64(256 << 10)
	for _, a := range v.Manifest.Artifacts {
		size += uint64(a.Size)
	}
	return size
}

func (v *record) historyKey() []byte {
	return append([]byte(v.Received), v.ID[:]...)
}

func (v *record) index(h *bolt.Bucket) error {
	if err := h.Put(v.historyKey(), v.ID[:]); err != nil {
		return err
	}
	return h.SetSequence(h.Sequence() + v.reservation())
}

func (v *record) unindex(h *bolt.Bucket) error {
	if !bytes.Equal(h.Get(v.historyKey()), v.ID[:]) || h.Sequence() < v.reservation() {
		return errors.New("inconsistent history")
	}
	if err := h.Delete(v.historyKey()); err != nil {
		return err
	}
	return h.SetSequence(h.Sequence() - v.reservation())
}

// Build once, atomically, without opening evidence. Existing reports retain
// their reservations even if an old inbox exceeds the admission budget.
func initializeHistory(tx *bolt.Tx) error {
	if tx.Bucket(historyBucket) != nil {
		return nil
	}
	h, err := tx.CreateBucket(historyBucket)
	if err != nil {
		return err
	}
	return tx.ForEach(func(k []byte, b *bolt.Bucket) error {
		if bytes.Equal(k, historyBucket) {
			return nil
		}
		v, err := load(b)
		if err != nil {
			return err
		}
		if !bytes.Equal(k, v.ID[:]) {
			return errors.New("invalid receipt key")
		}
		if v.ErasedAt != "" {
			return nil
		}
		return v.index(h)
	})
}

// Big-endian offsets preserve byte order during cursor iteration.
func chunkKey(id uuid.UUID, offset int64) []byte {
	return binary.BigEndian.AppendUint64(id[:], uint64(offset))
}

// Coalesce tiny requests into blocks. A legacy tail may start anywhere.
func appendChunk(b *bolt.Bucket, id uuid.UUID, offset int64, raw []byte) error {
	const block = 32 << 10
	if offset > 0 {
		c := b.Cursor()
		k, _ := c.Seek(chunkKey(id, offset))
		var tail []byte
		if k == nil {
			k, tail = c.Last()
		} else {
			k, tail = c.Prev()
		}
		if len(k) != 24 || !bytes.HasPrefix(k, id[:]) || binary.BigEndian.Uint64(k[16:]) != uint64(offset-int64(len(tail))) {
			return errDigest
		}
		if len(tail) < block {
			n := min(block-len(tail), len(raw))
			if err := b.Put(k, append(bytes.Clone(tail), raw[:n]...)); err != nil {
				return err
			}
			raw = raw[n:]
			offset += int64(n)
		}
	}
	for len(raw) > 0 {
		n := min(block, len(raw))
		if err := b.Put(chunkKey(id, offset), raw[:n]); err != nil {
			return err
		}
		offset += int64(n)
		raw = raw[n:]
	}
	return nil
}

func validProgress(v *record) bool {
	if v.Manifest.Validate() != nil || v.ID != v.Manifest.ID || len(v.Transfers) != len(v.Manifest.Artifacts) {
		return false
	}
	for i, a := range v.Manifest.Artifacts {
		t := v.Transfers[i]
		if t.ID != a.ID || t.Offset < 0 || t.Offset > a.Size || t.Complete != (t.Offset == a.Size) {
			return false
		}
	}
	return true
}

const maxNotes = 256
const maxNoteBytes = legacy.MaxManifest
