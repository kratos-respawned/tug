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
use smithay::reexports::calloop::timer::TimeoutAction;
use smithay::reexports::calloop::timer::Timer;
use smithay::reexports::wayland_server::Resource;
use smithay::utils::Logical;
use smithay::utils::Point;
use smithay::utils::SERIAL_COUNTER;
use smithay::wayland::selection::data_device::set_data_device_focus;

use crate::session::Session;
use crate::windows::Role;
use crate::wire;

/// Android took 41 ms from Waydroid raising an app to routing input to it (bench/android-phase2.md).
const RAISE_DELAY: std::time::Duration = std::time::Duration::from_millis(100);
const KEY_LEFTSHIFT: u32 = 42;
const KEY_LEFTCTRL: u32 = 29;
const KEY_LEFTALT: u32 = 56;
const KEY_LEFTMETA: u32 = 125;
const KEY_CAPSLOCK: u32 = 58;
/// evdev codes are X11 key codes minus 8; xkb counts in X11 codes.
const XKB_OFFSET: u32 = 8;

pub enum HeldPointer {
    Motion(u32, wire::Motion),
    Button(wire::Button),
    Axis(wire::Axis),
}

impl Session {
    pub fn pointer_motion(&mut self, id: u32, motion: wire::Motion) {
        if let Some(held) = &mut self.held_pointer {
            held.push(HeldPointer::Motion(id, motion));
            return;
        }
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
        if let Some(held) = &mut self.held_pointer {
            held.push(HeldPointer::Button(button));
            return;
        }
        if button.pressed && self.focus_clicked_toplevel() {
            self.held_pointer = Some(vec![HeldPointer::Button(button)]);
            self.handle
                .insert_source(Timer::from_duration(RAISE_DELAY), |_, _, session| {
                    session.replay_held_pointer();
                    TimeoutAction::Drop
                })
                .ok();
            return;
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

    /// Waydroid stacks every Android app over the whole display and raises one only when its window gets keyboard
    /// focus, which the host reports once the Mac app is active, so a click focuses first or lands in the top app.
    fn focus_clicked_toplevel(&mut self) -> bool {
        let id = self.pointer_window;
        let Some(Role::Toplevel(toplevel)) = self.windows.get(&id).map(|window| &window.role) else { return false };
        let keyboard = self.seat.get_keyboard().unwrap();
        if keyboard.current_focus().as_ref() == Some(toplevel.wl_surface()) {
            return false;
        }
        self.focus(id, true);
        true
    }

    fn replay_held_pointer(&mut self) {
        for event in self.held_pointer.take().unwrap_or_default() {
            match event {
                HeldPointer::Motion(id, motion) => self.pointer_motion(id, motion),
                HeldPointer::Button(button) => self.pointer_button(button),
                HeldPointer::Axis(axis) => self.pointer_axis(axis),
            }
        }
        self.dh.flush_clients().ok();
    }

    pub fn pointer_axis(&mut self, axis: wire::Axis) {
        if let Some(held) = &mut self.held_pointer {
            held.push(HeldPointer::Axis(axis));
            return;
        }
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
