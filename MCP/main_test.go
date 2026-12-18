package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestNoOtherActions(t *testing.T) {
	for _, args := range []string{
		`{"name":"delete","arguments":{}}`,
		`{"name":"open_login","arguments":{"profile_id":"wrong"}}`,
		`{"name":"open_login","arguments":{"profile_id":"aa1562d6-8acd-4321-9459-cc29ce90d97d","password":"unused"}}`,
		`{"name":"open_brand","arguments":{"profile_id":"aa1562d6-8acd-4321-9459-cc29ce90d97d","url":"unused"}}`,
	} {
		if _, err := invoke(t.TempDir(), json.RawMessage(args)); err == nil {
			t.Fatal(args)
		}
	}
}
func TestRequest(t *testing.T) {
	dir := t.TempDir()
	go func() {
		for i := 0; i < 100; i++ {
			paths, _ := filepath.Glob(filepath.Join(dir, "*.request"))
			if len(paths) > 0 {
				p := paths[0]
				data, _ := os.ReadFile(p)
				var msg obj
				json.Unmarshal(data, &msg)
				if msg["action"] == "open_login" && msg["id"] == "aa1562d6-8acd-4321-9459-cc29ce90d97d" {
					os.WriteFile(strings.TrimSuffix(p, ".request")+".response", []byte(`{"text":"OK"}`), 0600)
				}
				return
			}
			time.Sleep(10 * time.Millisecond)
		}
	}()
	out, err := invoke(dir, json.RawMessage(`{"name":"open_login","arguments":{"profile_id":"aa1562d6-8acd-4321-9459-cc29ce90d97d"}}`))
	if out != "OK" || err != nil {
		t.Fatal(out, err)
	}
	files, _ := os.ReadDir(dir)
	if len(files) > 0 {
		t.Fatal("files left over")
	}
}

func TestBrandLookupSchema(t *testing.T) {
	for _, schema := range schemas() {
		if schema["name"] != "get_brand" {
			continue
		}
		a := schema["annotations"].(obj)
		if a["readOnlyHint"] != true || a["openWorldHint"] != false {
			t.Fatal("lookup must stay read-only")
		}
		if _, err := invoke(t.TempDir(), json.RawMessage(`{"name":"get_brand","arguments":{}}`)); err == nil {
			t.Fatal("missing ID accepted")
		}
		return
	}
	t.Fatal("missing get_brand")
}
