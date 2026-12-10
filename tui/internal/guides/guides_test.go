package guides

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"eigenmatrix/tui/internal/cli"
)

func TestGuidesCoverAllBridgesAndSteps(t *testing.T) {
	requiredKeys := []string{
		"step:identity", "step:storage", "step:proxy", "step:auth", "step:clients", "step:calls", "step:bridges", "step:ecosystem", "step:review",
		"proxy:localhost", "proxy:network", "proxy:tls",
		"client:element", "client:hydrogen", "client:cinny", "client:sable", "client:schildichat", "client:fluffychat", "client:commet", "client:wizardchat",
		"bridge:whatsapp", "bridge:signal", "bridge:telegram", "bridge:discord", "bridge:slack",
		"bridge:gmessages", "bridge:gvoice", "bridge:meta", "bridge:twitter", "bridge:bluesky",
		"bridge:linkedin", "bridge:imessage", "bridge:irc", "bridge:steam", "bridge:email",
		"bridge_knob:users", "bridge_knob:admins", "bridge_knob:history", "bridge_knob:relay",
		"bridge_knob:encryption", "bridge_knob:double_puppet", "bridge_knob:globals",
		"forge:github", "forge:gitlab", "forge:jira",
		"eco:draupnir", "eco:sygnal", "eco:ntfy", "eco:maubot", "eco:baibot", "eco:fetchery", "eco:music",
		"workers:overview", "SYNAPSE_TOPOLOGY", "SYNAPSE_WORKERS", "SYNAPSE_CLIENT_WORKERS",
		"SYNAPSE_FEDERATION_READERS", "SYNAPSE_FEDERATION_SENDERS", "SYNAPSE_FEDERATION_SENDER",
		"SYNAPSE_EVENT_PERSISTERS", "SYNAPSE_MEDIA_WORKER", "SYNAPSE_APPSERVICE_WORKER",
		"SYNAPSE_BACKGROUND_WORKER", "SYNAPSE_STREAM_WRITERS_MODE",
		"SYNAPSE_DB_CP_MIN", "SYNAPSE_DB_CP_MAX", "SYNAPSE_WORKER_MEM_LIMIT", "SYNAPSE_MAIN_MEM_LIMIT", "SYNAPSE_WORKER_CPUS",
		"redis:overview", "REDIS_MODE", "VALKEY_PERSISTENCE", "VALKEY_MAXMEMORY", "VALKEY_IMAGE", "REDIS_HOST", "REDIS_TLS",
		"topology:standard", "topology:lightweight", "topology:client", "topology:federation",
		"topology:media", "topology:bridge", "topology:balanced", "topology:high-throughput", "topology:custom",
	}
	for _, k := range requiredKeys {
		e, ok := Lookup(k)
		if !ok {
			t.Errorf("missing required guide entry %q", k)
			continue
		}
		if e.Title == "" || e.Summary == "" || e.DocRef == "" {
			t.Errorf("guide entry %q has empty Title/Summary/DocRef", k)
		}
	}

	for _, id := range []string{"standard", "lightweight", "client", "federation", "media", "bridge", "balanced", "high-throughput", "custom", "custom:homelab"} {
		e := TopologyPresetGuide(id)
		if e.Title == "" || e.Summary == "" || e.DocRef == "" {
			t.Errorf("TopologyPresetGuide(%q) returned incomplete entry: %+v", id, e)
		}
	}
	if e := TopologyPresetGuide("custom:\x1b]0;PWN\x07demo"); strings.Contains(e.Title, "PWN") || strings.Contains(e.Title, "\x1b") {
		t.Errorf("TopologyPresetGuide failed to sanitize custom ID: %q", e.Title)
	}
}

func TestGuideSettingsExistInSettingsTable(t *testing.T) {
	ctl := filepath.Join("..", "..", "..", "eigenmatrix")
	if _, err := os.Stat(ctl); err != nil {
		t.Skip("eigenmatrix script not found at expected relative path")
	}
	runner := &cli.ExecRunner{Bin: ctl, Timeout: 30 * time.Second}
	schema, err := runner.SettingsSchema(context.Background())
	if err != nil {
		t.Fatalf("SettingsSchema failed: %v", err)
	}
	known := make(map[string]bool, len(schema.Settings))
	for _, s := range schema.Settings {
		known[s.Name] = true
	}
	for _, e := range All() {
		for _, name := range e.Settings {
			if !known[name] {
				t.Errorf("guide %q references unknown setting %q (not in SETTINGS_TABLE)", e.Key, name)
			}
		}
	}
}
