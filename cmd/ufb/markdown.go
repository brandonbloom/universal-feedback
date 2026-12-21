package main

import (
	"errors"
	"fmt"
	"io/fs"
	"maps"
	"net/url"
	"regexp"
	"slices"
	"strings"

	ufb "github.com/brandonbloom/universal-feedback"
	"github.com/google/uuid"
	"github.com/yuin/goldmark"
	"github.com/yuin/goldmark/ast"
	"github.com/yuin/goldmark/text"
)

type markdownResources map[string]string

var relativeLink = regexp.MustCompile(`^[a-zA-Z0-9._/-]+$`)

func (r *markdownResources) add(arg string) error {
	link, file, _ := strings.Cut(arg, "=")
	path := strings.TrimPrefix(link, "./")
	relative := relativeLink.MatchString(link) && fs.ValidPath(path) && path != "."
	// A URL identifies text to replace. Only the explicitly supplied local
	// file is read, even for an HTTPS link.
	u, err := url.Parse(link)
	remote := err == nil && strings.HasPrefix(link, "https://") && u.Hostname() != "" &&
		u.User == nil && u.RawQuery == "" && !u.ForceQuery && u.Fragment == "" &&
		!strings.ContainsAny(link, " ()<>#\\\t\r\n")
	if (!relative && !remote) || file == "" {
		return errors.New("expected a relative path or HTTPS link and selected file as LINK=FILE")
	}
	if *r == nil {
		*r = make(markdownResources)
	}
	if _, exists := (*r)[link]; exists {
		return fmt.Errorf("duplicate resource %q", link)
	}
	if len(*r) >= ufb.MaxFiles {
		return fmt.Errorf("maximum %d resources", ufb.MaxFiles)
	}
	(*r)[link] = file
	return nil
}

func readMarkdown(path string) (ufb.Manifest, error) {
	raw, err := (attachment{Path: path}).read(ufb.MaxMarkdown)
	if err != nil {
		return ufb.Manifest{}, err
	}
	m, err := ufb.ParseMarkdown(raw)
	if err == nil && len(m.Artifacts) != 0 {
		return ufb.Manifest{}, errors.New("standalone Markdown cannot declare an artifact inventory")
	}
	return m, err
}

func packMarkdown(input, output string, resources markdownResources) error {
	m, err := readMarkdown(input)
	if err != nil {
		return err
	}
	d := ufb.NewDraft("")
	d.Manifest = m
	if len(resources) == 0 {
		return save(output, d)
	}
	d.Manifest.ID = uuid.New()
	replacements := make(map[string]string)
	remaining := int64(ufb.MaxBytes)
	for _, link := range slices.Sorted(maps.Keys(resources)) {
		file := attachment{Path: resources[link], Profile: "file"}
		if err := file.attach(d, remaining); err != nil {
			return err
		}
		a := d.Manifest.Artifacts[len(d.Manifest.Artifacts)-1]
		remaining -= a.Size
		replacements[link] = a.Path()
	}
	d.Manifest.Message, err = rewriteResources(m.Message, replacements)
	if err != nil {
		return err
	}
	return save(output, d)
}

// Goldmark supplies the opening offset. Accept simple inline labels only so we
// can replace just the destination bytes without reformatting the document.
var inlineDestination = regexp.MustCompile(`^!?\[[^\[\]\\\r\n]*\]\(([^()\s]+)\)`)

func rewriteResources(message string, replacements map[string]string) (string, error) {
	doc := goldmark.DefaultParser().Parse(text.NewReader([]byte(message)))
	used := make(map[string]bool)
	var out strings.Builder
	cursor := 0
	err := ast.Walk(doc, func(node ast.Node, entering bool) (ast.WalkStatus, error) {
		if !entering {
			return ast.WalkContinue, nil
		}
		var link string
		switch n := node.(type) {
		case *ast.Link:
			link = string(n.Destination)
		case *ast.Image:
			link = string(n.Destination)
		default:
			return ast.WalkContinue, nil
		}
		if target, ok := replacements[link]; ok {
			pos := node.Pos()
			if pos < cursor || pos > len(message) {
				return ast.WalkStop, errors.New("ambiguous Markdown link position")
			}
			match := inlineDestination.FindStringSubmatchIndex(message[pos:])
			if match == nil || message[pos+match[2]:pos+match[3]] != link {
				return ast.WalkStop, fmt.Errorf("use a simple inline link or image for %q", link)
			}
			out.WriteString(message[cursor : pos+match[2]])
			out.WriteString(target)
			cursor = pos + match[3]
			used[link] = true
		}
		return ast.WalkContinue, nil
	})
	if err != nil {
		return "", err
	}
	for link := range replacements {
		if !used[link] {
			return "", fmt.Errorf("no inline Markdown link or image for %q", link)
		}
	}
	out.WriteString(message[cursor:])
	return out.String(), nil
}
