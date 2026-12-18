//! The host's pointer and keyboard, fed into the seat as if they came from local devices.
//!
//! Started from wprs's `src/server/client_handlers.rs` (Copyright 2024 Google LLC, Apache-2.0); see NOTICE.

use std::time::Duration;
use std::time::Instant;

use smithay::backend::input::Axis;
use smithay::backend::input::AxisSource;
use smithay::backend::input::ButtonState;
use smithay::backend::input::KeyState;
use smithay::desktop::WindowSurfaceType;
use smithay::desktop::utils::bbox_from_surface_tree;
use smithay::desktop::utils::under_from_surface_tree;
use smithay::input::keyboard::FilterResult;
use smithay::input::pointer::AxisFrame;
use smithay::input::pointer::ButtonEvent;
use smithay::input::pointer::MotionEvent;
use smithay::input::touch;
use smithay::reexports::calloop::timer::TimeoutAction;
use smithay::reexports::calloop::timer::Timer;
use smithay::reexports::wayland_server::Resource;
use smithay::reexports::wayland_server::protocol::wl_surface::WlSurface;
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
/// Half the gap between the two fingers a pinch starts with, in points.
const PINCH_HALF_GAP: f64 = 80.0;
/// A scroll finger still this long is lifted, for devices that send precise scrolls without an end.
const STILL_FINGER: Duration = Duration::from_millis(250);

/// Fingers on an Android window, from a two-finger scroll or a pinch, in points from the window's top left.
pub struct Touches {
    window: u32,
    start: Point<f64, Logical>,
    fingers: Vec<Point<f64, Logical>>,
    moved_at: Instant,
}

impl Session {
    pub fn pointer_motion(&mut self, id: u32, motion: wire::Motion) {
        let Some(window) = self.windows.get(&id) else { return };
        let root = window.surface().clone();
        let (origin, _) = self.origin(id);
        let location = origin.to_f64() + Point::<f64, Logical>::from((motion.x, motion.y));
        // Android hit-tests by position and every app covers the display, so hover over a window behind would reach
        // Android's top app: the pointer leaves Android until a click or scroll raises this window's app.
        let behind = self.is_android(id) && !self.has_keyboard_focus(id);
        let focus = under_from_surface_tree(&root, location, origin, WindowSurfaceType::ALL)
            .filter(|_| !behind)
            .map(|(surface, at)| (surface, at.to_f64()));
        self.pointer_window = id;
        self.pointer_at = (motion.x, motion.y).into();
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
        if button.pressed && self.raise_android_app() {
            let at = self.pointer_at;
            self.pointer_motion(self.pointer_window, wire::Motion { x: at.x, y: at.y });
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
    fn raise_android_app(&mut self) -> bool {
        let id = self.pointer_window;
        if !self.is_android(id) {
            return false;
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        keyboard.set_focus(self, None, SERIAL_COUNTER.next_serial());
        self.focus(id, true);
        true
    }

    fn is_android(&self, id: u32) -> bool {
        let Some(Role::Toplevel(toplevel)) = self.windows.get(&id).map(|window| &window.role) else { return false };
        compositor::with_states(toplevel.wl_surface(), |states| {
            let role = states.data_map.get::<XdgToplevelSurfaceData>().unwrap().lock().unwrap();
            role.app_id.as_ref().is_some_and(|app_id| app_id.starts_with("waydroid."))
        })
    }

    fn has_keyboard_focus(&self, id: u32) -> bool {
        let focus = self.seat.get_keyboard().unwrap().current_focus();
        focus.is_some_and(|focus| self.windows.get(&id).is_some_and(|window| window.surface() == &focus))
    }

    fn wants_touches(&self) -> bool {
        self.seat.get_touch().is_some() && self.is_android(self.pointer_window)
    }

    /// A two-finger scroll is one finger dragged on Android, so lists scroll as on a phone. Android flings from the
    /// finger's speed when it lifts, so the Mac's momentum only marks the lift.
    fn scroll_by_touch(&mut self, axis: wire::Axis) {
        if axis.stop || axis.momentum {
            self.lift();
            return;
        }
        if self.touches.is_none() {
            self.put_down(vec![self.pointer_at]);
            let _ = self.handle.insert_source(Timer::from_duration(STILL_FINGER), |_, _, session| {
                match &session.touches {
                    Some(touches) if touches.moved_at.elapsed() < STILL_FINGER => TimeoutAction::ToDuration(STILL_FINGER),
                    _ => {
                        session.lift();
                        TimeoutAction::Drop
                    },
                }
            });
        }
        let Some(touches) = &mut self.touches else { return };
        let moved = touches.fingers[0] + Point::from((-axis.dx, -axis.dy));
        let (window, start) = (touches.window, touches.start);
        if self.inside(window, moved) {
            self.move_fingers(vec![moved]);
        } else {
            // A long scroll would take the finger off the window: lift it and carry on from where it started.
            self.lift();
            self.put_down(vec![start]);
        }
    }

    /// Two fingers spread or pinched around the pointer, for Android's zoom in maps, web pages and photos.
    pub fn pinch(&mut self, pinch: wire::Pinch) {
        if !self.wants_touches() {
            return;
        }
        if pinch.end {
            self.lift();
            return;
        }
        if self.touches.is_none() {
            let at = self.pointer_at;
            self.put_down(vec![at - Point::from((PINCH_HALF_GAP, 0.0)), at + Point::from((PINCH_HALF_GAP, 0.0))]);
        }
        let Some(touches) = &self.touches else { return };
        let [left, right] = touches.fingers[..] else { return };
        let centre = (left + right).downscale(2.0);
        let half_gap = ((right.x - left.x) / 2.0 * (1.0 + pinch.magnification)).max(5.0);
        self.move_fingers(vec![centre - Point::from((half_gap, 0.0)), centre + Point::from((half_gap, 0.0))]);
    }

    fn inside(&self, id: u32, point: Point<f64, Logical>) -> bool {
        let Some(window) = self.windows.get(&id) else { return false };
        let size = bbox_from_surface_tree(window.surface(), (0, 0)).size;
        point.x >= 0.0 && point.y >= 0.0 && point.x < f64::from(size.w) && point.y < f64::from(size.h)
    }

    fn put_down(&mut self, fingers: Vec<Point<f64, Logical>>) {
        self.raise_android_app();
        let window = self.pointer_window;
        let Some(downs) = fingers.iter().map(|&finger| self.under_finger(window, finger)).collect::<Option<Vec<_>>>() else {
            return;
        };
        let touch = self.seat.get_touch().unwrap();
        for (slot, (focus, location)) in downs.into_iter().enumerate() {
            let event = touch::DownEvent {
                slot: Some(slot as u32).into(),
                location,
                serial: SERIAL_COUNTER.next_serial(),
                time: self.time(),
            };
            touch.down(self, Some(focus), &event);
        }
        touch.frame(self);
        self.touches = Some(Touches { window, start: fingers[0], fingers, moved_at: Instant::now() });
    }

    fn move_fingers(&mut self, fingers: Vec<Point<f64, Logical>>) {
        let Some(window) = self.touches.as_ref().map(|touches| touches.window) else { return };
        let touch = self.seat.get_touch().unwrap();
        for (slot, &finger) in fingers.iter().enumerate() {
            let Some((focus, location)) = self.under_finger(window, finger) else { continue };
            let event = touch::MotionEvent { slot: Some(slot as u32).into(), location, time: self.time() };
            touch.motion(self, Some(focus), &event);
        }
        touch.frame(self);
        if let Some(touches) = &mut self.touches {
            touches.fingers = fingers;
            touches.moved_at = Instant::now();
        }
    }

    fn lift(&mut self) {
        let Some(touches) = self.touches.take() else { return };
        let touch = self.seat.get_touch().unwrap();
        for slot in 0..touches.fingers.len() {
            let event = touch::UpEvent {
                slot: Some(slot as u32).into(),
                serial: SERIAL_COUNTER.next_serial(),
                time: self.time(),
            };
            touch.up(self, &event);
        }
        touch.frame(self);
    }

    /// The surface under a finger with its origin, and the finger, in the session's space.
    fn under_finger(
        &self,
        id: u32,
        finger: Point<f64, Logical>,
    ) -> Option<((WlSurface, Point<f64, Logical>), Point<f64, Logical>)> {
        let root = self.windows.get(&id)?.surface().clone();
        let (origin, _) = self.origin(id);
        let location = origin.to_f64() + finger;
        let (surface, at) = under_from_surface_tree(&root, location, origin, WindowSurfaceType::ALL)?;
        Some(((surface, at.to_f64()), location))
    }

    pub fn pointer_axis(&mut self, axis: wire::Axis) {
        if axis.source != "wheel" && (self.touches.is_some() || self.wants_touches()) {
            return self.scroll_by_touch(axis);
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
        // The host sends keys only to its key window, so a key after a lost focus means the window has it again. An
        // Android app raised by a scroll in a window behind gives the keys back to the key window's app.
        if keyboard.current_focus().is_none() || (self.is_android(id) && !self.has_keyboard_focus(id)) {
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
