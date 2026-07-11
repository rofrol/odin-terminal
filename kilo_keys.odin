package vte

// The layer that connects raw parser actions to what they mean for the
// kilo editor. The equivalent of editorReadKey() from the original C,
// just split into:
//   1. parser_advance()   -- bytes -> Action  (in vte.odin)
//   2. key_from_action()  -- Action -> Key_Event  (here)
// Editor code only ever calls the latter and gets a ready-made, named key.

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

// Turns a single Action from the parser into a Key_Event, if it's
// something the text editor actually cares about (OSC/DCS are ignored
// for now).
key_from_action :: proc(action: Action) -> (Key_Event, bool) {
	switch a in action {
	case Print:
		return a.ch, true
	case Execute:
		return a.code, true
	case CSI_Dispatch:
		return key_from_csi(a)
	case Esc_Dispatch:
		return key_from_esc(a)
	case OSC_Dispatch, DCS_Hook, DCS_Put, DCS_Unhook:
		return nil, false
	}
	return nil, false
}

@(private)
key_from_csi :: proc(csi: CSI_Dispatch) -> (Key_Event, bool) {
	switch csi.final {
	case 'A':
		return Editor_Key.Arrow_Up, true
	case 'B':
		return Editor_Key.Arrow_Down, true
	case 'C':
		return Editor_Key.Arrow_Right, true
	case 'D':
		return Editor_Key.Arrow_Left, true
	case 'H':
		return Editor_Key.Home_Key, true
	case 'F':
		return Editor_Key.End_Key, true
	case '~':
		if csi.param_count == 0 {
			return nil, false
		}
		switch csi.params[0] {
		case 1, 7:
			return Editor_Key.Home_Key, true
		case 3:
			return Editor_Key.Del_Key, true
		case 4, 8:
			return Editor_Key.End_Key, true
		case 5:
			return Editor_Key.Page_Up, true
		case 6:
			return Editor_Key.Page_Down, true
		}
	}
	return nil, false
}

@(private)
key_from_esc :: proc(esc: Esc_Dispatch) -> (Key_Event, bool) {
	// SS3: ESC O <letter> -- same set as CSI, just a different "dialect"
	// used by some terminals in application-cursor-keys mode.
	if esc.inter_count == 1 && esc.intermediates[0] == 'O' {
		switch esc.final {
		case 'A':
			return Editor_Key.Arrow_Up, true
		case 'B':
			return Editor_Key.Arrow_Down, true
		case 'C':
			return Editor_Key.Arrow_Right, true
		case 'D':
			return Editor_Key.Arrow_Left, true
		case 'H':
			return Editor_Key.Home_Key, true
		case 'F':
			return Editor_Key.End_Key, true
		}
	}
	return nil, false
}
