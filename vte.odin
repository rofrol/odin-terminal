package vte

// A simple ANSI/VT escape sequence parser, modeled on Paul Williams'
// state machine (the same one the `vte` crate from Alacritty is based
// on). It separates "how to read bytes" from "what they mean" -- the
// latter is up to the calling editor code.
//
// Simplifications relative to a "real" vte, made deliberately for kilo:
//   - Print operates on single bytes, no UTF-8 decoding (kilo starts out
//     assuming ASCII anyway; if you get to Unicode, Print{ch} can be
//     swapped for a small UTF-8 decoder hooked into Ground).
//   - SOS/PM/APC (ESC X / ESC ^ / ESC _) are recognized and correctly
//     consumed up to the terminator, but don't produce an action --
//     kilo doesn't need them anyway.
//   - CSI sub-parameters (separated by ':', e.g. the Kitty Keyboard
//     Protocol's unicode-key-code:shifted-key:base-layout-key, or
//     modifiers:event-type) ARE modeled as a nested structure -- see
//     Param below -- since collapsing them into plain ';'-separated
//     parameters silently corrupts protocols that rely on them (like
//     CSI u / KKP). DCS headers do NOT get sub-parameter support: ':'
//     inside a DCS header is treated as malformed input (routes to
//     DCS_Ignore), matching real-world usage where DCS headers never
//     carry colon-separated sub-parameters.
//   - "report associated text" (a third, colon-separated list of
//     Unicode codepoints that some KKP events carry) is out of scope
//     entirely -- CSI_Dispatch only exposes numeric params/intermediates
//     /final, not arbitrary trailing text.

Max_Params        :: 16
Max_Subparams      :: 4
Max_Intermediates :: 2
Max_Osc_Len        :: 256

Parser_State :: enum u8 {
	Ground,
	Escape,
	Escape_Intermediate,
	CSI_Entry,
	CSI_Param,
	CSI_Intermediate,
	CSI_Ignore,
	OSC_String,
	DCS_Entry,
	DCS_Param,
	DCS_Intermediate,
	DCS_Passthrough,
	DCS_Ignore,
}

// -- Actions ---------------------------------------------------------------

// A single CSI/DCS parameter, e.g. the "97:65:97" in
// "CSI 97:65:97;3:1u" (a Kitty Keyboard Protocol press event: unicode
// key code, shifted key, base-layout key). Most parameters in practice
// only ever use one value (count == 1); sub-parameters are the
// exception, not the rule. Use param_value() to grab the first value
// when you don't care about sub-parameters at all.
Param :: struct {
	values: [Max_Subparams]int,
	count:  int,
}

// Returns the primary (first) value of a parameter, or 0 if the
// parameter was never set. This is what you want for the common case
// (arrows, Home/End/Del, cursor position reports) where sub-parameters
// don't apply.
param_value :: proc(param: Param) -> int {
	if param.count > 0 {
		return param.values[0]
	}
	return 0
}

Print :: struct {
	ch: u8,
}

Execute :: struct {
	code: u8,
}

CSI_Dispatch :: struct {
	params:        [Max_Params]Param,
	param_count:   int,
	intermediates: [Max_Intermediates]u8,
	inter_count:   int,
	final:         u8,
}

Esc_Dispatch :: struct {
	intermediates: [Max_Intermediates]u8,
	inter_count:   int,
	final:         u8,
}

OSC_Dispatch :: struct {
	data: []u8, // only valid until the next call to parser_advance, copy it if you need it longer
}

DCS_Hook :: struct {
	params:        [Max_Params]Param,
	param_count:   int,
	intermediates: [Max_Intermediates]u8,
	inter_count:   int,
	final:         u8,
}

DCS_Put :: struct {
	byte: u8,
}

DCS_Unhook :: struct {}

Action :: union {
	Print,
	Execute,
	CSI_Dispatch,
	Esc_Dispatch,
	OSC_Dispatch,
	DCS_Hook,
	DCS_Put,
	DCS_Unhook,
}

// -- Parser ----------------------------------------------------------------

Parser :: struct {
	state: Parser_State,

	params:         [Max_Params]Param,
	param_count:    int,
	subparam_idx:   int, // how many sub-values already pushed into the current top-level param
	subparam_accum: int, // digits accumulated for the sub-value not yet pushed
	any_param_byte: bool, // whether we've seen any digit/':'/';' since the last reset

	intermediates: [Max_Intermediates]u8,
	inter_count:   int,

	osc_buf:       [Max_Osc_Len]u8,
	osc_len:       int,
	osc_ignoring:  bool, // SOS/PM/APC: consume but don't produce an action

	esc_seen_in_string: bool, // waiting for '\' after ESC inside OSC/DCS-passthrough
}

parser_init :: proc() -> Parser {
	return Parser{state = .Ground}
}

reset_params :: proc(p: ^Parser) {
	p.param_count = 0
	p.subparam_idx = 0
	p.subparam_accum = 0
	p.any_param_byte = false
	p.inter_count = 0
}

// Push the sub-value currently being accumulated into the current
// top-level parameter's value list, and advance to the next
// sub-parameter slot. Called on ':' (more sub-values coming) and as
// the first step of close_param (the final sub-value before ';' or a
// final byte).
push_subparam :: proc(p: ^Parser) {
	if p.param_count < Max_Params && p.subparam_idx < Max_Subparams {
		p.params[p.param_count].values[p.subparam_idx] = p.subparam_accum
	}
	p.subparam_idx += 1
	p.subparam_accum = 0
}

// Close out the current top-level parameter: push its last pending
// sub-value, record how many sub-values it ended up with, and advance
// to the next top-level parameter slot. Called on ';' and, once more,
// right before dispatch to close whichever parameter was still open.
close_param :: proc(p: ^Parser) {
	push_subparam(p)
	if p.param_count < Max_Params {
		count := p.subparam_idx
		if count > Max_Subparams {
			count = Max_Subparams
		}
		p.params[p.param_count].count = count
	}
	p.param_count += 1
	p.subparam_idx = 0
}

push_intermediate :: proc(p: ^Parser, b: u8) {
	if p.inter_count < Max_Intermediates {
		p.intermediates[p.inter_count] = b
		p.inter_count += 1
	}
}

// Close out whichever top-level parameter is still pending, right
// before dispatch. If no digit/':'/'`;' was ever seen (e.g. plain
// "ESC[A"), there's nothing to close and param_count stays 0.
finalize_params :: proc(p: ^Parser) {
	if p.any_param_byte {
		close_param(p)
	}
}

// Feed the parser one byte. Returns an action if this byte completed one.
parser_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	// CAN/SUB always abort the current sequence and return to Ground.
	if b == 0x18 || b == 0x1a {
		p.state = .Ground
		reset_params(p)
		return Execute{code = b}, true
	}

	// ESC (re)starts an escape sequence everywhere except inside
	// OSC/DCS strings, where it instead signals a potential ST
	// terminator (ESC \). DCS_Ignore counts as a "string" state too --
	// it's mid-DCS, just with a malformed header, and still needs to
	// swallow bytes up to the real ST instead of treating the first
	// ESC as the start of something new.
	if b == 0x1b && p.state != .OSC_String && p.state != .DCS_Passthrough && p.state != .DCS_Ignore {
		p.state = .Escape
		reset_params(p)
		return nil, false
	}

	switch p.state {
	case .Ground:
		return ground_advance(p, b)
	case .Escape:
		return escape_advance(p, b)
	case .Escape_Intermediate:
		return escape_intermediate_advance(p, b)
	case .CSI_Entry, .CSI_Param:
		return csi_param_advance(p, b)
	case .CSI_Intermediate:
		return csi_intermediate_advance(p, b)
	case .CSI_Ignore:
		return csi_ignore_advance(p, b)
	case .OSC_String:
		return osc_string_advance(p, b)
	case .DCS_Entry, .DCS_Param:
		return dcs_param_advance(p, b)
	case .DCS_Intermediate:
		return dcs_intermediate_advance(p, b)
	case .DCS_Passthrough:
		return dcs_passthrough_advance(p, b)
	case .DCS_Ignore:
		return dcs_ignore_advance(p, b)
	}
	return nil, false
}

@(private)
ground_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	if b < 0x20 || b == 0x7f {
		return Execute{code = b}, true
	}
	return Print{ch = b}, true
}

@(private)
escape_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	switch b {
	case '[':
		p.state = .CSI_Entry
		return nil, false
	case ']':
		p.state = .OSC_String
		p.osc_len = 0
		p.osc_ignoring = false
		p.esc_seen_in_string = false
		return nil, false
	case 'P':
		p.state = .DCS_Entry
		return nil, false
	case 'X', '^', '_':
		p.state = .OSC_String
		p.osc_len = 0
		p.osc_ignoring = true
		p.esc_seen_in_string = false
		return nil, false
	case 'O':
		// SS3 (single shift 3): terminals in application-cursor-keys mode
		// send Home/End/arrows as ESC O <letter> instead of CSI.
		// Treat 'O' like an intermediate so we wait for the final byte.
		push_intermediate(p, b)
		p.state = .Escape_Intermediate
		return nil, false
	}
	if b >= 0x20 && b <= 0x2f {
		push_intermediate(p, b)
		p.state = .Escape_Intermediate
		return nil, false
	}
	if b >= 0x30 && b <= 0x7e {
		p.state = .Ground
		return Esc_Dispatch{intermediates = p.intermediates, inter_count = p.inter_count, final = b}, true
	}
	return nil, false
}

@(private)
escape_intermediate_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	if b >= 0x20 && b <= 0x2f {
		push_intermediate(p, b)
		return nil, false
	}
	if b >= 0x30 && b <= 0x7e {
		p.state = .Ground
		return Esc_Dispatch{intermediates = p.intermediates, inter_count = p.inter_count, final = b}, true
	}
	return nil, false
}

@(private)
csi_param_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	if b >= '0' && b <= '9' {
		p.subparam_accum = p.subparam_accum * 10 + int(b - '0')
		p.any_param_byte = true
		p.state = .CSI_Param
		return nil, false
	}
	if b == ':' {
		// Sub-parameter separator (e.g. Kitty Keyboard Protocol's
		// unicode-key-code:shifted-key:base-layout-key). Stays within
		// the SAME top-level parameter -- does not advance param_count.
		push_subparam(p)
		p.any_param_byte = true
		p.state = .CSI_Param
		return nil, false
	}
	if b == ';' {
		// Top-level parameter separator. Closes the current parameter
		// (with however many sub-values it accumulated) and starts a
		// fresh one.
		close_param(p)
		p.any_param_byte = true
		p.state = .CSI_Param
		return nil, false
	}
	if b >= 0x3c && b <= 0x3f { // DEC private markers: ? < = >
		push_intermediate(p, b)
		p.state = .CSI_Param
		return nil, false
	}
	if b >= 0x20 && b <= 0x2f {
		push_intermediate(p, b)
		p.state = .CSI_Intermediate
		return nil, false
	}
	if b >= 0x40 && b <= 0x7e {
		finalize_params(p)
		action := CSI_Dispatch{
			params        = p.params,
			param_count   = p.param_count,
			intermediates = p.intermediates,
			inter_count   = p.inter_count,
			final         = b,
		}
		p.state = .Ground
		return action, true
	}
	p.state = .CSI_Ignore
	return nil, false
}

@(private)
csi_intermediate_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	if b >= 0x20 && b <= 0x2f {
		push_intermediate(p, b)
		return nil, false
	}
	if b >= 0x40 && b <= 0x7e {
		finalize_params(p)
		action := CSI_Dispatch{
			params        = p.params,
			param_count   = p.param_count,
			intermediates = p.intermediates,
			inter_count   = p.inter_count,
			final         = b,
		}
		p.state = .Ground
		return action, true
	}
	p.state = .CSI_Ignore
	return nil, false
}

@(private)
csi_ignore_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	if b >= 0x40 && b <= 0x7e {
		p.state = .Ground
	}
	return nil, false
}

@(private)
osc_string_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	if p.esc_seen_in_string {
		p.esc_seen_in_string = false
		p.state = .Ground
		if b == '\\' && !p.osc_ignoring {
			return OSC_Dispatch{data = p.osc_buf[:p.osc_len]}, true
		}
		return nil, false
	}
	if b == 0x1b {
		p.esc_seen_in_string = true
		return nil, false
	}
	if b == 0x07 { // BEL as an ST terminator
		p.state = .Ground
		if !p.osc_ignoring {
			return OSC_Dispatch{data = p.osc_buf[:p.osc_len]}, true
		}
		return nil, false
	}
	if !p.osc_ignoring && p.osc_len < Max_Osc_Len {
		p.osc_buf[p.osc_len] = b
		p.osc_len += 1
	}
	return nil, false
}

@(private)
dcs_param_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	// Note: unlike CSI, DCS headers do NOT get sub-parameter support.
	// ':' is not a recognized separator here -- it falls through to
	// the "malformed" branch below, same as before. Real-world DCS
	// headers never carry colon-separated sub-parameters.
	if b >= '0' && b <= '9' {
		p.subparam_accum = p.subparam_accum * 10 + int(b - '0')
		p.any_param_byte = true
		p.state = .DCS_Param
		return nil, false
	}
	if b == ';' {
		close_param(p)
		p.any_param_byte = true
		p.state = .DCS_Param
		return nil, false
	}
	if b >= 0x20 && b <= 0x2f {
		push_intermediate(p, b)
		p.state = .DCS_Intermediate
		return nil, false
	}
	if b >= 0x40 && b <= 0x7e {
		finalize_params(p)
		action := DCS_Hook{
			params        = p.params,
			param_count   = p.param_count,
			intermediates = p.intermediates,
			inter_count   = p.inter_count,
			final         = b,
		}
		p.state = .DCS_Passthrough
		p.esc_seen_in_string = false
		return action, true
	}
	p.state = .DCS_Ignore
	p.esc_seen_in_string = false
	return nil, false
}

@(private)
dcs_intermediate_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	if b >= 0x20 && b <= 0x2f {
		push_intermediate(p, b)
		return nil, false
	}
	if b >= 0x40 && b <= 0x7e {
		finalize_params(p)
		action := DCS_Hook{
			params        = p.params,
			param_count   = p.param_count,
			intermediates = p.intermediates,
			inter_count   = p.inter_count,
			final         = b,
		}
		p.state = .DCS_Passthrough
		p.esc_seen_in_string = false
		return action, true
	}
	p.state = .DCS_Ignore
	p.esc_seen_in_string = false
	return nil, false
}

@(private)
dcs_ignore_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	if p.esc_seen_in_string {
		p.esc_seen_in_string = false
		if b == '\\' {
			p.state = .Ground
		} else if b == 0x1b {
			// ESC ESC \ -- the first ESC wasn't actually followed by
			// the terminator, but this one might be; keep waiting.
			p.esc_seen_in_string = true
		}
		return nil, false
	}
	if b == 0x1b {
		p.esc_seen_in_string = true
	}
	return nil, false
}

@(private)
dcs_passthrough_advance :: proc(p: ^Parser, b: u8) -> (Action, bool) {
	if p.esc_seen_in_string {
		p.esc_seen_in_string = false
		p.state = .Ground
		if b == '\\' {
			return DCS_Unhook{}, true
		}
		return nil, false
	}
	if b == 0x1b {
		p.esc_seen_in_string = true
		return nil, false
	}
	return DCS_Put{byte = b}, true
}
