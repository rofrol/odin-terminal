package vte

import "core:testing"

@(private)
feed :: proc(data: []u8) -> [dynamic]Action {
	p := parser_init()
	actions := make([dynamic]Action)
	for b in data {
		action, ok := parser_advance(&p, b)
		if ok {
			append(&actions, action)
		}
	}
	return actions
}

@(test)
test_plain_text :: proc(t: ^testing.T) {
	actions := feed({'a', 'b'})
	defer delete(actions)

	testing.expect(t, len(actions) == 2, "expected 2 Print actions")
	p0, ok0 := actions[0].(Print)
	testing.expect(t, ok0 && p0.ch == 'a', "first char should be 'a'")
	p1, ok1 := actions[1].(Print)
	testing.expect(t, ok1 && p1.ch == 'b', "second char should be 'b'")
}

@(test)
test_arrow_up :: proc(t: ^testing.T) {
	// ESC [ A
	actions := feed({0x1b, '[', 'A'})
	defer delete(actions)

	testing.expect(t, len(actions) == 1, "expected 1 CSI_Dispatch action")
	csi, ok := actions[0].(CSI_Dispatch)
	testing.expect(t, ok, "action should be CSI_Dispatch")
	testing.expect(t, csi.final == 'A', "final should be 'A'")
	testing.expect(t, csi.param_count == 0, "arrow key has no parameters")
}

@(test)
test_home_with_param :: proc(t: ^testing.T) {
	// ESC [ 1 ~  (Home on some terminals)
	actions := feed({0x1b, '[', '1', '~'})
	defer delete(actions)

	csi, ok := actions[0].(CSI_Dispatch)
	testing.expect(t, ok, "action should be CSI_Dispatch")
	testing.expect(t, csi.final == '~', "final should be '~'")
	testing.expect(t, csi.param_count == 1, "should have 1 parameter")
	testing.expect(t, csi.params[0] == 1, "parameter should be 1")
}

@(test)
test_delete_key :: proc(t: ^testing.T) {
	// ESC [ 3 ~
	actions := feed({0x1b, '[', '3', '~'})
	defer delete(actions)

	csi, ok := actions[0].(CSI_Dispatch)
	testing.expect(t, ok, "action should be CSI_Dispatch")
	testing.expect(t, csi.params[0] == 3, "parameter should be 3")
}

@(test)
test_multiple_params_kitty :: proc(t: ^testing.T) {
	// ESC [ 8 ; 2 u  (kitty keyboard protocol: keycode 8, modifier 2)
	actions := feed({0x1b, '[', '8', ';', '2', 'u'})
	defer delete(actions)

	csi, ok := actions[0].(CSI_Dispatch)
	testing.expect(t, ok, "action should be CSI_Dispatch")
	testing.expect(t, csi.final == 'u', "final should be 'u'")
	testing.expect(t, csi.param_count == 2, "should have 2 parameters")
	testing.expect(t, csi.params[0] == 8, "first parameter is 8")
	testing.expect(t, csi.params[1] == 2, "second parameter is 2")
}

@(test)
test_cursor_position_report :: proc(t: ^testing.T) {
	// ESC [ 24 ; 80 R  (terminal's response to a window-size query)
	data := []u8{0x1b, '[', '2', '4', ';', '8', '0', 'R'}
	actions := feed(data)
	defer delete(actions)

	csi, ok := actions[0].(CSI_Dispatch)
	testing.expect(t, ok, "action should be CSI_Dispatch")
	testing.expect(t, csi.params[0] == 24, "rows: 24")
	testing.expect(t, csi.params[1] == 80, "columns: 80")
}

@(test)
test_osc_terminated_by_bel :: proc(t: ^testing.T) {
	// ESC ] 0 ; title BEL
	data := []u8{0x1b, ']', '0', ';', 'h', 'i', 0x07}
	actions := feed(data)
	defer delete(actions)

	testing.expect(t, len(actions) == 1, "expected 1 OSC_Dispatch action")
	osc, ok := actions[0].(OSC_Dispatch)
	testing.expect(t, ok, "action should be OSC_Dispatch")
	testing.expect(t, string(osc.data) == "0;hi", "OSC content should be \"0;hi\"")
}

@(test)
test_osc_terminated_by_st :: proc(t: ^testing.T) {
	// ESC ] 0 ; abc ESC \
	data := []u8{0x1b, ']', '0', ';', 'a', 'b', 'c', 0x1b, '\\'}
	actions := feed(data)
	defer delete(actions)

	testing.expect(t, len(actions) == 1, "expected 1 OSC_Dispatch action")
	osc, ok := actions[0].(OSC_Dispatch)
	testing.expect(t, ok, "action should be OSC_Dispatch")
	testing.expect(t, string(osc.data) == "0;abc", "OSC content should be \"0;abc\"")
}

@(test)
test_esc_dispatch_no_csi :: proc(t: ^testing.T) {
	// ESC 7 (save cursor, DEC style, no '[')
	actions := feed({0x1b, '7'})
	defer delete(actions)

	esc, ok := actions[0].(Esc_Dispatch)
	testing.expect(t, ok, "action should be Esc_Dispatch")
	testing.expect(t, esc.final == '7', "final should be '7'")
}

@(test)
test_c0_control_in_ground :: proc(t: ^testing.T) {
	actions := feed({0x0d}) // Enter
	defer delete(actions)

	ex, ok := actions[0].(Execute)
	testing.expect(t, ok, "action should be Execute")
	testing.expect(t, ex.code == 0x0d, "code should be 0x0d")
}

@(test)
test_can_aborts_sequence :: proc(t: ^testing.T) {
	// ESC [ 1 ; 2  CAN  -- CSI sequence aborted midway through
	data := []u8{0x1b, '[', '1', ';', '2', 0x18}
	actions := feed(data)
	defer delete(actions)

	testing.expect(t, len(actions) == 1, "expected only the Execute action from CAN")
	ex, ok := actions[0].(Execute)
	testing.expect(t, ok, "action should be Execute")
	testing.expect(t, ex.code == 0x18, "code should be CAN (0x18)")
}

@(test)
test_mixed_stream :: proc(t: ^testing.T) {
	// x ESC [ B y
	data := []u8{'x', 0x1b, '[', 'B', 'y'}
	actions := feed(data)
	defer delete(actions)

	testing.expect(t, len(actions) == 3, "expected 3 actions")
	_, ok0 := actions[0].(Print)
	testing.expect(t, ok0, "first action is Print")
	_, ok1 := actions[1].(CSI_Dispatch)
	testing.expect(t, ok1, "second action is CSI_Dispatch")
	_, ok2 := actions[2].(Print)
	testing.expect(t, ok2, "third action is Print")
}

@(test)
test_dec_private_mode :: proc(t: ^testing.T) {
	// ESC [ ? 25 h  (show cursor)
	data := []u8{0x1b, '[', '?', '2', '5', 'h'}
	actions := feed(data)
	defer delete(actions)

	csi, ok := actions[0].(CSI_Dispatch)
	testing.expect(t, ok, "action should be CSI_Dispatch")
	testing.expect(t, csi.final == 'h', "final should be 'h'")
	testing.expect(t, csi.inter_count == 1 && csi.intermediates[0] == '?', "intermediate should be '?'")
	testing.expect(t, csi.params[0] == 25, "parameter should be 25")
}

@(test)
test_dcs_full_sequence :: proc(t: ^testing.T) {
	// ESC P 1 $ r data ESC \
	data := []u8{0x1b, 'P', '1', '$', 'r', 'd', 'a', 't', 'a', 0x1b, '\\'}
	actions := feed(data)
	defer delete(actions)

	testing.expect(t, len(actions) == 6, "1x Hook + 4x Put + 1x Unhook")

	hook, ok0 := actions[0].(DCS_Hook)
	testing.expect(t, ok0, "first action is DCS_Hook")
	testing.expect(t, hook.final == 'r', "hook's final is 'r'")
	testing.expect(t, hook.param_count == 1 && hook.params[0] == 1, "hook's parameter is 1")
	testing.expect(t, hook.inter_count == 1 && hook.intermediates[0] == '$', "hook's intermediate is '$'")

	expected := []u8{'d', 'a', 't', 'a'}
	for i in 0 ..< 4 {
		put, ok := actions[1 + i].(DCS_Put)
		testing.expect(t, ok, "action should be DCS_Put")
		testing.expect(t, put.byte == expected[i], "DCS_Put byte should match")
	}

	_, ok_unhook := actions[5].(DCS_Unhook)
	testing.expect(t, ok_unhook, "last action is DCS_Unhook")
}

@(test)
test_ss3_home :: proc(t: ^testing.T) {
	// ESC O H (SS3, application-cursor-keys mode)
	actions := feed({0x1b, 'O', 'H'})
	defer delete(actions)

	testing.expect(t, len(actions) == 1, "expected 1 Esc_Dispatch action")
	esc, ok := actions[0].(Esc_Dispatch)
	testing.expect(t, ok, "action should be Esc_Dispatch")
	testing.expect(t, esc.final == 'H', "final should be 'H'")
	testing.expect(t, esc.inter_count == 1 && esc.intermediates[0] == 'O', "intermediate should be 'O'")
}

@(test)
test_sos_pm_apc_is_swallowed :: proc(t: ^testing.T) {
	// ESC _ whatever ESC \  (APC) -- produces no action at all
	data := []u8{0x1b, '_', 'j', 'u', 'n', 'k', 0x1b, '\\'}
	actions := feed(data)
	defer delete(actions)

	testing.expect(t, len(actions) == 0, "APC should not produce any action")
}
