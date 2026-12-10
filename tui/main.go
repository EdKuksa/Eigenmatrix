package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"sync/atomic"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"github.com/muesli/termenv"

	"eigenmatrix/tui/internal/app"
	"eigenmatrix/tui/internal/cli"
)

var version = "1.0.0"

func main() {
	// Keyboard-first default keeps native terminal text selection/copy-paste
	// unobstructed over SSH and web terminals; --no-mouse is accepted for
	// explicit compatibility.
	_ = flag.Bool("no-mouse", false, "Disable mouse capture (default; kept for explicit keyboard-only scripts)")
	verboseFlag := flag.Bool("verbose", false, "Start with Verbose / CLI Activity panel enabled (also toggleable with V)")
	showVer := flag.Bool("version", false, "Print version and exit")
	demoRender := flag.String("demo-render", "", "Internal: render deterministic demo ANSI frame (setup|bridges|dashboard|admin|updates|troubleshoot|clients|topology)")
	demoWidth := flag.Int("demo-width", 120, "Internal: width for --demo-width")
	demoHeight := flag.Int("demo-height", 38, "Internal: height for --demo-render")
	widthFlag := flag.Int("width", 0, "Internal: alias for --demo-width")
	heightFlag := flag.Int("height", 0, "Internal: alias for --demo-height")
	flag.Parse()

	if *showVer {
		fmt.Printf("eigenmatrix-tui %s\n", version)
		return
	}

	if *demoRender != "" {
		if os.Getenv("NO_COLOR") == "" {
			lipgloss.SetColorProfile(termenv.TrueColor)
			lipgloss.SetHasDarkBackground(true)
		}
		w, h := *demoWidth, *demoHeight
		if *widthFlag > 0 {
			w = *widthFlag
		}
		if *heightFlag > 0 {
			h = *heightFlag
		}
		frame, err := app.RenderDemo(*demoRender, version, w, h)
		if err != nil {
			fmt.Fprintf(os.Stderr, "error: %v\n", err)
			os.Exit(1)
		}
		fmt.Println(frame)
		return
	}

	runner := cli.NewExecRunner()
	model := app.New(runner, version)
	if *verboseFlag || os.Getenv("EIGENMATRIX_TUI_VERBOSE") == "1" {
		model.Verbose = true
	}

	p := tea.NewProgram(model, tea.WithAltScreen())
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	// Coalesce live CLI Activity change notifications without blocking CLI goroutines.
	var pending atomic.Bool
	runner.Activity().SetOnChange(func() {
		if ctx.Err() != nil {
			return
		}
		if pending.CompareAndSwap(false, true) {
			go func() {
				defer pending.Store(false)
				if ctx.Err() == nil {
					p.Send(app.ActivityPingMsg{})
				}
			}()
		}
	})

	if _, err := p.Run(); err != nil {
		cancel()
		fmt.Fprintf(os.Stderr, "error: %v\n", err)
		os.Exit(1)
	}
	cancel()
}
