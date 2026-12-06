//go:build windows

package main

import (
	"log"
	"os"
	"unsafe"

	"golang.org/x/sys/windows"
)

var (
	user32  = windows.NewLazySystemDLL("user32.dll")
	shell32 = windows.NewLazySystemDLL("shell32.dll")
	dwmapi  = windows.NewLazySystemDLL("dwmapi.dll")
	gdi32   = windows.NewLazySystemDLL("gdi32.dll")

	procFindWindowW                             = user32.NewProc("FindWindowW")
	procShowWindow                              = user32.NewProc("ShowWindow")
	procSetForegroundWindow                     = user32.NewProc("SetForegroundWindow")
	procSetCurrentProcessExplicitAppUserModelID = shell32.NewProc("SetCurrentProcessExplicitAppUserModelID")
	procGetDpiForSystem                         = user32.NewProc("GetDpiForSystem")
	procGetDC                                   = user32.NewProc("GetDC")
	procReleaseDC                               = user32.NewProc("ReleaseDC")
	procGetDeviceCaps                           = gdi32.NewProc("GetDeviceCaps")
	procSystemParametersInfoW                   = user32.NewProc("SystemParametersInfoW")
	procDwmSetWindowAttribute                   = dwmapi.NewProc("DwmSetWindowAttribute")
	procExtractIconExW                          = shell32.NewProc("ExtractIconExW")
	procSendMessageW                            = user32.NewProc("SendMessageW")
	procMessageBoxW                             = user32.NewProc("MessageBoxW")

	// singleInstanceHandle is kept for the lifetime of the process; Windows
	// releases it when the process exits.
	singleInstanceHandle windows.Handle
)

const (
	singleInstanceMutex = `Local\LanFT.Desktop.SingleInstance`
	swRestore           = 9
)

// setAppUserModelID groups all LanFT windows under one taskbar identity and
// makes the embedded window icon stick to the taskbar button.
func setAppUserModelID(id string) {
	value, err := windows.UTF16PtrFromString(id)
	if err != nil {
		return
	}
	if hr, _, _ := procSetCurrentProcessExplicitAppUserModelID.Call(uintptr(unsafe.Pointer(value))); hr != 0 {
		log.Printf("set app user model id: 0x%x", hr)
	}
}

// anotherInstanceOwnsMutex reports whether this user already has a LanFT window
// open. The first instance creates the mutex and holds it until it exits.
func anotherInstanceOwnsMutex() bool {
	name, err := windows.UTF16PtrFromString(singleInstanceMutex)
	if err != nil {
		return false
	}
	if _, err := windows.OpenMutex(windows.SYNCHRONIZE, false, name); err == nil {
		return true
	}
	handle, err := windows.CreateMutex(nil, false, name)
	if err != nil {
		log.Printf("create single instance mutex: %v", err)
		return false
	}
	singleInstanceHandle = handle
	return false
}

// activateRunningWindow restores and focuses the window of the running instance.
func activateRunningWindow() {
	class, _ := windows.UTF16PtrFromString("webview")
	title, _ := windows.UTF16PtrFromString(windowTitle)
	hwnd, _, _ := procFindWindowW.Call(uintptr(unsafe.Pointer(class)), uintptr(unsafe.Pointer(title)))
	if hwnd == 0 {
		// The Web UI may have replaced the window title; fall back to the class.
		hwnd, _, _ = procFindWindowW.Call(uintptr(unsafe.Pointer(class)), 0)
	}
	if hwnd == 0 {
		return
	}
	_, _, _ = procShowWindow.Call(hwnd, swRestore)
	_, _, _ = procSetForegroundWindow.Call(hwnd)
}

// windowScale returns the monitor scale factor (1.0 at 96 DPI) so window sizes
// stay physically identical to the macOS shell on high DPI displays.
func windowScale() float64 {
	if dpi, _, _ := procGetDpiForSystem.Call(); dpi > 0 {
		return float64(dpi) / 96
	}
	hdc, _, _ := procGetDC.Call(0)
	if hdc != 0 {
		defer procReleaseDC.Call(0, hdc)
		if dpi, _, _ := procGetDeviceCaps.Call(hdc, 88 /* LOGPIXELSX */); dpi > 0 {
			return float64(dpi) / 96
		}
	}
	return 1
}

// useDarkTitleBar paints the native caption in dark mode so the frame blends
// into the default obsidian theme instead of glowing white above it.
func useDarkTitleBar(window unsafe.Pointer) {
	if window == nil {
		return
	}
	enabled := int32(1)
	// DWMWA_USE_IMMERSIVE_DARK_MODE is 20 on current builds and 19 on the
	// original Windows 10 implementation.
	for _, attribute := range []uintptr{20, 19} {
		if hr, _, _ := procDwmSetWindowAttribute.Call(
			uintptr(window),
			attribute,
			uintptr(unsafe.Pointer(&enabled)),
			unsafe.Sizeof(enabled),
		); hr == 0 {
			return
		}
	}
}

const (
	wmSetIcon = 0x0080
	iconSmall = 0
	iconBig   = 1
)

// applyWindowIcon loads the icon embedded in this executable and assigns it to
// the window. WebView2 creates its own host window, so setting the icon through
// the class alone is not enough; this also keeps the taskbar button correct.
func applyWindowIcon(window unsafe.Pointer) {
	if window == nil {
		return
	}
	exe, err := os.Executable()
	if err != nil {
		return
	}
	exePath, err := windows.UTF16PtrFromString(exe)
	if err != nil {
		return
	}
	var large, small windows.Handle
	if count, _, _ := procExtractIconExW.Call(
		uintptr(unsafe.Pointer(exePath)),
		0,
		uintptr(unsafe.Pointer(&large)),
		uintptr(unsafe.Pointer(&small)),
		1,
	); count == 0 {
		return
	}
	hwnd := uintptr(window)
	if large != 0 {
		_, _, _ = procSendMessageW.Call(hwnd, wmSetIcon, iconBig, uintptr(large))
	}
	if small != 0 {
		_, _, _ = procSendMessageW.Call(hwnd, wmSetIcon, iconSmall, uintptr(small))
	}
}

// workAreaSize returns the usable desktop size in physical pixels (the screen
// minus the taskbar), or zeroes when the query fails.
func workAreaSize() (int, int) {
	type rect struct {
		left, top, right, bottom int32
	}
	var area rect
	// SPI_GETWORKAREA = 0x0030
	if ok, _, _ := procSystemParametersInfoW.Call(0x0030, 0, uintptr(unsafe.Pointer(&area)), 0); ok == 0 {
		return 0, 0
	}
	return int(area.right - area.left), int(area.bottom - area.top)
}

// showMessageBox displays a modal message. It is only used when the app cannot
// create its window, for example when the WebView2 runtime is missing.
func showMessageBox(title, text string) {
	titlePtr, _ := windows.UTF16PtrFromString(title)
	textPtr, _ := windows.UTF16PtrFromString(text)
	// MB_OK | MB_ICONERROR | MB_TOPMOST
	const flags = 0x00000000 | 0x00000010 | 0x00040000
	_, _, _ = procMessageBoxW.Call(0, uintptr(unsafe.Pointer(textPtr)), uintptr(unsafe.Pointer(titlePtr)), flags)
}
