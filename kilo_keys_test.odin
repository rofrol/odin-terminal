package vte

import "core:testing"

@(private)
key_from_bytes :: proc(data: []u8) -> (Key_Event, bool) {
	p := parser_init()
	for b in data {
		action, ok := parser_advance(&p, b)
		if ok {
			return key_from_action(action)
		}
	}
	return nil, false
}

@(test)
test_key_plain_char :: proc(t: ^testing.T) {
	key, ok := key_from_bytes({'q'})
	testing.expect(t, ok, "a plain char should produce a Key_Event")
	b, is_byte := key.(u8)
	testing.expect(t, is_byte && b == 'q', "should be the byte 'q'")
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
		key, ok := key_from_bytes(seq[:])
		testing.expect(t, ok, "an arrow key should produce a Key_Event")
		ek, is_ek := key.(Editor_Key)
		testing.expect(t, is_ek && ek == c.expected, "wrong arrow key")
	}
}

@(test)
test_key_home_end_csi_letter :: proc(t: ^testing.T) {
	key_h, ok_h := key_from_bytes({0x1b, '[', 'H'})
	testing.expect(t, ok_h, "ESC [ H should produce a Key_Event")
	ek_h, is_ek_h := key_h.(Editor_Key)
	testing.expect(t, is_ek_h && ek_h == .Home_Key, "ESC [ H -> Home_Key")

	key_f, ok_f := key_from_bytes({0x1b, '[', 'F'})
	testing.expect(t, ok_f, "ESC [ F should produce a Key_Event")
	ek_f, is_ek_f := key_f.(Editor_Key)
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
		key, ok := key_from_bytes(seq[:])
		testing.expect(t, ok, "a tilde-terminated sequence should produce a Key_Event")
		ek, is_ek := key.(Editor_Key)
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
		key, ok := key_from_bytes(seq[:])
		testing.expect(t, ok, "an SS3 sequence should produce a Key_Event")
		ek, is_ek := key.(Editor_Key)
		testing.expect(t, is_ek && ek == c.expected, "wrong value for an SS3 sequence")
	}
}

@(test)
test_key_control_chars :: proc(t: ^testing.T) {
	// Backspace in kilo is usually 127 (DEL) or 8 (BS) -- both land as
	// Execute -> a plain byte, the editor itself decides what to do with it.
	key, ok := key_from_bytes({0x0d}) // Enter
	testing.expect(t, ok, "Enter should produce a Key_Event")
	b, is_byte := key.(u8)
	testing.expect(t, is_byte && b == 0x0d, "should be the byte 0x0d")
}

@(test)
test_key_unrecognized_csi_returns_false :: proc(t: ^testing.T) {
	// ESC [ 9 9 ~  -- a parameter outside the known table, nothing
	// meaningful for kilo
	key, ok := key_from_bytes({0x1b, '[', '9', '9', '~'})
	testing.expect(t, !ok, "an unrecognized sequence should not produce a Key_Event")
	_ = key
}
