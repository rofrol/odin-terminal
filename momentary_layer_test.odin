package vte

import "core:testing"

@(private)
press :: proc(b: u8) -> Keyed_Event {
	return Keyed_Event{key = b, action = .Press}
}

@(private)
repeat_key :: proc(b: u8) -> Keyed_Event {
	return Keyed_Event{key = b, action = .Repeat}
}

@(private)
release :: proc(b: u8) -> Keyed_Event {
	return Keyed_Event{key = b, action = .Release}
}

@(test)
test_mol_tap :: proc(t: ^testing.T) {
	// Quick press+release of the trigger, nothing else happens -> Tap.
	m := momentary_layer_init('v')

	r1 := momentary_layer_advance(&m, press('v'))
	testing.expect(t, r1 == nil, "press should not resolve yet -- could still be a tap")
	testing.expect(t, m.state == .Pending, "state should be Pending after the trigger is pressed")

	r2 := momentary_layer_advance(&m, release('v'))
	_, is_tap := r2.(Layer_Tap)
	testing.expect(t, is_tap, "press then release with nothing in between should be a Tap")
	testing.expect(t, m.state == .Idle, "state should return to Idle after a tap")
}

@(test)
test_mol_hold_via_repeat :: proc(t: ^testing.T) {
	// The trigger key auto-repeats -> that alone is enough to call it a hold.
	m := momentary_layer_init('v')

	_ = momentary_layer_advance(&m, press('v'))
	r := momentary_layer_advance(&m, repeat_key('v'))
	_, entered := r.(Layer_Entered)
	testing.expect(t, entered, "a repeat of the trigger should enter the layer")
	testing.expect(t, m.state == .Active, "state should be Active after entering")

	r2 := momentary_layer_advance(&m, release('v'))
	_, exited := r2.(Layer_Exited)
	testing.expect(t, exited, "releasing the trigger while Active should exit the layer")
	testing.expect(t, m.state == .Idle, "state should return to Idle after exiting")
}

@(test)
test_mol_hold_via_interrupt :: proc(t: ^testing.T) {
	// Another key is pressed while the trigger is still down -> hold,
	// and that same interrupting event is routed through the layer.
	m := momentary_layer_init('v')

	_ = momentary_layer_advance(&m, press('v'))

	r := momentary_layer_advance(&m, press('x'))
	passthrough, ok := r.(Layer_Passthrough)
	testing.expect(t, ok, "the interrupting key should come back as Passthrough")
	testing.expect(t, passthrough.layer_active, "layer should already be active for this very event")
	b, is_byte := passthrough.event.key.(u8)
	testing.expect(t, is_byte && b == 'x', "the passed-through event should be the interrupting key")
	testing.expect(t, m.state == .Active, "state should be Active after the interrupt")

	// A second unrelated key while still held stays routed through the layer.
	r2 := momentary_layer_advance(&m, press('y'))
	passthrough2, ok2 := r2.(Layer_Passthrough)
	testing.expect(t, ok2, "subsequent keys should also come back as Passthrough")
	testing.expect(t, passthrough2.layer_active, "layer should still be active")

	r3 := momentary_layer_advance(&m, release('v'))
	_, exited := r3.(Layer_Exited)
	testing.expect(t, exited, "releasing the trigger should exit the layer")
}

@(test)
test_mol_normal_typing_untouched :: proc(t: ^testing.T) {
	// The trigger is never pressed at all -- everything just passes
	// through with layer_active == false, same as if MoL didn't exist.
	m := momentary_layer_init('v')

	r := momentary_layer_advance(&m, press('x'))
	passthrough, ok := r.(Layer_Passthrough)
	testing.expect(t, ok, "a normal key should come back as Passthrough")
	testing.expect(t, !passthrough.layer_active, "layer should not be active for unrelated typing")
	testing.expect(t, m.state == .Idle, "state should stay Idle")
}

@(test)
test_mol_release_while_idle_is_a_noop :: proc(t: ^testing.T) {
	// Releasing the trigger without ever having pressed it (e.g. focus
	// changed mid-hold, or a stray event) shouldn't produce a Tap.
	m := momentary_layer_init('v')

	r := momentary_layer_advance(&m, release('v'))
	testing.expect(t, r == nil, "a release with no matching press should be a no-op")
	testing.expect(t, m.state == .Idle, "state should stay Idle")
}

@(test)
test_mol_repeat_of_other_key_also_counts_as_interrupt :: proc(t: ^testing.T) {
	// A REPEAT (not just a fresh Press) of some other key while Pending
	// should also promote to Active -- e.g. the user was already holding
	// Right and then pressed v.
	m := momentary_layer_init('v')

	_ = momentary_layer_advance(&m, press('v'))
	r := momentary_layer_advance(&m, repeat_key('x'))
	passthrough, ok := r.(Layer_Passthrough)
	testing.expect(t, ok, "a repeat of another key should also come back as Passthrough")
	testing.expect(t, passthrough.layer_active, "a repeat of another key should also count as an interrupt")
}
