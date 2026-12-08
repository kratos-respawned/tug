//! Files and text dragged in from the Mac: a drag the compositor starts itself, steered by the host's pointer.

use std::collections::BTreeMap;
use std::os::fd::OwnedFd;

use smithay::backend::input::ButtonState;
use smithay::input::Seat;
use smithay::input::pointer::ButtonEvent;
use smithay::input::pointer::GrabStartData;
use smithay::reexports::wayland_server::protocol::wl_data_device_manager::DndAction;
use smithay::utils::SERIAL_COUNTER;
use smithay::wayland::selection::data_device::ServerDndGrabHandler;
use smithay::wayland::selection::data_device::SourceMetadata;
use smithay::wayland::selection::data_device::start_dnd;

use crate::session::Session;
use crate::wire;

const BTN_LEFT: u32 = 272;

/// A drag from the Mac: what it carries, and what the window under it said about it.
#[derive(Default)]
pub struct Drag {
    data: BTreeMap<String, String>,
    mime_accepted: bool,
    action_chosen: bool,
    told_host: Option<bool>,
}

impl Session {
    pub fn drag_enter(&mut self, id: u32, enter: wire::DragEnter) {
        let metadata = SourceMetadata {
            mime_types: enter.data.keys().cloned().collect(),
            dnd_action: DndAction::Copy,
        };
        self.drag = Drag {
            data: enter.data,
            ..Default::default()
        };
        let pointer = self.seat.get_pointer().unwrap();
        let start = GrabStartData {
            focus: None,
            button: BTN_LEFT,
            location: pointer.current_location(),
        };
        let (dh, seat) = (self.dh.clone(), self.seat.clone());
        start_dnd(
            &dh,
            &seat,
            self,
            SERIAL_COUNTER.next_serial(),
            Some(start),
            None,
            metadata,
        );
        self.pointer_motion(id, wire::Motion { x: enter.x, y: enter.y });
    }

    /// The drag left every window: the window under it last is left, and the drag ends with nothing dropped.
    pub fn drag_leave(&mut self) {
        self.pointer_leave();
        self.release_drag();
    }

    pub fn drop_dragged(&mut self) {
        self.release_drag();
    }

    fn release_drag(&mut self) {
        let pointer = self.seat.get_pointer().unwrap();
        let event = ButtonEvent {
            serial: SERIAL_COUNTER.next_serial(),
            time: self.time(),
            button: BTN_LEFT,
            state: ButtonState::Released,
        };
        pointer.button(self, &event);
        pointer.frame(self);
    }

    fn tell_host_drag(&mut self) {
        let accepted = self.drag.mime_accepted && self.drag.action_chosen;
        if self.drag.told_host == Some(accepted) {
            return;
        }
        self.drag.told_host = Some(accepted);
        if let Some(host) = &mut self.host {
            wire::json(host.out(), wire::kind::DRAG_STATUS, 0, &wire::DragStatus { accepted });
            host.flush();
        }
    }
}

impl ServerDndGrabHandler for Session {
    fn accept(&mut self, mime: Option<String>, _seat: Seat<Self>) {
        self.drag.mime_accepted = mime.is_some();
        self.tell_host_drag();
    }

    fn action(&mut self, action: DndAction, _seat: Seat<Self>) {
        self.drag.action_chosen = !action.is_empty();
        self.tell_host_drag();
    }

    fn send(&mut self, mime: String, fd: OwnedFd, _seat: Seat<Self>) {
        let Some(text) = self.drag.data.get(&mime).cloned() else {
            return;
        };
        std::thread::spawn(move || {
            let mut file = std::fs::File::from(fd);
            let _ = std::io::Write::write_all(&mut file, text.as_bytes());
        });
    }
}
