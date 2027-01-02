package uilang

import (
	"context"

	"golang.org/x/sys/windows"
)

// systemTag is the first of the display languages, not the region's format
// (GetUserDefaultLocaleName), which is often another.
func systemTag(context.Context) string {
	langs, err := windows.GetUserPreferredUILanguages(windows.MUI_LANGUAGE_NAME)
	if err != nil || len(langs) == 0 {
		return ""
	}
	return langs[0]
}
