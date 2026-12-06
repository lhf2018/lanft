//go:build !windows

// Command lanftdesktop is the LanFT desktop application for Windows only.
// Other platforms use their native shells (macOS app bundle or the browser UI).
package main

import (
	"fmt"
	"os"
)

func main() {
	fmt.Fprintln(os.Stderr, "lanftdesktop only builds for Windows; use the macOS app bundle or start-lanft.cmd on this platform.")
	os.Exit(1)
}
