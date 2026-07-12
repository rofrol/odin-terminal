package vte

// A generic Momentary Layer (MoL) state machine, modeled on the same
// concept from keyboard firmware like ZMK (&mo behavior) and
// implemented by ki-editor for actions like Delete: hold the trigger
// key to enter a submode, release to leave it; a quick tap (press then
// release with nothing else happening) runs a single "tap action"
// instead.
//
// This ONLY works with real press/repeat/release events -- i.e. it
// needs Keyed_Event values coming from the Kitty Keyboard Protocol
// path (key_from_kitty_u in kilo_keys.odin). Legacy Print/Execute/CSI
// events are always Key_Action.Press with no Release ever following,
// so feeding one of those as a trigger will get stuck in .Pending
// forever. The editor is responsible for only wiring a trigger key to
// a Momentary_Layer after confirming the terminal actually supports
// CSI u (via the "CSI ? u" query) -- this module can't detect that
// itself, it just trusts whatever events it's given.
//
// How "tap" vs "hold" is decided, without needing a wall-clock timer:
//   - If the trigger key auto-repeats (event-type 2) before anything
//     else happens, that's unambiguously a hold -- you don't get OS
//     key-repeat from a quick tap.
//   - If any OTHER key is pressed while the trigger is still down
//     (before its own release), that's also treated as a hold -- the
//     same "hold-on-interrupt" rule mechanical keyboards use.
//   - Otherwise, if the trigger is released before either of the
//     above happens, it's a tap.

Layer_State :: enum u8 {
	Idle,    // trigger not held
	Pending, // trigger just pressed, waiting to see if it's a tap or a hold
	Active,  // trigger held, layer engaged
}

Momentary_Layer :: struct {
	trigger: u8, // the key that activates this layer while held
	state:   Layer_State,
}

momentary_layer_init :: proc(trigger: u8) -> Momentary_Layer {
	return Momentary_Layer{trigger = trigger, state = .Idle}
}

// The trigger was tapped (pressed and released with nothing else
// happening in between) -- run the tap action.
Layer_Tap :: struct {}

// The trigger is now being held -- the layer just became active.
Layer_Entered :: struct {}

// The trigger was released while the layer was active -- back to normal.
Layer_Exited :: struct {}

// Some other key event, to be handled either as a normal keypress
// (layer_active == false) or routed through the layer's own keymap
// (layer_active == true).
Layer_Passthrough :: struct {
	event:        Keyed_Event,
	layer_active: bool,
}

Layer_Result :: union {
	Layer_Tap,
	Layer_Entered,
	Layer_Exited,
	Layer_Passthrough,
}

// Feed one Keyed_Event through the layer. Returns nil if nothing
// externally observable happened yet (e.g. the trigger was just
// pressed and we're still waiting to see if it's a tap or a hold).
momentary_layer_advance :: proc(m: ^Momentary_Layer, event: Keyed_Event) -> Layer_Result {
	is_trigger := false
	if b, ok := event.key.(u8); ok && b == m.trigger {
		is_trigger = true
	}

	if is_trigger {
		switch event.action {
		case .Press:
			if m.state == .Idle {
				m.state = .Pending
			}
			return nil
		case .Repeat:
			if m.state == .Pending {
				m.state = .Active
				return Layer_Entered{}
			}
			return nil
		case .Release:
			switch m.state {
			case .Pending:
				m.state = .Idle
				return Layer_Tap{}
			case .Active:
				m.state = .Idle
				return Layer_Exited{}
			case .Idle:
				return nil
			}
		}
		return nil
	}

	// Not the trigger. A press/repeat of some other key while the
	// trigger is still Pending counts as an interrupt -- promote to
	// Active right now, this same event is the first one the layer map
	// should see.
	if m.state == .Pending && (event.action == .Press || event.action == .Repeat) {
		m.state = .Active
		return Layer_Passthrough{event = event, layer_active = true}
	}

	return Layer_Passthrough{event = event, layer_active = m.state == .Active}
}
