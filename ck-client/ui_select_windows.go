package main

import (
	"fmt"

	"github.com/lxn/walk"
	"github.com/lxn/win"
)

// Select mode of the Profiles page: tick profiles (or all / none) and delete the ticked ones together.

// toggleSelect switches the select mode on and off.
func (g *gui) toggleSelect() {
	v := g.pv
	v.mu.Lock()
	v.selMode = !v.selMode
	v.checked = map[string]bool{}
	on := v.selMode
	v.mu.Unlock()
	g.selRow.SetVisible(on)
	if on {
		g.selBtn.set("Done", cPrim, cPrimDk)
	} else {
		g.selBtn.set("Select", cCard, cText)
	}
	g.selChanged()
	v.list.Invalidate()
}

// selChanged refreshes the "Delete (N)" label.
func (g *gui) selChanged() {
	v := g.pv
	v.mu.Lock()
	n := len(v.checked)
	v.mu.Unlock()
	if n == 0 {
		g.selDel.set("Delete", cCard, cMuted)
		g.selDel.enabled = false
	} else {
		g.selDel.set(fmt.Sprintf("Delete (%d)", n), cCard, cErr)
		g.selDel.enabled = true
	}
}

func (g *gui) selectAll() {
	v := g.pv
	v.mu.Lock()
	for _, p := range g.profiles {
		v.checked[p.Name] = true
	}
	v.mu.Unlock()
	g.selChanged()
	v.list.Invalidate()
}

func (g *gui) selectNone() {
	v := g.pv
	v.mu.Lock()
	v.checked = map[string]bool{}
	v.mu.Unlock()
	g.selChanged()
	v.list.Invalidate()
}

// deleteChecked deletes the ticked profiles after one question. The profile that is connected right now
// is never deleted.
func (g *gui) deleteChecked() {
	v := g.pv
	v.mu.Lock()
	var names []string
	for _, p := range g.profiles { // in list order
		if v.checked[p.Name] {
			names = append(names, p.Name)
		}
	}
	v.mu.Unlock()
	if len(names) == 0 {
		return
	}
	snap := g.app.Snapshot()
	busy := snap.State != "idle"
	var del []string
	skipped := ""
	for _, n := range names {
		if busy && snap.Active == n {
			skipped = n
			continue
		}
		del = append(del, n)
	}
	if len(del) == 0 {
		walk.MsgBox(g.mw, appName, "\""+skipped+"\" is connected right now. Disconnect first.", walk.MsgBoxIconInformation)
		return
	}
	q := fmt.Sprintf("Delete %d profile(s)?", len(del))
	if len(del) == 1 {
		q = "Delete profile \"" + del[0] + "\"?"
	}
	if skipped != "" {
		q += "\r\n\r\n\"" + skipped + "\" is connected and stays."
	}
	if walk.MsgBox(g.mw, appName, q, walk.MsgBoxYesNo|walk.MsgBoxIconQuestion) != win.IDYES {
		return
	}
	for _, n := range del {
		g.app.store.Delete(n)
	}
	v.mu.Lock()
	v.checked = map[string]bool{}
	v.mu.Unlock()
	g.reloadProfiles("")
	g.selChanged()
}
