package herdr

import (
	"os"
	"strings"
	"sync"
	"time"

	"github.com/yetone/alma/server-go/internal/jsonx"
)

// A chat outlives its folder: `git worktree remove`, a branch put away, a
// drive taken out. The agent is still there and its row looks like any other,
// while whatever it runs next happens somewhere else: omp's "!pwd -P" answered
// the home folder (GitHub: #1802). Its pane carries folder_gone, the folder
// that isn't there, for the clients to say so, and a "!" command, which the
// person means for that folder, is refused. A message goes as ever: an agent
// that took its own worktree away when it was done is asked for the next thing.

const folderGoneTTL = 5 * time.Second

type folderSeen struct {
	at   time.Time
	gone bool
	busy bool
}

// FolderGone is whether folders of this computer are gone. A look is taken
// behind the answer, every few seconds at most, since a folder on a network
// drive may take its time; the answer before it stands meanwhile.
type FolderGone struct {
	mu       sync.Mutex
	seen     map[string]folderSeen
	onChange func()
	now      func() time.Time
	// goFn runs a look (nil: a goroutine); gone takes it (nil: folderIsGone).
	goFn func(func())
	gone func(string) bool
}

// NewFolderGone: onChange is told when an answer turned.
func NewFolderGone(onChange func()) *FolderGone {
	return &FolderGone{seen: map[string]folderSeen{}, onChange: onChange}
}

// folderIsGone is a folder that isn't there. One that can't be read (no
// permission, a drive that doesn't answer) is not known to be gone.
func folderIsGone(dir string) bool {
	if dir == "" {
		return false
	}
	_, err := os.Stat(hereDir(dir))
	return os.IsNotExist(err)
}

// namedFolder is a folder as it was named: Linux says " (deleted)" after the
// path of a process's folder that is gone.
func namedFolder(dir string) string { return strings.TrimSuffix(dir, " (deleted)") }

// Look is what is known of dir now.
func (f *FolderGone) Look(dir string) bool {
	dir = namedFolder(dir)
	if f == nil || dir == "" {
		return false
	}
	now := time.Now
	if f.now != nil {
		now = f.now
	}
	f.mu.Lock()
	s, had := f.seen[dir]
	if s.busy || (had && now().Sub(s.at) < folderGoneTTL) {
		f.mu.Unlock()
		return s.gone
	}
	s.busy = true
	f.seen[dir] = s
	f.mu.Unlock()
	look := func() {
		gone := f.gone
		if gone == nil {
			gone = folderIsGone
		}
		is := gone(dir)
		f.mu.Lock()
		was := f.seen[dir].gone
		f.seen[dir] = folderSeen{at: now(), gone: is}
		for d, s := range f.seen { // folders no chat has any more
			if !s.busy && now().Sub(s.at) > time.Hour {
				delete(f.seen, d)
			}
		}
		f.mu.Unlock()
		if is != was && f.onChange != nil {
			f.onChange()
		}
	}
	if f.goFn != nil {
		f.goFn(look)
	} else {
		go look()
	}
	return s.gone
}

// goneFolder is the folder of an agent's pane on this computer when it is
// gone, "" otherwise.
func (x *PaneExtras) goneFolder(id string, pane *jsonx.Object) string {
	if x.FolderGone == nil || CoreRemoteAddress(true, id) != "" { // another computer's path says nothing here
		return ""
	}
	if a, _ := pane.Val("agent").(string); a == "" {
		return ""
	}
	dir, _ := paneFolderOf(pane).(string)
	if dir = namedFolder(dir); !x.FolderGone(dir) {
		return ""
	}
	return dir
}

// withFolderGone is a pane's extra fields with folder_gone.
func (x *PaneExtras) withFolderGone(id string, pane, out *jsonx.Object) *jsonx.Object {
	dir := x.goneFolder(id, pane)
	if dir == "" {
		return out
	}
	if out == nil {
		out = jsonx.NewObject()
	}
	out.Set("folder_gone", dir)
	return out
}

// bangWithoutFolder is the refusal of a "!" command in a chat whose folder is
// gone; nil for everything else.
func (r *CallRouter) bangWithoutFolder(p *jsonx.Object) error {
	text, _ := p.Val("text").(string)
	t := strings.TrimLeftFunc(text, jsonx.IsJSSpace)
	if !strings.HasPrefix(t, "!") || runsAsCommand(t) {
		return nil // a message, or one that PlainPrompt makes one
	}
	id, _ := strAt(p, "target")
	if id == "" || CoreRemoteAddress(true, id) != "" {
		return nil
	}
	for _, v := range r.currentPanes() {
		o := objOf(v)
		if o == nil || o.Val("pane_id") != id {
			continue
		}
		dir, _ := paneFolderOf(o).(string)
		if dir = namedFolder(dir); folderIsGone(dir) {
			return &RPCError{Code: "folder_gone", Message: "the folder of this chat is gone, so the command was not run: " + dir}
		}
		return nil
	}
	return nil
}
