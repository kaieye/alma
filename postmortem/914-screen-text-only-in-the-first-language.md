# 914: the screen recorder read no Chinese, Japanese or Korean

**Date**: 2027-01-02
**Found while**: checking which words Alma writes in the wrong language (GitHub: #1805)

## What people saw

Nothing, which is why it lasted: the recorder ran, kept its pictures and said
"OCR" was on. But search found no Chinese text from the screen, and the work
journal of a person who works in Chinese knew only their English lines.

## Cause

The helper gave Vision `recognitionLanguages = ["en-US", "zh-Hans", "zh-Hant", "ja"]`
and read that as "these four". Vision reads it as an order: without
`automaticallyDetectsLanguage` the first language picks the recognizer, and the
Latin one returns **no result at all** for a line of Chinese characters. It does
return Cyrillic, Vietnamese and Turkish, so a quick try in Russian looks fine.

Measured on macOS 26.2, 27.0 and 27.2, the same page with one line per script:

| | Chinese | Japanese | Korean | Russian | English |
| --- | --- | --- | --- | --- | --- |
| en-US first (before) | nothing | nothing | nothing | read | read |
| en-US first, detecting | read | read | read | read | read |

On a line that mixes scripts ("修复 login.tsx 里的 bug") the first language still
decides which one wins, so detection alone isn't enough.

## Fix

- The helper sets `automaticallyDetectsLanguage` (macOS 13 and later).
- `ownLanguageFirst` puts the person's language first, only while the list is
  the one nobody has changed.
- Windows already preferred a non-Latin recognizer (`selectWinOCRLanguage`).

Text recorded before the fix is not read again.

## Rules

1. A list given to a system recognizer is an order until its documentation or a
   test says otherwise.
2. Test a recognizer with the real helper and one line per script:
   `TestOCRHelperReadsEveryScript`. "No text on this screen" and "could not read
   this screen" look the same from outside.
3. The Swift source lives in two places, byte for byte the same:
   `recorder/swift.go` and `electron/services/activityRecorderService.ts`.
