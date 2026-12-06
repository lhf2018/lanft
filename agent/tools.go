//go:build tools

// This file pins the build-time tools used by scripts/build-windows-app.ps1 so
// the Windows resource generation is reproducible from go.mod alone.
package main

import (
	_ "github.com/akavel/rsrc"
)
