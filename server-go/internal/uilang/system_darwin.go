package uilang

import (
	"context"
	"os/exec"
	"strings"
)

// systemTag is the first of the languages in System Settings. The server is
// started by launchd or the app, with no LANG to read.
func systemTag(ctx context.Context) string {
	out, err := exec.CommandContext(ctx, "/usr/bin/defaults", "read", "-g", "AppleLanguages").Output()
	if err != nil {
		return ""
	}
	return firstListed(string(out))
}

// firstListed is the first entry of a list as defaults prints it:
//
//	(
//	    "zh-Hans-CN",
//	    en
//	)
func firstListed(out string) string {
	for _, line := range strings.Split(out, "\n") {
		if tag := strings.Trim(strings.TrimSpace(line), `(),"`); tag != "" {
			return tag
		}
	}
	return ""
}
