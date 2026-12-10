package ui

import (
	"fmt"
	"os"
	"strings"

	"github.com/charmbracelet/lipgloss"
	"github.com/muesli/termenv"

	"eigenmatrix/tui/internal/guides"
)

// WideLayoutThreshold is the minimum terminal width for the side-by-side
// Details & Implications split pane. Below this width, compact mode activates
// and '?' toggles the Details drawer.
const WideLayoutThreshold = 100

// Theme holds adaptive Lip Gloss styles for the entire TUI.
type Theme struct {
	NoColor bool

	HeaderBar    lipgloss.Style
	Brand        lipgloss.Style
	TabActive    lipgloss.Style
	TabInactive  lipgloss.Style
	FooterBar    lipgloss.Style
	MainPane     lipgloss.Style
	DetailsPane  lipgloss.Style
	SectionTitle lipgloss.Style
	Subtitle     lipgloss.Style
	Muted        lipgloss.Style
	SelectedRow  lipgloss.Style
	NormalRow    lipgloss.Style
	Card         lipgloss.Style
	CardActive   lipgloss.Style

	BadgeOK      lipgloss.Style
	BadgeWarn    lipgloss.Style
	BadgeErr     lipgloss.Style
	BadgeInfo    lipgloss.Style
	BadgeMuted   lipgloss.Style
	PermanentBox lipgloss.Style
	KeyHint      lipgloss.Style
}

// NewTheme initializes adaptive styles, honoring NO_COLOR when set.
func NewTheme() Theme {
	noColor := os.Getenv("NO_COLOR") != ""
	if noColor {
		lipgloss.SetColorProfile(termenv.Ascii)
	}

	accent := lipgloss.AdaptiveColor{Light: "#0D9488", Dark: "#2DD4BF"}
	indigo := lipgloss.AdaptiveColor{Light: "#4F46E5", Dark: "#818CF8"}
	okCol := lipgloss.AdaptiveColor{Light: "#15803D", Dark: "#4ADE80"}
	warnCol := lipgloss.AdaptiveColor{Light: "#B45309", Dark: "#FBBF24"}
	errCol := lipgloss.AdaptiveColor{Light: "#B91C1C", Dark: "#F87171"}
	borderCol := lipgloss.AdaptiveColor{Light: "#CBD5E1", Dark: "#334155"}
	mutedCol := lipgloss.AdaptiveColor{Light: "#64748B", Dark: "#94A3B8"}
	textCol := lipgloss.AdaptiveColor{Light: "#0F172A", Dark: "#F1F5F9"}
	selBg := lipgloss.AdaptiveColor{Light: "#CCFBF1", Dark: "#134E4A"}

	return Theme{
		NoColor: noColor,
		HeaderBar: lipgloss.NewStyle().
			Foreground(textCol).
			Padding(0, 1).
			Bold(true),
		Brand: lipgloss.NewStyle().
			Foreground(accent).
			Bold(true),
		TabActive: lipgloss.NewStyle().
			Foreground(accent).
			Bold(true).
			Underline(true).
			Padding(0, 1),
		TabInactive: lipgloss.NewStyle().
			Foreground(mutedCol).
			Padding(0, 1),
		FooterBar: lipgloss.NewStyle().
			Foreground(mutedCol).
			Padding(0, 1),
		MainPane: lipgloss.NewStyle().
			Border(lipgloss.RoundedBorder()).
			BorderForeground(borderCol).
			Padding(0, 1),
		DetailsPane: lipgloss.NewStyle().
			Border(lipgloss.RoundedBorder()).
			BorderForeground(indigo).
			Padding(0, 1),
		SectionTitle: lipgloss.NewStyle().
			Foreground(accent).
			Bold(true),
		Subtitle: lipgloss.NewStyle().
			Foreground(indigo).
			Bold(true),
		Muted: lipgloss.NewStyle().
			Foreground(mutedCol),
		SelectedRow: lipgloss.NewStyle().
			Background(selBg).
			Foreground(textCol).
			Bold(true),
		NormalRow: lipgloss.NewStyle().
			Foreground(textCol),
		Card: lipgloss.NewStyle().
			Border(lipgloss.NormalBorder()).
			BorderForeground(borderCol).
			Padding(0, 1),
		CardActive: lipgloss.NewStyle().
			Border(lipgloss.NormalBorder()).
			BorderForeground(accent).
			Padding(0, 1),

		BadgeOK: lipgloss.NewStyle().
			Foreground(okCol).
			Bold(true),
		BadgeWarn: lipgloss.NewStyle().
			Foreground(warnCol).
			Bold(true),
		BadgeErr: lipgloss.NewStyle().
			Foreground(errCol).
			Bold(true),
		BadgeInfo: lipgloss.NewStyle().
			Foreground(indigo).
			Bold(true),
		BadgeMuted: lipgloss.NewStyle().
			Foreground(mutedCol),
		PermanentBox: lipgloss.NewStyle().
			Border(lipgloss.RoundedBorder()).
			BorderForeground(warnCol).
			Foreground(warnCol).
			Padding(0, 1),
		KeyHint: lipgloss.NewStyle().
			Foreground(accent).
			Bold(true),
	}
}

// RenderGuide formats a guides.Entry to fit inside the Details & Implications pane.
func (t Theme) RenderGuide(e guides.Entry, width int) string {
	innerW := width - 4
	if innerW < 20 {
		innerW = 20
	}
	wrap := lipgloss.NewStyle().Width(innerW)

	var sections []string
	sections = append(sections, t.Subtitle.Render("Details & Implications"))
	if e.Title != "" {
		sections = append(sections, t.SectionTitle.Render(e.Title))
	}
	if e.Summary != "" {
		sections = append(sections, wrap.Render(e.Summary))
	}
	if len(e.Options) > 0 {
		var lines []string
		lines = append(lines, t.Subtitle.Render("Options"))
		for _, opt := range e.Options {
			lines = append(lines, wrap.Render("• "+opt))
		}
		sections = append(sections, strings.Join(lines, "\n"))
	}
	if len(e.Implications) > 0 {
		var lines []string
		lines = append(lines, t.BadgeWarn.Render("Implications"))
		for _, imp := range e.Implications {
			lines = append(lines, wrap.Render("! "+imp))
		}
		sections = append(sections, strings.Join(lines, "\n"))
	}
	if e.DocRef != "" {
		sections = append(sections, t.Muted.Render("Docs: "+e.DocRef))
	}
	return strings.Join(sections, "\n\n")
}

// RenderSplitLayout renders mainContent and detailsContent side-by-side when
// width >= WideLayoutThreshold, or compact single-pane (with optional drawer)
// on narrow screens such as 80x24.
func (t Theme) RenderSplitLayout(mainContent, detailsContent string, width, height int, showDrawer bool) string {
	if height < 8 {
		height = 8
	}
	if width >= WideLayoutThreshold {
		detailsW := width * 36 / 100
		if detailsW < 34 {
			detailsW = 34
		}
		if detailsW > 52 {
			detailsW = 52
		}
		mainW := width - detailsW
		if mainW < 40 {
			mainW = 40
		}
		left := t.MainPane.Width(mainW - 2).Height(height - 2).Render(mainContent)
		right := t.DetailsPane.Width(detailsW - 2).Height(height - 2).Render(detailsContent)
		return lipgloss.JoinHorizontal(lipgloss.Top, left, right)
	}

	// Compact layout (e.g. 80x24): show either the Details drawer or main pane.
	boxW := width - 2
	if boxW < 20 {
		boxW = 20
	}
	if showDrawer {
		header := t.BadgeInfo.Render("[Details Drawer — press ? or Esc to close]") + "\n\n"
		return t.DetailsPane.Width(boxW).Height(height - 2).Render(header + detailsContent)
	}
	return t.MainPane.Width(boxW).Height(height - 2).Render(mainContent)
}

// RenderCard renders content inside a bordered Card constrained to maxOuterW
// display columns (including borders and padding) so long lines wrap cleanly
// inside the card instead of breaking outer pane borders.
func (t Theme) RenderCard(content string, maxOuterW int) string {
	return renderBoundedBox(t.Card, content, maxOuterW)
}

// RenderCardActive renders content inside an accented active Card constrained
// to maxOuterW display columns.
func (t Theme) RenderCardActive(content string, maxOuterW int) string {
	return renderBoundedBox(t.CardActive, content, maxOuterW)
}

// RenderPermanentBox renders content inside a warning/confirmation rounded box
// constrained to maxOuterW display columns.
func (t Theme) RenderPermanentBox(content string, maxOuterW int) string {
	return renderBoundedBox(t.PermanentBox, content, maxOuterW)
}

func renderBoundedBox(style lipgloss.Style, content string, maxOuterW int) string {
	if maxOuterW < 12 {
		maxOuterW = 12
	}
	borderW := style.GetHorizontalBorderSize()
	frameW := style.GetHorizontalFrameSize()
	boxW := maxOuterW - borderW
	innerW := maxOuterW - frameW
	if boxW < 8 {
		boxW = 8
	}
	if innerW < 4 {
		innerW = 4
	}
	return style.Width(boxW).Render(wrapLongTokens(content, innerW))
}

// wrapLongTokens breaks only whitespace-free spans wider than maxW while
// preserving intentional indentation, line breaks, and ANSI SGR escape codes
// so Lip Gloss word-wrapping never pushes a card border wider than maxW.
func wrapLongTokens(s string, maxW int) string {
	if maxW <= 0 || s == "" {
		return s
	}
	lines := strings.Split(s, "\n")
	changed := false
	for i, line := range lines {
		if lipgloss.Width(line) <= maxW {
			continue
		}
		wrapped := breakOversizedSpans(line, maxW)
		if wrapped != line {
			lines[i] = wrapped
			changed = true
		}
	}
	if !changed {
		return s
	}
	return strings.Join(lines, "\n")
}

// breakOversizedSpans inserts a newline inside any single non-whitespace token
// whose visible width exceeds maxW, skipping ANSI CSI escape sequences.
func breakOversizedSpans(line string, maxW int) string {
	var b strings.Builder
	b.Grow(len(line) + 8)
	tokenCols := 0
	for i := 0; i < len(line); {
		// Copy ANSI CSI sequences intact without counting visible width.
		if line[i] == 0x1b && i+1 < len(line) && line[i+1] == '[' {
			j := i + 2
			for j < len(line) && (line[j] < 0x40 || line[j] > 0x7e) {
				j++
			}
			if j < len(line) {
				j++
			}
			b.WriteString(line[i:j])
			i = j
			continue
		}
		r, size := decodeUTF8Rune(line[i:])
		if r == ' ' || r == '\t' {
			tokenCols = 0
			b.WriteString(line[i : i+size])
			i += size
			continue
		}
		rw := lipgloss.Width(line[i : i+size])
		if rw <= 0 {
			rw = 1
		}
		if tokenCols > 0 && tokenCols+rw > maxW {
			b.WriteByte('\n')
			tokenCols = 0
		}
		b.WriteString(line[i : i+size])
		tokenCols += rw
		i += size
	}
	return b.String()
}

func decodeUTF8Rune(s string) (rune, int) {
	for _, r := range s {
		return r, len(string(r))
	}
	return 0, 1
}

// FormatBytes renders byte counts in human-readable form.
func FormatBytes(b int64) string {
	const unit = 1024
	if b < unit {
		return fmt.Sprintf("%d B", b)
	}
	div, exp := int64(unit), 0
	for n := b / unit; n >= unit; n /= unit {
		div *= unit
		exp++
	}
	return fmt.Sprintf("%.1f %ciB", float64(b)/float64(div), "KMGTPE"[exp])
}

// Truncate clips s to max runes with an ellipsis when needed.
func Truncate(s string, max int) string {
	if max <= 0 {
		return ""
	}
	r := []rune(s)
	if len(r) <= max {
		return s
	}
	if max <= 3 {
		return string(r[:max])
	}
	return string(r[:max-1]) + "…"
}
