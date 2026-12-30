package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"errors"
	"fmt"
	"net/url"
	"regexp"
	"strings"
	"sync"
	"time"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/urfave/cli/v3"
)

func mcpCommand() *cli.Command {
	var origin, queue string
	return &cli.Command{Name: "mcp", Category: sending, Usage: "let an AI agent write and send reports, over stdio",
		Flags: []cli.Flag{
			&cli.StringFlag{Name: "receiver", Usage: "HTTPS origin or loopback HTTP `ORIGIN`", Required: true, Destination: &origin},
			&cli.StringFlag{Name: "queue", Usage: "private local dogfood `DIRECTORY` (operator mode)", Destination: &queue},
		},
		Action: takes(0, 0, func(ctx context.Context, _ *cli.Command) error {
			var server *mcp.Server
			var err error
			if queue != "" {
				server, err = queueServer(origin, queue)
			} else {
				server, err = feedbackServer(origin, 100)
			}
			if err != nil {
				return err
			}
			return server.Run(ctx, &mcp.StdioTransport{})
		})}
}

type draftInput struct {
	Message string `json:"message" jsonschema:"what the reporter wants to say, in Markdown"`
	Subject string `json:"subject,omitempty" jsonschema:"one line that sums it up"`
	App     string `json:"app,omitempty" jsonschema:"app the report is about"`
	Version string `json:"version,omitempty" jsonschema:"version of that app"`
}
type draftKey struct {
	ID string `json:"draft_id"`
}
type reportKey struct {
	ID string `json:"id"`
}

// destination is what the reporter approves. Everything but Send is the site's
// own claim.
type destination struct {
	Send       string `json:"send" jsonschema:"address the report goes to, or empty while the receiver can't be reached"`
	Name       string `json:"name,omitempty"`
	Visibility string `json:"visibility" jsonschema:"public, private or unknown"`
	Privacy    string `json:"privacy,omitempty"`
}
type preview struct {
	ID          string              `json:"draft_id"`
	Destination destination         `json:"destination"`
	Fields      map[string]string   `json:"fields"`
	Message     string              `json:"message"`
	Flags       map[string][]string `json:"reviewFlags"`
}
type exportResult struct {
	Filename string `json:"filename"`
	Data     string `json:"dataBase64"`
}
type sentResult struct {
	ID        string `json:"id"`
	Page      string `json:"page,omitempty" jsonschema:"web page where the reporter can follow the report"`
	CanFollow bool   `json:"canFollow" jsonschema:"whether read_feedback works for it"`
}
type readResult struct {
	ID         string    `json:"id"`
	Received   time.Time `json:"received"`
	NeedsReply bool      `json:"needsReply"`
	Messages   int       `json:"messageCount"`
}

// draftState keeps what the reporter last saw beside the draft.
type draftState struct {
	draft *ufb.Draft
	shown preview
}

// One stdio session owns its drafts and the bounded set of readable reports.
type feedbackSession struct {
	mu      sync.Mutex
	address string
	limit   int
	drafts  map[string]*draftState
	recent  []string
	sent    map[string]string // Report address by ID, empty if there is none.
}

func feedbackServer(address string, limit int) (*mcp.Server, error) {
	u, err := url.Parse(address)
	if err != nil || u.Hostname() == "" || u.User != nil || strings.ContainsAny(address, "?#") || (u.EscapedPath() != "" && u.EscapedPath() != "/") {
		return nil, errors.New("mcp requires -receiver SITE without credentials, path, query or fragment")
	}
	local := u.Hostname() == "127.0.0.1" || u.Hostname() == "localhost" || u.Hostname() == "::1"
	if u.Scheme != "https" && !(local && u.Scheme == "http") {
		return nil, errors.New("use HTTPS or loopback HTTP")
	}
	f := &feedbackSession{address: address, limit: limit, drafts: map[string]*draftState{}, sent: map[string]string{}}
	s := mcp.NewServer(&mcp.Implementation{Name: "Universal Feedback Bus", Version: "0.2.0"}, nil)
	yes, no := true, false
	mcp.AddTool(s, &mcp.Tool{
		Name:        "draft_feedback",
		Description: "Prepare a local text draft for review. Include app only by choice. This reads the receiver's public description. Nothing about the report is sent.",
		Annotations: &mcp.ToolAnnotations{OpenWorldHint: &yes, DestructiveHint: &no},
	}, f.draft)
	mcp.AddTool(s, &mcp.Tool{
		Name:        "review_feedback",
		Description: "Show a draft with its current destination, visibility and screening categories.",
		Annotations: &mcp.ToolAnnotations{ReadOnlyHint: true, OpenWorldHint: &yes},
	}, f.review)
	mcp.AddTool(s, &mcp.Tool{
		Name:        "export_feedback",
		Description: "Return the local draft as a base64 .ufb file without file or network access.",
		Annotations: &mcp.ToolAnnotations{ReadOnlyHint: true, OpenWorldHint: &no},
	}, f.export)
	mcp.AddTool(s, &mcp.Tool{
		Name:        "discard_feedback",
		Description: "Forget a pending draft locally. This cannot retract a delivery.",
		Annotations: &mcp.ToolAnnotations{OpenWorldHint: &no, DestructiveHint: &yes},
	}, f.discard)
	mcp.AddTool(s, &mcp.Tool{
		Name:        "send_feedback",
		Description: "Send only after the user approves the displayed report and destination.",
		Annotations: &mcp.ToolAnnotations{OpenWorldHint: &yes, DestructiveHint: &no},
	}, f.send)
	mcp.AddTool(s, &mcp.Tool{
		Name:        "read_feedback",
		Description: "Check a report sent in this session. The receiver's own words are left out.",
		Annotations: &mcp.ToolAnnotations{OpenWorldHint: &yes, ReadOnlyHint: true},
	}, f.read)
	return s, nil
}

var errDraft = errors.New("unknown or expired draft")

// discover asks the receiver where reports go now.
func (f *feedbackSession) discover(ctx context.Context) (*ufb.Site, destination, error) {
	site, err := ufb.Client{}.Discover(ctx, f.address)
	if err != nil {
		return nil, destination{Visibility: "unknown"}, errors.New("cannot read the receiver's description")
	}
	if site.Send.URL == "" {
		return nil, destination{Visibility: "unknown"}, errors.New("the receiver only takes email")
	}
	to := destination{Send: site.Send.URL, Name: site.Name, Visibility: site.Visibility, Privacy: site.Privacy}
	if to.Visibility == "" {
		to.Visibility = "unknown"
	}
	return site, to, nil
}

func (f *feedbackSession) draft(ctx context.Context, _ *mcp.CallToolRequest, in draftInput) (*mcp.CallToolResult, preview, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if len(f.drafts) >= f.limit {
		return nil, preview{}, errors.New("draft limit reached, send or discard a draft first")
	}
	d := ufb.NewDraft(in.Message)
	for name, value := range map[string]string{"subject": in.Subject, "app": in.App, "version": in.Version} {
		if value != "" {
			d.Fields[name] = value
		}
	}
	r, err := d.Report()
	if err != nil {
		return nil, preview{}, err
	}
	found, err := r.Screen()
	if err != nil {
		return nil, preview{}, err
	}
	// Writing works without the receiver. Sending waits until it can be shown.
	_, to, _ := f.discover(ctx)
	id := d.Fields["id"]
	f.drafts[id] = &draftState{d, preview{ID: id, Destination: to, Fields: d.Fields, Message: d.Message, Flags: found.Flags}}
	return nil, f.drafts[id].shown, nil
}

func (f *feedbackSession) review(ctx context.Context, _ *mcp.CallToolRequest, key draftKey) (*mcp.CallToolResult, preview, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	state := f.drafts[key.ID]
	if state == nil {
		return nil, preview{}, errDraft
	}
	_, state.shown.Destination, _ = f.discover(ctx)
	return nil, state.shown, nil
}

func (f *feedbackSession) export(_ context.Context, _ *mcp.CallToolRequest, key draftKey) (*mcp.CallToolResult, exportResult, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	state := f.drafts[key.ID]
	if state == nil {
		return nil, exportResult{}, errDraft
	}
	var buf bytes.Buffer
	if _, err := state.draft.WriteTo(&buf); err != nil {
		return nil, exportResult{}, err
	}
	return nil, exportResult{Filename: bundleFilename(state.draft), Data: base64.StdEncoding.EncodeToString(buf.Bytes())}, nil
}

var filenameSeparator = regexp.MustCompile("[^A-Za-z0-9]+")
var reservedFilename = regexp.MustCompile("^(con|prn|aux|nul|com[0-9]|lpt[0-9])$")

func bundleFilename(d *ufb.Draft) string {
	slug := strings.Trim(filenameSeparator.ReplaceAllString(d.Fields["subject"], "-"), "-")
	slug = strings.ToLower(strings.TrimSuffix(slug[:min(len(slug), 48)], "-"))
	if slug == "" || reservedFilename.MatchString(slug) {
		slug = d.Fields["id"]
	}
	return slug + ".ufb"
}

func (f *feedbackSession) discard(_ context.Context, _ *mcp.CallToolRequest, key draftKey) (*mcp.CallToolResult, reportKey, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.drafts[key.ID] == nil {
		return nil, reportKey{}, errDraft
	}
	delete(f.drafts, key.ID)
	return nil, reportKey{ID: key.ID}, nil
}

func (f *feedbackSession) send(ctx context.Context, _ *mcp.CallToolRequest, key draftKey) (*mcp.CallToolResult, sentResult, error) {
	// Serialize sends and discards so a draft cannot be consumed twice.
	f.mu.Lock()
	defer f.mu.Unlock()
	state := f.drafts[key.ID]
	if state == nil {
		return nil, sentResult{}, errDraft
	}
	site, to, err := f.discover(ctx)
	if err != nil {
		return nil, sentResult{}, err
	}
	if to != state.shown.Destination {
		return nil, sentResult{}, errors.New("the destination changed since the draft was shown, call review_feedback and ask again")
	}
	r, err := state.draft.Report()
	if err != nil {
		return nil, sentResult{}, err
	}
	sent, err := ufb.Client{}.Send(ctx, site, r)
	if sent == nil {
		if refused := (*ufb.StatusError)(nil); errors.As(err, &refused) && refused.Code < 500 {
			return nil, sentResult{}, fmt.Errorf("the receiver refused the report with status %d", refused.Code)
		}
		return nil, sentResult{}, errors.New("delivery uncertain, retry the same draft")
	}
	if err != nil { // It arrived, but the answer's links can't be trusted.
		sent = &ufb.Sent{}
	}
	delete(f.drafts, key.ID)
	f.sent[key.ID] = sent.Report
	f.recent = append(f.recent, key.ID)
	if len(f.recent) > f.limit {
		delete(f.sent, f.recent[0])
		f.recent = f.recent[1:]
	}
	return nil, sentResult{ID: key.ID, Page: sent.Page, CanFollow: sent.Report != ""}, nil
}

func (f *feedbackSession) read(ctx context.Context, _ *mcp.CallToolRequest, key reportKey) (*mcp.CallToolResult, readResult, error) {
	f.mu.Lock()
	address, ok := f.sent[key.ID]
	f.mu.Unlock()
	if !ok {
		return nil, readResult{}, errors.New("no recent delivery in this session")
	}
	if address == "" {
		return nil, readResult{}, errors.New("this receiver doesn't let you follow reports")
	}
	t, err := ufb.Client{}.Read(ctx, address)
	if err != nil || t.ID != key.ID {
		return nil, readResult{}, errors.New("cannot check the report at the receiver")
	}
	return nil, readResult{ID: key.ID, Received: t.Received, NeedsReply: t.NeedsReply, Messages: len(t.Messages)}, nil
}
