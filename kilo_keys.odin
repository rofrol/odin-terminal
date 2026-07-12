package vte

// The layer that connects raw parser actions to what they mean for the
// kilo editor. The equivalent of editorReadKey() from the original C,
// just split into:
//   1. parser_advance()   -- bytes -> Action  (in vte.odin)
//   2. key_from_action()  -- Action -> Keyed_Event  (here)
// Editor code only ever calls the latter and gets a ready-made, named key
// plus what kind of event it was.

// Equivalent of the editorKey enum from C. Values >= 1000 so they don't
// collide with any single byte (0-255).
Editor_Key :: enum {
	Arrow_Left = 1000,
	Arrow_Right,
	Arrow_Up,
	Arrow_Down,
	Del_Key,
	Home_Key,
	End_Key,
	Page_Up,
	Page_Down,
}

// What the rest of the editor actually gets: either a plain byte
// (a character to insert, Enter, Backspace, Ctrl+whatever), or a named
// special key.
Key_Event :: union {
	u8,
	Editor_Key,
}

// Whether this is the key going down, auto-repeating while held, or
// coming back up. Only the Kitty Keyboard Protocol (CSI u with the
// "report event types" flag) can ever produce Repeat/Release -- plain
// Print/Execute/legacy-CSI paths only ever produce Press, because a
// classic terminal never tells you when a key was let go.
Key_Action :: enum u8 {
	Press,
	Repeat,
	Release,
}

// A key plus what happened to it. This is what feeds momentary_layer.odin.
Keyed_Event :: struct {
	key:    Key_Event,
	action: Key_Action,
}

// Turns a single Action from the parser into a Keyed_Event, if it's
// something the text editor actually cares about (OSC/DCS are ignored
// for now).
key_from_action :: proc(action: Action) -> (Keyed_Event, bool) {
	switch a in action {
	case Print:
		return Keyed_Event{key = a.ch, action = .Press}, true
	case Execute:
		return Keyed_Event{key = a.code, action = .Press}, true
	case CSI_Dispatch:
		return key_from_csi(a)
	case Esc_Dispatch:
		return key_from_esc(a)
	case OSC_Dispatch, DCS_Hook, DCS_Put, DCS_Unhook:
		return Keyed_Event{}, false
	}
	return Keyed_Event{}, false
}

@(private)
key_from_csi :: proc(csi: CSI_Dispatch) -> (Keyed_Event, bool) {
	switch csi.final {
	case 'A':
		return Keyed_Event{key = Editor_Key.Arrow_Up, action = .Press}, true
	case 'B':
		return Keyed_Event{key = Editor_Key.Arrow_Down, action = .Press}, true
	case 'C':
		return Keyed_Event{key = Editor_Key.Arrow_Right, action = .Press}, true
	case 'D':
		return Keyed_Event{key = Editor_Key.Arrow_Left, action = .Press}, true
	case 'H':
		return Keyed_Event{key = Editor_Key.Home_Key, action = .Press}, true
	case 'F':
		return Keyed_Event{key = Editor_Key.End_Key, action = .Press}, true
	case '~':
		if csi.param_count == 0 {
			return Keyed_Event{}, false
		}
		switch param_value(csi.params[0]) {
		case 1, 7:
			return Keyed_Event{key = Editor_Key.Home_Key, action = .Press}, true
		case 3:
			return Keyed_Event{key = Editor_Key.Del_Key, action = .Press}, true
		case 4, 8:
			return Keyed_Event{key = Editor_Key.End_Key, action = .Press}, true
		case 5:
			return Keyed_Event{key = Editor_Key.Page_Up, action = .Press}, true
		case 6:
			return Keyed_Event{key = Editor_Key.Page_Down, action = .Press}, true
		}
	case 'u':
		// Kitty Keyboard Protocol (CSI u). This is the only sequence
		// shape that can ever carry a real Repeat or Release -- see
		// modifiers:event-type in params[1]. This is the path
		// momentary_layer.odin depends on.
		return key_from_kitty_u(csi)
	}
	return Keyed_Event{}, false
}

@(private)
key_from_kitty_u :: proc(csi: CSI_Dispatch) -> (Keyed_Event, bool) {
	if csi.param_count == 0 {
		return Keyed_Event{}, false
	}

	code := param_value(csi.params[0])
	if code < 0 || code > 255 {
		// Outside kilo's single-byte Print model for now (see the
		// UTF-8 note at the top of vte.odin) -- ignore rather than
		// silently truncate a wide codepoint down to one byte.
		return Keyed_Event{}, false
	}

	action := Key_Action.Press
	if csi.param_count >= 2 && csi.params[1].count >= 2 {
		switch csi.params[1].values[1] {
		case 2:
			action = .Repeat
		case 3:
			action = .Release
		}
	}

	return Keyed_Event{key = u8(code), action = action}, true
}

@(private)
key_from_esc :: proc(esc: Esc_Dispatch) -> (Keyed_Event, bool) {
	// SS3: ESC O <letter> -- same set as CSI, just a different "dialect"
	// used by some terminals in application-cursor-keys mode. Legacy
	// path, so always Press -- no release is ever coming.
	if esc.inter_count == 1 && esc.intermediates[0] == 'O' {
		switch esc.final {
		case 'A':
			return Keyed_Event{key = Editor_Key.Arrow_Up, action = .Press}, true
		case 'B':
			return Keyed_Event{key = Editor_Key.Arrow_Down, action = .Press}, true
		case 'C':
			return Keyed_Event{key = Editor_Key.Arrow_Right, action = .Press}, true
		case 'D':
			return Keyed_Event{key = Editor_Key.Arrow_Left, action = .Press}, true
		case 'H':
			return Keyed_Event{key = Editor_Key.Home_Key, action = .Press}, true
		case 'F':
			return Keyed_Event{key = Editor_Key.End_Key, action = .Press}, true
		}
	}
	return Keyed_Event{}, false
}
