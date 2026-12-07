// Copyright 2024 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

//! xwayland-xdg-shell: runs Xwayland for one app session and turns its X11 windows into xdg-shell windows of the
//! session's compositor. The compositor starts it when the first X11 program connects, with the display number
//! as the argument, the X11 socket as descriptor 3 and its own Wayland connection in `WAYLAND_SOCKET`.
//!
//! Changed for Tug: no configuration file or options, Xwayland on the session's socket, and the bridge exits
//! when Xwayland does.

// wprs's style: compile-time assertions bound to `_`, and wide constructors.
#![allow(clippy::let_unit_value, clippy::too_many_arguments)]

mod buffer_pointer;
mod client_utils;
mod compositor_utils;
mod constants;
mod error_utils;
mod fallible_entry;
mod prelude;
mod serialization;
mod utils;
mod xwayland_xdg_shell;

use std::os::fd::FromRawFd;
use std::os::fd::OwnedFd;
use std::os::unix::net::UnixStream;

use smithay::reexports::calloop::EventLoop;
use smithay::reexports::calloop::Interest;
use smithay::reexports::calloop::Mode;
use smithay::reexports::calloop::PostAction;
use smithay::reexports::calloop::generic::Generic;
use smithay::reexports::wayland_server::Display;
use smithay_client_toolkit::reexports::calloop_wayland_source::WaylandSource;
use smithay_client_toolkit::reexports::client::Connection;
use smithay_client_toolkit::reexports::client::globals::registry_queue_init;

use crate::prelude::*;
use crate::xwayland_xdg_shell::WprsState;
use crate::xwayland_xdg_shell::compositor::XwaylandOptions;

/// The compositor passes the X11 socket as this descriptor.
const X11_FD: i32 = 3;

fn main() -> Result<()> {
    let display_number: u32 = std::env::args()
        .nth(1)
        .and_then(|number| number.parse().ok())
        .ok_or_else(|| anyhow!("usage: xwayland-xdg-shell <display number>, with the X11 socket as descriptor 3"))?;
    tracing_subscriber::fmt()
        .with_max_level(tracing::Level::WARN)
        .with_writer(std::io::stderr)
        .init();
    // The compositor dup'ed the session's X11 socket to this descriptor before exec, for this process alone.
    let listener = UnixStream::from(unsafe { OwnedFd::from_raw_fd(X11_FD) });

    let mut event_loop = EventLoop::try_new().location(loc!())?;
    let mut display: Display<WprsState> = Display::new().location(loc!())?;

    let conn = Connection::connect_to_env().location(loc!())?;
    let (globals, event_queue) = registry_queue_init(&conn).location(loc!())?;

    let options = XwaylandOptions {
        display: display_number,
        listener,
    };
    let mut state = WprsState::new(
        display.handle(),
        &globals,
        event_queue.handle(),
        conn.clone(),
        event_loop.handle(),
        options,
    )
    .location(loc!())?;

    let display_fd = display.backend().poll_fd().try_clone_to_owned().location(loc!())?;
    event_loop
        .handle()
        .insert_source(
            Generic::new(display_fd, Interest::READ, Mode::Level),
            move |_, _, state| {
                display.dispatch_clients(state).unwrap();
                Ok(PostAction::Continue)
            },
        )
        .location(loc!())?;

    let seat = &mut state.compositor_state.seat;
    seat.add_keyboard(Default::default(), 200, 200).location(loc!())?;
    seat.add_pointer();

    WaylandSource::new(conn, event_queue)
        .insert(event_loop.handle())
        .location(loc!())?;

    let signal = event_loop.get_signal();
    event_loop
        .run(None, &mut state, move |state| {
            state.dh.flush_clients().unwrap();
            let xwayland = state.compositor_state.xwayland_client.id();
            if state.dh.backend_handle().get_client_data(xwayland).is_err() {
                signal.stop();
            }
        })
        .context(loc!(), "Error starting event loop.")?;
    Ok(())
}
