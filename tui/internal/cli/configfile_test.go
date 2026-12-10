package cli

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestEnvQuoteSafety(t *testing.T) {
	tests := []struct {
		name    string
		in      string
		want    string
		wantErr bool
	}{
		{"bare", "matrix.mx-test.internal", "matrix.mx-test.internal", false},
		{"empty", "", `""`, false},
		{"spaces", "@alice:mx-test.internal @bob:mx-test.internal", "'@alice:mx-test.internal @bob:mx-test.internal'", false},
		{"cmdsub", "$(id)", "'$(id)'", false},
		{"backticks", "`whoami`", "'`whoami`'", false},
		{"single_quote_and_cmdsub", "it's $(rm -rf /) `id` \"$HOME\"", "\"it's \\$(rm -rf /) \\`id\\` \\\"\\$HOME\\\"\"", false},
		{"newline_rejected", "line1\nline2", "", true},
		{"cr_rejected", "line1\rline2", "", true},
		{"tab_rejected", "a\tb", "", true},
		{"nul_rejected", "a\x00b", "", true},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			got, err := EnvQuote(tc.in)
			if tc.wantErr {
				if err == nil {
					t.Fatalf("expected error for %q, got %q", tc.in, got)
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if got != tc.want {
				t.Fatalf("EnvQuote(%q) = %q, want %q", tc.in, got, tc.want)
			}
		})
	}
}

func TestUpdateEnvContentFreshAndSurgical(t *testing.T) {
	defaults := map[string]string{
		"DATA_DIR":        "./data",
		"ENABLE_ELEMENT":  "true",
		"REGISTRATION":    "closed",
		"BIND_ADDRESS":    "127.0.0.1",
		"BRIDGE_WHATSAPP": "false",
	}

	// Fresh minimal file: skips defaults unless in KeepKeys.
	fresh, err := UpdateEnvContent("", map[string]string{
		"MATRIX_SERVER_NAME":     "mx-test.internal",
		"MATRIX_HOMESERVER_HOST": "matrix.mx-test.internal",
		"DATA_DIR":               "./data",
		"ENABLE_ELEMENT":         "true",
		"REGISTRATION":           "invite",
	}, UpdateOptions{
		Header:   "# Test config",
		Order:    []string{"MATRIX_SERVER_NAME", "MATRIX_HOMESERVER_HOST", "DATA_DIR"},
		Defaults: defaults,
		KeepKeys: map[string]bool{"MATRIX_SERVER_NAME": true, "MATRIX_HOMESERVER_HOST": true, "DATA_DIR": true},
	})
	if err != nil {
		t.Fatalf("fresh render failed: %v", err)
	}
	if !strings.Contains(fresh, "MATRIX_SERVER_NAME=mx-test.internal\n") {
		t.Fatalf("missing MATRIX_SERVER_NAME in:\n%s", fresh)
	}
	if !strings.Contains(fresh, "DATA_DIR=./data\n") {
		t.Fatalf("missing kept DATA_DIR in:\n%s", fresh)
	}
	if strings.Contains(fresh, "ENABLE_ELEMENT=") {
		t.Fatalf("default ENABLE_ELEMENT should be omitted:\n%s", fresh)
	}
	if !strings.Contains(fresh, "REGISTRATION=invite\n") {
		t.Fatalf("missing non-default REGISTRATION:\n%s", fresh)
	}

	// Surgical update preserves comments, LOCAL_* vars, and unconditionally
	// preserves any line whose update still carries <redacted> (even without opts.Redacted).
	existing := strings.Join([]string{
		"# Operator comment",
		"LOCAL_HELPER=keep-me",
		"MATRIX_SERVER_NAME=mx-test.internal",
		"DB_ADMIN_PASSWORD='SUPER_SECRET_PASS'",
		"OIDC_ISSUER=https://u:p@ss@idp.mx-test.internal",
		"REGISTRATION=closed",
		"",
	}, "\n")

	updated, err := UpdateEnvContent(existing, map[string]string{
		"MATRIX_SERVER_NAME": "mx-test.internal",
		"DB_ADMIN_PASSWORD":  RedactedSentinel,
		"OIDC_ISSUER":        "https://" + RedactedSentinel + "@idp.mx-test.internal",
		"REGISTRATION":       "invite",
		"PROXY_NETWORK":      "proxy",
	}, UpdateOptions{
		Defaults: defaults,
		KeepKeys: map[string]bool{"MATRIX_SERVER_NAME": true},
	})
	if err != nil {
		t.Fatalf("surgical update failed: %v", err)
	}
	for _, want := range []string{
		"# Operator comment",
		"LOCAL_HELPER=keep-me",
		"DB_ADMIN_PASSWORD='SUPER_SECRET_PASS'",
		"OIDC_ISSUER=https://u:p@ss@idp.mx-test.internal",
		"REGISTRATION=invite",
		"PROXY_NETWORK=proxy",
	} {
		if !strings.Contains(updated, want) {
			t.Fatalf("expected %q in updated env:\n%s", want, updated)
		}
	}
}

func TestRedactEnvLinesMultilineAndAppend(t *testing.T) {
	raw := strings.Join([]string{
		"MATRIX_SERVER_NAME=mx-test.internal",
		"DB_ADMIN_PASSWORD='MULTI_LINE_SQ_1",
		"MULTI_LINE_SQ_2'",
		`LOCAL_DQ="MULTI_LINE_DQ_1`,
		`MULTI_LINE_DQ_2"`,
		`CUSTOM_KEY=$'ANSI_ESC\'_LINE_1`,
		`ANSI_LINE_2'`,
		`EXTRA_PASS=BS_LINE_1 \`,
		`BS_LINE_2`,
		`DB_ADMIN_PASSWORD+=APPEND_SECRET`,
		`OIDC_ISSUER=https://user:p@ssword@idp.mx-test.internal/oidc`,
		`ENABLE_ELEMENT=true`,
		"",
	}, "\n")

	red := RedactEnvLines(raw, map[string]bool{"DB_ADMIN_PASSWORD": true})
	for _, leak := range []string{
		"MULTI_LINE_SQ_1", "MULTI_LINE_SQ_2",
		"MULTI_LINE_DQ_1", "MULTI_LINE_DQ_2",
		"ANSI_ESC", "ANSI_LINE_2",
		"BS_LINE_1", "BS_LINE_2",
		"APPEND_SECRET", "p@ssword",
	} {
		if strings.Contains(red, leak) {
			t.Fatalf("secret fragment %q leaked into redacted output:\n%s", leak, red)
		}
	}
	for _, keep := range []string{
		"MATRIX_SERVER_NAME=mx-test.internal",
		"OIDC_ISSUER=https://<redacted>@idp.mx-test.internal/oidc",
		"ENABLE_ELEMENT=true",
	} {
		if !strings.Contains(red, keep) {
			t.Fatalf("expected %q preserved in redacted output:\n%s", keep, red)
		}
	}
}

func TestWriteEnvFileAtomicAndReadRegularOnly(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "config.env")

	if err := WriteEnvFileAtomic(p, "MATRIX_SERVER_NAME=mx-test.internal\n", true); err != nil {
		t.Fatalf("initial atomic create failed: %v", err)
	}
	info, err := os.Stat(p)
	if err != nil {
		t.Fatalf("stat failed: %v", err)
	}
	if perm := info.Mode().Perm(); perm != 0o600 {
		t.Fatalf("got mode %04o, want 0600", perm)
	}

	// Non-clobbering create must fail if file exists.
	if err := WriteEnvFileAtomic(p, "OTHER=1\n", true); err == nil {
		t.Fatalf("expected non-clobbering error when file already exists")
	}

	// Overwrite mode succeeds and stays 0600.
	if err := WriteEnvFileAtomic(p, "MATRIX_SERVER_NAME=updated.mx-test.internal\n", false); err != nil {
		t.Fatalf("atomic update failed: %v", err)
	}

	// Symlink target must be refused for both write and read.
	link := filepath.Join(dir, "link.env")
	if err := os.Symlink(p, link); err != nil {
		t.Fatalf("symlink failed: %v", err)
	}
	if err := WriteEnvFileAtomic(link, "X=1\n", false); err == nil {
		t.Fatalf("expected error refusing symlink target on write")
	}
	if _, _, err := ReadFileIfExists(link); err == nil {
		t.Fatalf("expected error refusing symlink on read")
	}

	// Non-regular file (directory) must be refused on read and write.
	subDir := filepath.Join(dir, "notafile")
	_ = os.MkdirAll(subDir, 0o755)
	if _, _, err := ReadFileIfExists(subDir); err == nil {
		t.Fatalf("expected error refusing directory on read")
	}
	if err := WriteEnvFileAtomic(subDir, "X=1\n", false); err == nil {
		t.Fatalf("expected error refusing directory on write")
	}
}

func TestDetectSubdomainCollisions(t *testing.T) {
	// Distinct hosts -> zero collisions.
	clean := map[string]string{
		"MATRIX_SERVER_NAME":     "mx-test.internal",
		"MATRIX_HOMESERVER_HOST": "matrix.mx-test.internal",
		"AUTH":                   "mas",
		"MAS_HOST":               "auth.mx-test.internal",
		"ENABLE_ELEMENT":         "true",
		"ELEMENT_HOST":           "element.mx-test.internal",
		"ENABLE_CINNY":           "true",
		"CINNY_HOST":             "cinny.mx-test.internal",
		"ENABLE_NTFY":            "true",
		"NTFY_HOST":              "ntfy.mx-test.internal",
		// Disabled client sharing a host must NOT cause a collision.
		"ENABLE_HYDROGEN": "false",
		"HYDROGEN_HOST":   "cinny.mx-test.internal",
	}
	if cols := DetectSubdomainCollisions(clean); len(cols) != 0 {
		t.Fatalf("expected 0 collisions, got %+v", cols)
	}

	// Colliding clients & ecosystem host -> detected case-insensitively.
	dup := map[string]string{
		"MATRIX_SERVER_NAME":     "mx-test.internal",
		"MATRIX_HOMESERVER_HOST": "matrix.mx-test.internal",
		"ENABLE_ELEMENT":         "true",
		"ELEMENT_HOST":           "chat.mx-test.internal",
		"ENABLE_CINNY":           "true",
		"CINNY_HOST":             "CHAT.MX-TEST.INTERNAL.",
		"ENABLE_MAUBOT":          "true",
		"MAUBOT_HOST":            "matrix.mx-test.internal",
	}
	cols := DetectSubdomainCollisions(dup)
	if len(cols) != 2 {
		t.Fatalf("expected 2 collisions, got %+v", cols)
	}
	if cols[0].Host != "chat.mx-test.internal" || cols[1].Host != "matrix.mx-test.internal" {
		t.Fatalf("unexpected collision hosts: %+v", cols)
	}
}
