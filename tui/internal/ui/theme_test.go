package ui

import (
	"strings"
	"testing"

	"github.com/charmbracelet/lipgloss"
)

func TestRenderBoundedBoxesNeverOverflow(t *testing.T) {
	th := NewTheme()
	samples := []string{
		"Topology changes for /srv/eigenmatrix/config.env:\n\n  ~ SYNAPSE_TOPOLOGY: custom -> balanced\n  Resolved preview: topology=balanced, workers=6, redis=managed, db_cp_max=8, projected_pg_conns=96",
		"Unbroken URL: https://very-long-unbroken-subdomain-1234567890-abcdefghijklmnopqrstuvwxyz-0123456789.example.invalid/api/v1/webhook",
		th.BadgeOK.Render("Completed") + "  " + strings.Repeat("x", 110),
	}

	for _, w := range []int{40, 60, 74, 96, 116} {
		for _, sample := range samples {
			for name, rendered := range map[string]string{
				"Card":         th.RenderCard(sample, w),
				"CardActive":   th.RenderCardActive(sample, w),
				"PermanentBox": th.RenderPermanentBox(sample, w),
			} {
				lines := strings.Split(rendered, "\n")
				if len(lines) < 3 {
					t.Fatalf("%s at width %d produced too few lines: %q", name, w, rendered)
				}
				for idx, line := range lines {
					if lw := lipgloss.Width(line); lw > w {
						t.Errorf("%s width %d line %d overflowed (%d > %d): %q", name, w, idx, lw, w, line)
					}
				}
			}
		}
	}
}
