//go:build !darwin && !windows

package uilang

import (
	"context"
	"os"
	"strings"
)

// systemTag is the POSIX locale; "" for C and none, as in a container.
func systemTag(context.Context) string {
	for _, k := range []string{"LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG"} {
		v, _, _ := strings.Cut(os.Getenv(k), ":")
		v, _, _ = strings.Cut(v, ".")
		v, _, _ = strings.Cut(v, "@")
		if v != "" && v != "C" && v != "POSIX" {
			return v
		}
	}
	return ""
}
