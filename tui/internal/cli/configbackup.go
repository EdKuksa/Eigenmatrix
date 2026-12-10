package cli

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

const (
	// ConfigBackupDirName is the hidden directory next to config.env where the
	// TUI stores pre-change config snapshots (strictly 0700/0600, gitignored).
	ConfigBackupDirName = ".config-backups"

	// MaxConfigSnapshots caps how many pre-change config snapshots are retained.
	MaxConfigSnapshots = 10
)

// ConfigSnapshot describes a point-in-time snapshot of config.env and
// integrations.env taken before a TUI config mutation.
type ConfigSnapshot struct {
	ID              string    `json:"id"`
	Timestamp       time.Time `json:"timestamp"`
	Reason          string    `json:"reason"`
	HasConfig       bool      `json:"has_config"`
	HasIntegrations bool      `json:"has_integrations"`
	Dir             string    `json:"-"`
}

// ConfigBackupDir returns the .config-backups directory alongside cfgPath.
func ConfigBackupDir(cfgPath string) string {
	dir := filepath.Dir(cfgPath)
	if dir == "" {
		dir = "."
	}
	return filepath.Join(dir, ConfigBackupDirName)
}

func sanitizeSnapshotSlug(reason string) string {
	var b strings.Builder
	lastDash := false
	for _, r := range strings.ToLower(strings.TrimSpace(reason)) {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
			lastDash = false
		} else if !lastDash && b.Len() > 0 {
			b.WriteByte('-')
			lastDash = true
		}
		if b.Len() >= 24 {
			break
		}
	}
	slug := strings.Trim(b.String(), "-")
	if slug == "" {
		return "change"
	}
	return slug
}

func ensureSecureDir(dir string) error {
	if info, err := os.Lstat(dir); err == nil {
		if info.Mode()&os.ModeSymlink != 0 {
			return fmt.Errorf("refusing to use symlinked backup path %s", dir)
		}
		if !info.IsDir() {
			return fmt.Errorf("backup path %s is not a directory", dir)
		}
		return os.Chmod(dir, 0o700)
	} else if !os.IsNotExist(err) {
		return err
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	// Explicitly tighten permissions in case process umask was 0000 (e.g. Unraid root).
	return os.Chmod(dir, 0o700)
}

func writeSecureFile(path, content string) error {
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		return err
	}
	return os.Chmod(path, 0o600)
}

// SaveConfigSnapshot snapshots the current on-disk config.env and
// integrations.env into <configDir>/.config-backups/ before a mutation,
// pruning older snapshots beyond MaxConfigSnapshots.
// Returns (zero, false, nil) if neither file currently exists on disk.
func SaveConfigSnapshot(cfgPath, intPath, reason string) (ConfigSnapshot, bool, error) {
	cfgData, hadCfg, err := ReadFileIfExists(cfgPath)
	if err != nil {
		return ConfigSnapshot{}, false, err
	}
	var intData string
	var hadInt bool
	if intPath != "" {
		intData, hadInt, err = ReadFileIfExists(intPath)
		if err != nil {
			return ConfigSnapshot{}, false, err
		}
	}
	if !hadCfg && !hadInt {
		return ConfigSnapshot{}, false, nil
	}

	root := ConfigBackupDir(cfgPath)
	if err := ensureSecureDir(root); err != nil {
		return ConfigSnapshot{}, false, err
	}

	now := time.Now().UTC()
	slug := sanitizeSnapshotSlug(reason)
	id := fmt.Sprintf("%s-%s", now.Format("20060102T150405.000000000Z"), slug)
	snapDir := filepath.Join(root, id)
	if err := ensureSecureDir(snapDir); err != nil {
		return ConfigSnapshot{}, false, err
	}

	cleanupOnErr := func() { _ = os.RemoveAll(snapDir) }

	if hadCfg {
		if err := writeSecureFile(filepath.Join(snapDir, "config.env"), cfgData); err != nil {
			cleanupOnErr()
			return ConfigSnapshot{}, false, err
		}
	}
	if hadInt {
		if err := writeSecureFile(filepath.Join(snapDir, "integrations.env"), intData); err != nil {
			cleanupOnErr()
			return ConfigSnapshot{}, false, err
		}
	}

	cleanReason := strings.TrimSpace(SanitizeLine(reason))
	if cleanReason == "" {
		cleanReason = "config change"
	}
	snap := ConfigSnapshot{
		ID:              id,
		Timestamp:       now,
		Reason:          cleanReason,
		HasConfig:       hadCfg,
		HasIntegrations: hadInt,
		Dir:             snapDir,
	}
	metaBytes, err := json.MarshalIndent(snap, "", "  ")
	if err != nil {
		cleanupOnErr()
		return ConfigSnapshot{}, false, err
	}
	if err := writeSecureFile(filepath.Join(snapDir, "meta.json"), string(metaBytes)+"\n"); err != nil {
		cleanupOnErr()
		return ConfigSnapshot{}, false, err
	}

	pruneConfigSnapshots(root, MaxConfigSnapshots)
	return snap, true, nil
}

// DeleteConfigSnapshot removes a single snapshot directory (used when an
// immediate config check auto-rollback renders the snapshot unnecessary).
func DeleteConfigSnapshot(snap ConfigSnapshot) {
	if snap.Dir == "" {
		return
	}
	if info, err := os.Lstat(snap.Dir); err != nil || info.Mode()&os.ModeSymlink != 0 || !info.IsDir() {
		return
	}
	_ = os.RemoveAll(snap.Dir)
}

func pruneConfigSnapshots(root string, keep int) {
	if keep <= 0 {
		return
	}
	snaps, err := listConfigSnapshotsInDir(root)
	if err != nil || len(snaps) <= keep {
		return
	}
	for _, old := range snaps[keep:] {
		DeleteConfigSnapshot(old)
	}
}

// ListConfigSnapshots returns stored config snapshots newest-first.
func ListConfigSnapshots(cfgPath string) ([]ConfigSnapshot, error) {
	return listConfigSnapshotsInDir(ConfigBackupDir(cfgPath))
}

func listConfigSnapshotsInDir(root string) ([]ConfigSnapshot, error) {
	info, err := os.Lstat(root)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	if info.Mode()&os.ModeSymlink != 0 || !info.IsDir() {
		return nil, nil
	}

	entries, err := os.ReadDir(root)
	if err != nil {
		return nil, err
	}
	var snaps []ConfigSnapshot
	for _, ent := range entries {
		if !ent.IsDir() || ent.Type()&os.ModeSymlink != 0 {
			continue
		}
		sdir := filepath.Join(root, ent.Name())
		metaRaw, err := os.ReadFile(filepath.Join(sdir, "meta.json"))
		if err != nil {
			continue
		}
		var snap ConfigSnapshot
		if err := json.Unmarshal(metaRaw, &snap); err != nil {
			continue
		}
		if snap.ID == "" {
			snap.ID = ent.Name()
		}
		snap.Dir = sdir
		snaps = append(snaps, snap)
	}
	sort.Slice(snaps, func(i, j int) bool {
		if !snaps[i].Timestamp.Equal(snaps[j].Timestamp) {
			return snaps[i].Timestamp.After(snaps[j].Timestamp)
		}
		return snaps[i].ID > snaps[j].ID
	})
	return snaps, nil
}

// LatestConfigSnapshot returns the most recent snapshot if any exist.
func LatestConfigSnapshot(cfgPath string) (ConfigSnapshot, bool, error) {
	snaps, err := ListConfigSnapshots(cfgPath)
	if err != nil || len(snaps) == 0 {
		return ConfigSnapshot{}, false, err
	}
	return snaps[0], true, nil
}

// ReadSnapshotFiles loads the snapshotted config.env and integrations.env bodies.
func ReadSnapshotFiles(snap ConfigSnapshot) (cfgData string, hasCfg bool, intData string, hasInt bool, err error) {
	if snap.Dir == "" {
		return "", false, "", false, fmt.Errorf("empty snapshot directory")
	}
	if info, lerr := os.Lstat(snap.Dir); lerr != nil {
		return "", false, "", false, lerr
	} else if info.Mode()&os.ModeSymlink != 0 || !info.IsDir() {
		return "", false, "", false, fmt.Errorf("invalid snapshot path %s", snap.Dir)
	}
	if snap.HasConfig {
		cfgData, hasCfg, err = ReadFileIfExists(filepath.Join(snap.Dir, "config.env"))
		if err != nil {
			return "", false, "", false, err
		}
	}
	if snap.HasIntegrations {
		intData, hasInt, err = ReadFileIfExists(filepath.Join(snap.Dir, "integrations.env"))
		if err != nil {
			return "", false, "", false, err
		}
	}
	return cfgData, hasCfg, intData, hasInt, nil
}

// DiffConfigSnapshot produces a secret-redacted diff showing what restoring
// snap would change relative to the current on-disk config.env / integrations.env,
// plus whether any difference exists.
func DiffConfigSnapshot(cfgPath, intPath string, snap ConfigSnapshot, secretKeys map[string]bool) (diffText string, hasChanges bool, err error) {
	snapCfg, snapHasCfg, snapInt, snapHasInt, err := ReadSnapshotFiles(snap)
	if err != nil {
		return "", false, err
	}
	curCfg, curHasCfg, err := ReadFileIfExists(cfgPath)
	if err != nil {
		return "", false, err
	}
	var curInt string
	var curHasInt bool
	if intPath != "" {
		curInt, curHasInt, err = ReadFileIfExists(intPath)
		if err != nil {
			return "", false, err
		}
	}

	var sections []string
	if snapHasCfg != curHasCfg || snapCfg != curCfg {
		hasChanges = true
		sections = append(sections, RedactedDiff("config.env", curCfg, snapCfg, secretKeys))
	}
	if intPath != "" && (snapHasInt != curHasInt || snapInt != curInt) {
		hasChanges = true
		sections = append(sections, RedactedDiff("integrations.env", curInt, snapInt, secretKeys))
	}
	if !hasChanges {
		return "(current config already matches this snapshot)", false, nil
	}
	return strings.Join(sections, "\n"), true, nil
}

// RestoreConfigSnapshot atomically restores config.env and integrations.env
// from snap (and removes integrations.env if the snapshot predates it).
func RestoreConfigSnapshot(cfgPath, intPath string, snap ConfigSnapshot) error {
	snapCfg, snapHasCfg, snapInt, snapHasInt, err := ReadSnapshotFiles(snap)
	if err != nil {
		return err
	}

	prevCfg, hadCfg, err := ReadFileIfExists(cfgPath)
	if err != nil {
		return err
	}
	wroteCfg := false
	if snapHasCfg {
		if err := WriteEnvFileAtomic(cfgPath, snapCfg, !hadCfg); err != nil {
			return err
		}
		wroteCfg = true
	}

	if intPath != "" {
		if snapHasInt {
			_, hadInt, rerr := ReadFileIfExists(intPath)
			if rerr != nil {
				return rerr
			}
			if err := WriteEnvFileAtomic(intPath, snapInt, !hadInt); err != nil {
				if wroteCfg && hadCfg {
					_ = WriteEnvFileAtomic(cfgPath, prevCfg, false)
				}
				return err
			}
		} else {
			// Snapshot had no integrations.env; remove regular file if present.
			if info, lerr := os.Lstat(intPath); lerr == nil && info.Mode().IsRegular() {
				if err := os.Remove(intPath); err != nil {
					if wroteCfg && hadCfg {
						_ = WriteEnvFileAtomic(cfgPath, prevCfg, false)
					}
					return err
				}
			}
		}
	}
	return nil
}
