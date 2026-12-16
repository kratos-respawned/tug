//! The host's pointer and keyboard, fed into the seat as if they came from local devices.
//!
//! Started from wprs's `src/server/client_handlers.rs` (Copyright 2024 Google LLC, Apache-2.0); see NOTICE.

use smithay::backend::input::Axis;
use smithay::backend::input::AxisSource;
use smithay::backend::input::ButtonState;
use smithay::backend::input::KeyState;
use smithay::desktop::WindowSurfaceType;
use smithay::desktop::utils::under_from_surface_tree;
use smithay::input::keyboard::FilterResult;
use smithay::input::pointer::AxisFrame;
use smithay::input::pointer::ButtonEvent;
use smithay::input::pointer::MotionEvent;
use smithay::reexports::wayland_server::Resource;
use smithay::utils::Logical;
use smithay::utils::Point;
use smithay::utils::SERIAL_COUNTER;
use smithay::wayland::compositor;
use smithay::wayland::selection::data_device::set_data_device_focus;
use smithay::wayland::shell::xdg::XdgToplevelSurfaceData;

use crate::session::Session;
use crate::windows::Role;
use crate::wire;

const KEY_LEFTSHIFT: u32 = 42;
const KEY_LEFTCTRL: u32 = 29;
const KEY_LEFTALT: u32 = 56;
const KEY_LEFTMETA: u32 = 125;
const KEY_CAPSLOCK: u32 = 58;
/// evdev codes are X11 key codes minus 8; xkb counts in X11 codes.
const XKB_OFFSET: u32 = 8;

impl Session {
    pub fn pointer_motion(&mut self, id: u32, motion: wire::Motion) {
        let Some(window) = self.windows.get(&id) else { return };
        let root = window.surface().clone();
        let (origin, _) = self.origin(id);
        let location = origin.to_f64() + Point::<f64, Logical>::from((motion.x, motion.y));
        let focus = under_from_surface_tree(&root, location, origin, WindowSurfaceType::ALL)
            .map(|(surface, at)| (surface, at.to_f64()));
        self.pointer_window = id;
        let pointer = self.seat.get_pointer().unwrap();
        let entering = focus.as_ref().map(|(surface, _)| surface) != pointer.current_focus().as_ref();
        let event = MotionEvent {
            location,
            serial: SERIAL_COUNTER.next_serial(),
            time: self.time(),
        };
        pointer.motion(self, focus.clone(), &event);
        // Waydroid moves Android's pointer on motion only, not on enter, so a click right after entering landed at 0,0.
        if entering && focus.is_some() {
            pointer.motion(self, focus, &event);
        }
        pointer.frame(self);
    }

    pub fn pointer_leave(&mut self) {
        let pointer = self.seat.get_pointer().unwrap();
        let location = pointer.current_location();
        let event = MotionEvent {
            location,
            serial: SERIAL_COUNTER.next_serial(),
            time: self.time(),
        };
        pointer.motion(self, None, &event);
        pointer.frame(self);
    }

    pub fn pointer_button(&mut self, button: wire::Button) {
        if button.pressed {
            self.raise_android_app();
        }
        let pointer = self.seat.get_pointer().unwrap();
        let state = if button.pressed {
            ButtonState::Pressed
        } else {
            ButtonState::Released
        };
        let event = ButtonEvent {
            serial: SERIAL_COUNTER.next_serial(),
            time: self.time(),
            button: button.button,
            state,
        };
        pointer.button(self, &event);
        pointer.frame(self);
    }

    /// Every Android app covers the whole display and Android gives a click to its top one, which may not be this
    /// window's app: Android also raises apps by itself. Focus given again makes Waydroid raise this window's app,
    /// and the patched services.jar returns from that only once Android's input follows, so the click lands here.
    fn raise_android_app(&mut self) {
        let id = self.pointer_window;
        let Some(Role::Toplevel(toplevel)) = self.windows.get(&id).map(|window| &window.role) else { return };
        let app_id = compositor::with_states(toplevel.wl_surface(), |states| {
            let role = states.data_map.get::<XdgToplevelSurfaceData>().unwrap().lock().unwrap();
            role.app_id.clone()
        });
        if !app_id.is_some_and(|app_id| app_id.starts_with("waydroid.")) {
            return;
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        keyboard.set_focus(self, None, SERIAL_COUNTER.next_serial());
        self.focus(id, true);
    }

    pub fn pointer_axis(&mut self, axis: wire::Axis) {
        let source = match (axis.source.as_str(), axis.momentum) {
            ("wheel", _) => AxisSource::Wheel,
            (_, true) => AxisSource::Continuous,
            _ => AxisSource::Finger,
        };
        let mut frame = AxisFrame::new(self.time()).source(source);
        if axis.dx != 0.0 {
            frame = frame.value(Axis::Horizontal, axis.dx);
        }
        if axis.dy != 0.0 {
            frame = frame.value(Axis::Vertical, axis.dy);
        }
        if axis.steps_x != 0 {
            frame = frame.v120(Axis::Horizontal, axis.steps_x);
        }
        if axis.steps_y != 0 {
            frame = frame.v120(Axis::Vertical, axis.steps_y);
        }
        if axis.stop {
            frame = frame.stop(Axis::Horizontal).stop(Axis::Vertical);
        }
        let pointer = self.seat.get_pointer().unwrap();
        pointer.axis(self, frame);
        pointer.frame(self);
    }

    pub fn key(&mut self, id: u32, code: u32, pressed: bool) {
        let keyboard = self.seat.get_keyboard().unwrap();
        // The host sends keys only to its key window, so a key after a lost focus means the window has it again.
        if keyboard.current_focus().is_none() {
            self.focus(id, true);
        }
        self.press(code, pressed);
    }

    pub fn press(&mut self, code: u32, pressed: bool) {
        let keyboard = self.seat.get_keyboard().unwrap();
        let state = if pressed { KeyState::Pressed } else { KeyState::Released };
        let time = self.time();
        keyboard.input::<(), _>(
            self,
            (code + XKB_OFFSET).into(),
            state,
            SERIAL_COUNTER.next_serial(),
            time,
            |_, _, _| FilterResult::Forward,
        );
    }

    /// Brings xkb's modifiers to what the host says is held, pressing or releasing the left keys.
    pub fn modifiers(&mut self, wanted: wire::Modifiers) {
        let held = self.seat.get_keyboard().unwrap().modifier_state();
        for (want, have, key) in [
            (wanted.shift, held.shift, KEY_LEFTSHIFT),
            (wanted.control, held.ctrl, KEY_LEFTCTRL),
            (wanted.alt, held.alt, KEY_LEFTALT),
            (wanted.logo, held.logo, KEY_LEFTMETA),
        ] {
            if want != have {
                self.press(key, want);
            }
        }
        if wanted.caps_lock != held.caps_lock {
            self.press(KEY_CAPSLOCK, true);
            self.press(KEY_CAPSLOCK, false);
        }
    }

    pub fn focus(&mut self, id: u32, focused: bool) {
        let keyboard = self.seat.get_keyboard().unwrap();
        let surface = match self.windows.get(&id).map(|window| &window.role) {
            Some(Role::Toplevel(toplevel)) if focused => Some(toplevel.wl_surface().clone()),
            _ => None,
        };
        if !focused
            && keyboard
                .current_focus()
                .is_some_and(|current| self.windows.get(&id).is_none_or(|window| window.surface() != &current))
        {
            return;
        }
        let client = surface
            .as_ref()
            .and_then(|surface| self.dh.get_client(surface.id()).ok());
        keyboard.set_focus(self, surface, SERIAL_COUNTER.next_serial());
        set_data_device_focus(&self.dh, &self.seat, client);
    }
}
