package recorder

import (
	"context"
	"image"
	"image/color"
	"image/draw"
	"image/png"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"golang.org/x/image/font"
	"golang.org/x/image/font/opentype"
	"golang.org/x/image/math/fixed"
)

// The real helper on a page in several scripts: with en-US first and no
// detection, Vision read only its Latin and Cyrillic lines.
func TestOCRHelperReadsEveryScript(t *testing.T) {
	if testing.Short() {
		t.Skip("compiles the helper")
	}
	swiftc, err := exec.LookPath("swiftc")
	if err != nil {
		t.Skip("no swiftc")
	}
	if v, err := exec.Command("sw_vers", "-productVersion").Output(); err != nil || strings.HasPrefix(string(v), "12.") {
		t.Skip("Vision detects languages from macOS 13 on")
	}
	var face font.Face
	for _, p := range []string{"/System/Library/Fonts/Supplemental/Arial Unicode.ttf", "/Library/Fonts/Arial Unicode.ttf"} {
		b, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		f, err := opentype.Parse(b)
		if err != nil {
			continue
		}
		if face, err = opentype.NewFace(f, &opentype.FaceOptions{Size: 30, DPI: 72}); err != nil {
			t.Fatal(err)
		}
		break
	}
	if face == nil {
		t.Skip("no font with all the scripts")
	}
	lines := []string{"修复了登录页面的错误并发布新版本", "메뉴가 열리기 전에 테스트가 설정을 누릅니다", "Fixed the login bug and pushed", "Перенёс анализатор на Go"}
	img := image.NewRGBA(image.Rect(0, 0, 900, 80*len(lines)+40))
	draw.Draw(img, img.Bounds(), image.White, image.Point{}, draw.Src)
	for i, l := range lines {
		d := font.Drawer{Dst: img, Src: image.NewUniform(color.Black), Face: face, Dot: fixed.P(30, 70+80*i)}
		d.DrawString(l)
	}
	dir := t.TempDir()
	pic, src, bin := filepath.Join(dir, "page.png"), filepath.Join(dir, "ocr.swift"), filepath.Join(dir, "ocr")
	f, err := os.Create(pic)
	if err != nil {
		t.Fatal(err)
	}
	if err := png.Encode(f, img); err != nil {
		t.Fatal(err)
	}
	_ = f.Close()
	if err := os.WriteFile(src, []byte(ocrSwiftSource), 0o644); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 4*time.Minute)
	defer cancel()
	if out, err := exec.CommandContext(ctx, swiftc, src, "-o", bin).CombinedOutput(); err != nil {
		t.Fatalf("swiftc: %v\n%s", err, out)
	}
	for _, own := range []string{"", "zh"} {
		out, err := exec.CommandContext(ctx, bin, pic, ownLanguageFirst(defaultOCRLanguages, own)).CombinedOutput()
		if err != nil {
			t.Fatalf("%v\n%s", err, out)
		}
		t.Logf("%q:\n%s", own, out)
		for _, want := range []string{"登录页面", "Fixed the login bug", "Перенёс анализатор"} {
			if !strings.Contains(string(out), want) {
				t.Errorf("%q: %q was not read", own, want)
			}
		}
	}
}
