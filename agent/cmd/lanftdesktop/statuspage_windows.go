//go:build windows

package main

import "strings"

// htmlLoading and htmlFailure mirror the macOS shell status page so the first
// frames of the desktop app look the same on every platform.
func htmlLoading(detail string) string {
	return statusPage("LanFT", detail, false)
}

func htmlFailure(title, detail string) string {
	return statusPage(title, detail, true)
}

func statusPage(title, detail string, failed bool) string {
	safeTitle := htmlEscape(title)
	safeDetail := htmlEscape(detail)
	symbol := ""
	symbolClass := "mark"
	if failed {
		symbol = "!"
		symbolClass = "mark failed"
	}
	return `<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<style>
:root { color-scheme: dark; font-family: "Segoe UI", "Microsoft YaHei UI", system-ui, sans-serif; }
* { box-sizing: border-box; }
body { margin: 0; min-height: 100vh; display: grid; place-items: center; color: #e8eef7;
  background: radial-gradient(900px 500px at 10% -10%, rgba(61,214,198,.18), transparent 55%),
  radial-gradient(800px 480px at 100% 0%, rgba(91,140,255,.2), transparent 50%), #0f1419; }
main { width: min(440px, calc(100% - 48px)); padding: 32px; text-align: center; border-radius: 20px;
  border: 1px solid rgba(255,255,255,.1); background: rgba(255,255,255,.06); }
.brand { font-size: 28px; font-weight: 750; background: linear-gradient(120deg,#3dd6c6,#5b8cff);
  -webkit-background-clip: text; background-clip: text; color: transparent; }
.mark { width: 28px; height: 28px; margin: 26px auto; border-radius: 50%; border: 3px solid rgba(255,255,255,.16);
  border-top-color: #3dd6c6; animation: spin .8s linear infinite; }
.mark.failed { display: grid; place-items: center; border: 0; background: #ff6b7a; color: #1b1114;
  font-weight: 800; animation: none; }
h1 { font-size: 18px; margin: 0 0 10px; } p { margin: 0; color: #8b9bb4; line-height: 1.55; font-size: 14px; }
@media (prefers-reduced-motion: reduce) { .mark { animation: none; } }
@keyframes spin { to { transform: rotate(360deg); } }
</style></head><body><main><div class="brand">LanFT</div><div class="` + symbolClass + `">` + symbol + `</div>
<h1>` + safeTitle + `</h1><p>` + safeDetail + `</p></main></body></html>`
}

func htmlEscape(value string) string {
	replacer := strings.NewReplacer(
		"&", "&amp;",
		"<", "&lt;",
		">", "&gt;",
		`"`, "&quot;",
	)
	return replacer.Replace(value)
}
