package cli

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestConfigSnapshotSaveListDiffRestoreAndPrune(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "config.env")
	intPath := filepath.Join(dir, "integrations.env")

	// Nothing on disk yet -> no snapshot created.
	if _, created, err := SaveConfigSnapshot(cfgPath, intPath, "empty"); err != nil || created {
		t.Fatalf("expected no snapshot when files do not exist: created=%v err=%v", created, err)
	}

	origCfg := "MATRIX_SERVER_NAME=example.com\nPROXY_NETWORK=matrix-proxy\nPROXY_TLS=true\n"
	origInt := "BRIDGE_DISCORD=true\n"
	if err := WriteEnvFileAtomic(cfgPath, origCfg, true); err != nil {
		t.Fatalf("write config.env: %v", err)
	}
	if err := WriteEnvFileAtomic(intPath, origInt, true); err != nil {
		t.Fatalf("write integrations.env: %v", err)
	}

	snap, created, err := SaveConfigSnapshot(cfgPath, intPath, "setup wizard")
	if err != nil || !created {
		t.Fatalf("SaveConfigSnapshot failed: created=%v err=%v", created, err)
	}
	if !snap.HasConfig || !snap.HasIntegrations {
		t.Fatalf("expected both files captured in snapshot: %+v", snap)
	}

	// Verify strict 0700/0600 permissions on backup dir and files.
	if st, err := os.Stat(ConfigBackupDir(cfgPath)); err != nil || st.Mode().Perm() != 0o700 {
		t.Fatalf("expected 0700 on .config-backups, got %v (err=%v)", st.Mode().Perm(), err)
	}
	if st, err := os.Stat(filepath.Join(snap.Dir, "config.env")); err != nil || st.Mode().Perm() != 0o600 {
		t.Fatalf("expected 0600 on snapshot config.env, got %v (err=%v)", st.Mode().Perm(), err)
	}

	// Simulate broken config edit.
	brokenCfg := "MATRIX_SERVER_NAME=example.com\nPROXY_NETWORK=proxy\n"
	if err := WriteEnvFileAtomic(cfgPath, brokenCfg, false); err != nil {
		t.Fatalf("write broken config: %v", err)
	}

	diff, changed, err := DiffConfigSnapshot(cfgPath, intPath, snap, nil)
	if err != nil || !changed {
		t.Fatalf("expected diff changes, changed=%v err=%v", changed, err)
	}
	if !strings.Contains(diff, "- PROXY_NETWORK=proxy") || !strings.Contains(diff, "+ PROXY_NETWORK=matrix-proxy") {
		t.Fatalf("unexpected diff:\n%s", diff)
	}

	// Restore snapshot and verify exact content restored.
	if err := RestoreConfigSnapshot(cfgPath, intPath, snap); err != nil {
		t.Fatalf("RestoreConfigSnapshot failed: %v", err)
	}
	gotCfg, _, err := ReadFileIfExists(cfgPath)
	if err != nil || gotCfg != origCfg {
		t.Fatalf("config.env not restored:\nwant:\n%s\ngot:\n%s", origCfg, gotCfg)
	}

	// Diff against same snapshot now shows no changes.
	_, changedAfter, err := DiffConfigSnapshot(cfgPath, intPath, snap, nil)
	if err != nil || changedAfter {
		t.Fatalf("expected no changes after restore, changed=%v err=%v", changedAfter, err)
	}

	// Prune cap: creating MaxConfigSnapshots+3 snapshots leaves exactly MaxConfigSnapshots.
	for i := 0; i < MaxConfigSnapshots+3; i++ {
		time.Sleep(2 * time.Millisecond)
		if _, _, err := SaveConfigSnapshot(cfgPath, intPath, "change"); err != nil {
			t.Fatalf("snapshot %d failed: %v", i, err)
		}
	}
	snaps, err := ListConfigSnapshots(cfgPath)
	if err != nil {
		t.Fatalf("ListConfigSnapshots failed: %v", err)
	}
	if len(snaps) != MaxConfigSnapshots {
		t.Fatalf("expected %d snapshots after pruning, got %d", MaxConfigSnapshots, len(snaps))
	}
}

func TestRestoreSnapshotRemovesNewlyCreatedIntegrationsEnv(t *testing.T) {
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "config.env")
	intPath := filepath.Join(dir, "integrations.env")

	if err := WriteEnvFileAtomic(cfgPath, "MATRIX_SERVER_NAME=example.com\n", true); err != nil {
		t.Fatalf("write config.env: %v", err)
	}
	snap, created, err := SaveConfigSnapshot(cfgPath, intPath, "before-integrations")
	if err != nil || !created || snap.HasIntegrations {
		t.Fatalf("expected snapshot without integrations.env: %+v created=%v err=%v", snap, created, err)
	}

	// Later create integrations.env, then roll back.
	if err := WriteEnvFileAtomic(intPath, "BRIDGE_SIGNAL=true\n", true); err != nil {
		t.Fatalf("write integrations.env: %v", err)
	}
	if err := RestoreConfigSnapshot(cfgPath, intPath, snap); err != nil {
		t.Fatalf("RestoreConfigSnapshot failed: %v", err)
	}
	if _, err := os.Stat(intPath); !os.IsNotExist(err) {
		t.Fatalf("expected integrations.env removed on rollback to pre-integrations snapshot, err=%v", err)
	}
}
