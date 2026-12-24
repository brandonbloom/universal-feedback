package ufb

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"net"
	"net/http"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"
)

// Site is a site's description of where its feedback goes. These are the site's
// own claims. Show them to the reporter before sending.
type Site struct {
	Name string `json:"name"`
	// Visibility is "public", "private" or empty if the site doesn't say.
	Visibility string `json:"visibility"`
	Privacy    string `json:"privacy"`
	Send       struct {
		URL      string   `json:"url"`
		Accepts  []string `json:"accepts"`
		MaxBytes int64    `json:"maxBytes"`
		Later    bool     `json:"later"`
	} `json:"send"`
	Form json.RawMessage `json:"form"`
	// Email is a mailbox to use when there is no Send.URL.
	Email   string `json:"email"`
	Tracker struct {
		Page    string `json:"page"`
		Reports string `json:"reports"`
	} `json:"tracker"`
}

// Sent is a receiver's answer to a report. Every field may be empty.
type Sent struct {
	// Ref is a short name for the report. Page and Report are where to follow it.
	Ref    string `json:"ref,omitempty"`
	Page   string `json:"page,omitempty"`
	Report string `json:"report,omitempty"`
	// Missing are files that were marked to come later and still have to.
	Missing []string `json:"missing,omitempty"`
}

// Tracked is a report as its tracker shows it to the reporter.
type Tracked struct {
	Report     string    `json:"report"`
	ID         string    `json:"id,omitempty"`
	Ref        string    `json:"ref,omitempty"`
	Page       string    `json:"page,omitempty"`
	Subject    string    `json:"subject,omitempty"`
	Received   time.Time `json:"received"`
	Status     string    `json:"status,omitempty"`
	NeedsReply bool      `json:"needsReply,omitempty"`
	Missing    []string  `json:"missing,omitempty"`
	Bundle     string    `json:"bundle,omitempty"`
	Messages   []Message `json:"messages,omitempty"`
}

// Message is one part of the conversation about a report.
type Message struct {
	ID   string    `json:"id,omitempty"`
	Time time.Time `json:"time"`
	// From is "reporter" or "team".
	From string `json:"from"`
	Text string `json:"text"`
	// Bundle is where to download the message with its files, if it has any.
	Bundle string `json:"bundle,omitempty"`
}

// StatusError is an answer other than success.
type StatusError struct {
	Code   int
	Detail string // The receiver's explanation. Untrusted.
}

func (e *StatusError) Error() string {
	text := fmt.Sprintf("the receiver answered %d %s", e.Code, http.StatusText(e.Code))
	if e.Detail != "" {
		text += ": " + strconv.Quote(e.Detail)
	}
	return text
}

// ErrUnsupported means the receiver doesn't take this kind of report.
var ErrUnsupported = errors.New("the receiver doesn't accept this kind of report")

// Client talks to receivers. The zero value works.
type Client struct {
	// HTTP adds sign-in or a custom transport. Discover doesn't use it, because a
	// site must not learn who is asking.
	HTTP *http.Client
}

func (c Client) http(timeout time.Duration) *http.Client {
	client := http.Client{Timeout: timeout}
	if c.HTTP != nil {
		client = *c.HTTP
	}
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	return &client
}

// Discover reads the description of the site that page is on. Its addresses come
// back absolute and checked.
func (c Client) Discover(ctx context.Context, page string) (*Site, error) {
	base, err := parseAddress(page)
	if err != nil {
		return nil, err
	}
	base = &url.URL{Scheme: base.Scheme, Host: base.Host, Path: "/.well-known/ufb.json"}
	req, err := http.NewRequestWithContext(ctx, "GET", base.String(), nil)
	if err != nil {
		return nil, err
	}
	res, err := Client{}.http(15 * time.Second).Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return nil, &StatusError{Code: res.StatusCode}
	}
	const limit = 32 << 10
	data, err := io.ReadAll(io.LimitReader(res.Body, limit+1))
	if err != nil {
		return nil, err
	}
	var site Site
	if len(data) > limit || json.Unmarshal(data, &site) != nil {
		return nil, fmt.Errorf("%s has no usable feedback description", base.Host)
	}
	if site.Send.URL == "" && site.Email == "" {
		return nil, fmt.Errorf("%s doesn't say where to send feedback", base.Host)
	}
	if site.Visibility != "public" && site.Visibility != "private" {
		site.Visibility = ""
	}
	for _, address := range []*string{&site.Send.URL, &site.Tracker.Page, &site.Tracker.Reports} {
		if *address == "" {
			continue
		}
		target, err := resolve(ctx, base, *address)
		if err != nil {
			return nil, err
		}
		*address = target
	}
	return &site, nil
}

func parseAddress(address string) (*url.URL, error) {
	if !strings.Contains(address, "://") {
		address = "https://" + address
	}
	u, err := url.Parse(address)
	if err != nil || u.Hostname() == "" || u.User != nil {
		return nil, fmt.Errorf("%q isn't a web address", address)
	}
	if u.Scheme != "https" && (u.Scheme != "http" || !isLocal(u.Hostname())) {
		return nil, fmt.Errorf("%q must use HTTPS", address)
	}
	return u, nil
}

func isLocal(host string) bool {
	ip := net.ParseIP(host)
	return host == "localhost" || strings.HasSuffix(host, ".localhost") || ip != nil && ip.IsLoopback()
}

// resolve reads an address that a receiver at base gave. A public receiver can't
// point into the reporter's own machine or network.
func resolve(ctx context.Context, base *url.URL, address string) (string, error) {
	ref, err := url.Parse(address)
	if err != nil {
		return "", err
	}
	u, err := parseAddress(base.ResolveReference(ref).String())
	if err != nil {
		return "", err
	}
	if u.Host == base.Host || isLocal(base.Hostname()) {
		return u.String(), nil
	}
	refused := fmt.Errorf("%s points to a private address", base.Host)
	if isLocal(u.Hostname()) {
		return "", refused
	}
	// If the name can't be looked up here, a proxy may still know it.
	ips, _ := net.DefaultResolver.LookupIPAddr(ctx, u.Hostname())
	for _, ip := range ips {
		if ip.IP.IsLoopback() || ip.IP.IsPrivate() || ip.IP.IsLinkLocalUnicast() || ip.IP.IsUnspecified() {
			return "", refused
		}
	}
	return u.String(), nil
}

// Send delivers a report to a site's sink. If the whole report is too large and
// the sink allows it, the files follow the message.
//
// To retry, call Send again with the same report and site. That is safe only if
// the report has an ID. An error after the report itself was stored comes with a
// non-nil Sent.
func (c Client) Send(ctx context.Context, site *Site, r *Report) (*Sent, error) {
	if site.Send.URL == "" {
		return nil, ErrUnsupported
	}
	accepts := func(kind string) bool {
		return len(site.Send.Accepts) == 0 || slices.Contains(site.Send.Accepts, kind)
	}
	if len(r.Later) > 0 && !site.Send.Later {
		return nil, fmt.Errorf("%w: it can't wait for missing files", ErrUnsupported)
	}
	if len(r.entries) == 0 && accepts("text/markdown") {
		if site.Send.MaxBytes > 0 && int64(len(r.Markdown)) > site.Send.MaxBytes {
			return nil, ErrTooLarge
		}
		return c.post(ctx, site.Send.URL, "text/markdown", r, r)
	}
	if !accepts("application/zip") {
		return nil, ErrUnsupported
	}
	whole := r
	if site.Send.MaxBytes > 0 {
		size, err := r.WriteTo(io.Discard)
		if err != nil {
			return nil, err
		}
		if size > site.Send.MaxBytes {
			if !site.Send.Later {
				return nil, ErrTooLarge
			}
			if r, err = r.withoutFiles(); err != nil {
				return nil, err
			}
		}
	}
	return c.post(ctx, site.Send.URL, "application/zip", r, whole)
}

// post sends r, then uploads the files that r left for later from whole.
func (c Client) post(ctx context.Context, address, kind string, r, whole *Report) (*Sent, error) {
	var body io.Reader = bytes.NewReader(r.Markdown)
	if kind == "application/zip" {
		pipe, w := io.Pipe()
		defer pipe.Close()
		go func() {
			_, err := r.WriteTo(w)
			w.CloseWithError(err)
		}()
		body = pipe
	}
	var answer struct {
		Sent
		Uploads map[string]string `json:"uploads"`
	}
	if err := c.call(ctx, "POST", address, kind, body, &answer); err != nil {
		return nil, err
	}
	sent := &answer.Sent
	base, err := url.Parse(address)
	if err != nil {
		return sent, err
	}
	for _, link := range []*string{&sent.Page, &sent.Report} {
		if *link != "" {
			if *link, err = resolve(ctx, base, *link); err != nil {
				return sent, err
			}
		}
	}
	sent.Missing = slices.Sorted(maps.Keys(answer.Uploads))
	for _, path := range slices.Clone(sent.Missing) {
		promised := slices.ContainsFunc(r.Later, func(f File) bool { return f.Path == path })
		if !promised || whole.entries[path] == nil {
			continue
		}
		target, err := resolve(ctx, base, answer.Uploads[path])
		if err != nil {
			return sent, err
		}
		file, err := whole.Open(path)
		if err != nil {
			return sent, err
		}
		err = errors.Join(c.call(ctx, "PUT", target, "application/octet-stream", file, nil), file.Close())
		if err != nil {
			return sent, fmt.Errorf("the report arrived without %s: %w", path, err)
		}
		sent.Missing = slices.DeleteFunc(sent.Missing, func(p string) bool { return p == path })
	}
	return sent, nil
}

// withoutFiles returns the same report with every file marked to come later.
func (r *Report) withoutFiles() (*Report, error) {
	listed := []any{}
	if have, ok := r.Fields["files"].([]any); ok {
		for _, item := range have {
			if m, ok := item.(map[string]any); ok && r.entries[fmt.Sprint(m["path"])] == nil {
				listed = append(listed, m)
			}
		}
	}
	for _, path := range r.Paths() {
		detail := map[string]any{}
		if have, ok := r.Fields["files"].([]any); ok {
			for _, item := range have {
				if m, ok := item.(map[string]any); ok && m["path"] == path {
					detail = maps.Clone(m)
				}
			}
		}
		f, err := r.Open(path)
		if err != nil {
			return nil, err
		}
		sum := sha256.New()
		size, err := io.Copy(sum, f)
		if err = errors.Join(err, f.Close()); err != nil {
			return nil, err
		}
		detail["path"], detail["size"] = path, strconv.FormatInt(size, 10)
		detail["sha256"], detail["later"] = hex.EncodeToString(sum.Sum(nil)), "true"
		listed = append(listed, detail)
	}
	fields := maps.Clone(r.Fields)
	fields["files"] = listed
	return ParseMarkdown(encodeMarkdown(fields, r.Message))
}

// Reports lists the reporter's own reports from Site.Tracker.Reports, newest
// first. next is the address of the following page, if there is one.
func (c Client) Reports(ctx context.Context, address string) (reports []Tracked, next string, err error) {
	var page struct {
		Reports []Tracked `json:"reports"`
		Next    string    `json:"next"`
	}
	if err := c.call(ctx, "GET", address, "", nil, &page); err != nil {
		return nil, "", err
	}
	if page.Next != "" {
		base, err := url.Parse(address)
		if err != nil {
			return nil, "", err
		}
		if page.Next, err = resolve(ctx, base, page.Next); err != nil {
			return nil, "", err
		}
	}
	return page.Reports, page.Next, nil
}

// Read returns one report, given its address in Sent or Tracked.
func (c Client) Read(ctx context.Context, address string) (*Tracked, error) {
	var t Tracked
	if err := c.call(ctx, "GET", address, "", nil, &t); err != nil {
		return nil, err
	}
	return &t, nil
}

// Reply adds a message to a report. The message is itself a report.
func (c Client) Reply(ctx context.Context, address string, r *Report) error {
	site := &Site{}
	site.Send.URL = address
	_, err := c.Send(ctx, site, r)
	return err
}

// Remove deletes a report from its tracker.
func (c Client) Remove(ctx context.Context, address string) error {
	return c.call(ctx, "DELETE", address, "", nil, nil)
}

func (c Client) call(ctx context.Context, method, address, kind string, body io.Reader, out any) error {
	if _, err := parseAddress(address); err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, method, address, body)
	if err != nil {
		return err
	}
	if kind != "" {
		req.Header.Set("Content-Type", kind)
	}
	// Uploads can be slow, so only the caller's context bounds them.
	res, err := c.http(0).Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	const limit = 4 << 20
	data, err := io.ReadAll(io.LimitReader(res.Body, limit))
	if res.StatusCode < 200 || res.StatusCode > 299 {
		var problem struct{ Detail string }
		if strings.HasPrefix(res.Header.Get("Content-Type"), "application/problem+json") {
			json.Unmarshal(data, &problem)
		}
		return &StatusError{Code: res.StatusCode, Detail: problem.Detail}
	}
	if err != nil || out == nil || len(bytes.TrimSpace(data)) == 0 {
		return err
	}
	if method == "POST" {
		// The report is stored whatever the body says, so don't call it a failure.
		json.Unmarshal(data, out)
		return nil
	}
	return json.Unmarshal(data, out)
}
