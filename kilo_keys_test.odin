package vte

import "core:testing"

@(private)
key_from_bytes :: proc(data: []u8) -> (Keyed_Event, bool) {
	p := parser_init()
	for b in data {
		action, ok := parser_advance(&p, b)
		if ok {
			return key_from_action(action)
		}
	}
	return Keyed_Event{}, false
}

@(test)
test_key_plain_char :: proc(t: ^testing.T) {
	ev, ok := key_from_bytes({'q'})
	testing.expect(t, ok, "a plain char should produce a Keyed_Event")
	b, is_byte := ev.key.(u8)
	testing.expect(t, is_byte && b == 'q', "should be the byte 'q'")
	testing.expect(t, ev.action == .Press, "legacy Print is always Press")
}

@(private)
Arrow_Case :: struct {
	seq:      [3]u8,
	expected: Editor_Key,
}

@(test)
test_key_arrows_csi :: proc(t: ^testing.T) {
	cases := []Arrow_Case{
		{{0x1b, '[', 'A'}, .Arrow_Up},
		{{0x1b, '[', 'B'}, .Arrow_Down},
		{{0x1b, '[', 'C'}, .Arrow_Right},
		{{0x1b, '[', 'D'}, .Arrow_Left},
	}
	for c in cases {
		seq := c.seq
		ev, ok := key_from_bytes(seq[:])
		testing.expect(t, ok, "an arrow key should produce a Keyed_Event")
		ek, is_ek := ev.key.(Editor_Key)
		testing.expect(t, is_ek && ek == c.expected, "wrong arrow key")
		testing.expect(t, ev.action == .Press, "legacy CSI arrows are always Press")
	}
}

@(test)
test_key_home_end_csi_letter :: proc(t: ^testing.T) {
	ev_h, ok_h := key_from_bytes({0x1b, '[', 'H'})
	testing.expect(t, ok_h, "ESC [ H should produce a Keyed_Event")
	ek_h, is_ek_h := ev_h.key.(Editor_Key)
	testing.expect(t, is_ek_h && ek_h == .Home_Key, "ESC [ H -> Home_Key")

	ev_f, ok_f := key_from_bytes({0x1b, '[', 'F'})
	testing.expect(t, ok_f, "ESC [ F should produce a Keyed_Event")
	ek_f, is_ek_f := ev_f.key.(Editor_Key)
	testing.expect(t, is_ek_f && ek_f == .End_Key, "ESC [ F -> End_Key")
}

@(private)
Tilde_Case :: struct {
	seq:      [4]u8,
	expected: Editor_Key,
}

@(test)
test_key_tilde_variants :: proc(t: ^testing.T) {
	cases := []Tilde_Case{
		{{0x1b, '[', '1', '~'}, .Home_Key},
		{{0x1b, '[', '7', '~'}, .Home_Key},
		{{0x1b, '[', '3', '~'}, .Del_Key},
		{{0x1b, '[', '4', '~'}, .End_Key},
		{{0x1b, '[', '8', '~'}, .End_Key},
		{{0x1b, '[', '5', '~'}, .Page_Up},
		{{0x1b, '[', '6', '~'}, .Page_Down},
	}
	for c in cases {
		seq := c.seq
		ev, ok := key_from_bytes(seq[:])
		testing.expect(t, ok, "a tilde-terminated sequence should produce a Keyed_Event")
		ek, is_ek := ev.key.(Editor_Key)
		testing.expect(t, is_ek && ek == c.expected, "wrong value for a tilde-terminated sequence")
	}
}

@(private)
SS3_Case :: struct {
	seq:      [3]u8,
	expected: Editor_Key,
}

@(test)
test_key_ss3_variants :: proc(t: ^testing.T) {
	cases := []SS3_Case{
		{{0x1b, 'O', 'A'}, .Arrow_Up},
		{{0x1b, 'O', 'B'}, .Arrow_Down},
		{{0x1b, 'O', 'C'}, .Arrow_Right},
		{{0x1b, 'O', 'D'}, .Arrow_Left},
		{{0x1b, 'O', 'H'}, .Home_Key},
		{{0x1b, 'O', 'F'}, .End_Key},
	}
	for c in cases {
		seq := c.seq
		ev, ok := key_from_bytes(seq[:])
		testing.expect(t, ok, "an SS3 sequence should produce a Keyed_Event")
		ek, is_ek := ev.key.(Editor_Key)
		testing.expect(t, is_ek && ek == c.expected, "wrong value for an SS3 sequence")
	}
}

@(test)
test_key_control_chars :: proc(t: ^testing.T) {
	// Backspace in kilo is usually 127 (DEL) or 8 (BS) -- both land as
	// Execute -> a plain byte, the editor itself decides what to do with it.
	ev, ok := key_from_bytes({0x0d}) // Enter
	testing.expect(t, ok, "Enter should produce a Keyed_Event")
	b, is_byte := ev.key.(u8)
	testing.expect(t, is_byte && b == 0x0d, "should be the byte 0x0d")
}

@(test)
test_key_unrecognized_csi_returns_false :: proc(t: ^testing.T) {
	// ESC [ 9 9 ~  -- a parameter outside the known table, nothing
	// meaningful for kilo
	ev, ok := key_from_bytes({0x1b, '[', '9', '9', '~'})
	testing.expect(t, !ok, "an unrecognized sequence should not produce a Keyed_Event")
	_ = ev
}

// -- Kitty Keyboard Protocol (CSI u) --------------------------------------

@(test)
test_key_kitty_press :: proc(t: ^testing.T) {
	// ESC [ 118 u  -- 'v' pressed, no modifiers param at all (bare press)
	data := []u8{0x1b, '[', '1', '1', '8', 'u'}
	ev, ok := key_from_bytes(data)
	testing.expect(t, ok, "a bare CSI u press should produce a Keyed_Event")
	b, is_byte := ev.key.(u8)
	testing.expect(t, is_byte && b == 'v', "key should be 'v' (118)")
	testing.expect(t, ev.action == .Press, "no event-type sub-value means Press")
}

@(test)
test_key_kitty_repeat :: proc(t: ^testing.T) {
	// ESC [ 118 ; 1:2 u  -- 'v' held down, auto-repeating (event-type 2)
	data := []u8{0x1b, '[', '1', '1', '8', ';', '1', ':', '2', 'u'}
	ev, ok := key_from_bytes(data)
	testing.expect(t, ok, "a CSI u repeat should produce a Keyed_Event")
	b, is_byte := ev.key.(u8)
	testing.expect(t, is_byte && b == 'v', "key should be 'v'")
	testing.expect(t, ev.action == .Repeat, "event-type 2 means Repeat")
}

@(test)
test_key_kitty_release :: proc(t: ^testing.T) {
	// ESC [ 118 ; 1:3 u  -- 'v' released (event-type 3)
	data := []u8{0x1b, '[', '1', '1', '8', ';', '1', ':', '3', 'u'}
	ev, ok := key_from_bytes(data)
	testing.expect(t, ok, "a CSI u release should produce a Keyed_Event")
	b, is_byte := ev.key.(u8)
	testing.expect(t, is_byte && b == 'v', "key should be 'v'")
	testing.expect(t, ev.action == .Release, "event-type 3 means Release")
}

@(test)
test_key_kitty_wide_codepoint_ignored :: proc(t: ^testing.T) {
	// ESC [ 955 u  -- U+03BB (lambda), outside kilo's single-byte model
	data := []u8{0x1b, '[', '9', '5', '5', 'u'}
	ev, ok := key_from_bytes(data)
	testing.expect(t, !ok, "a codepoint above 255 should be ignored, not truncated")
	_ = ev
}
