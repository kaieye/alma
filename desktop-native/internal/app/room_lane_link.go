package app

import "github.com/yetone/alma/desktop-native/internal/api"

// laneToRoom takes the person to the room when the chat just opened is the
// hidden thread one of its bots thinks in (metadata.botLane). A bot hands out
// links to the thread it runs in, so one clicked in a reply opened that
// thread: it reads like the room, but what was typed there reached one bot
// and never the room (GitHub: alma-releases#1060).
//
// The hidden thread is in no list, so Back passes over it.
func (a *App) laneToRoom(id string, t *api.Thread) {
	if a.current != id {
		return
	}
	room := sbThreadMeta(t).botLaneRoom
	if room == "" || room == id {
		return
	}
	a.navigate(room)
}
