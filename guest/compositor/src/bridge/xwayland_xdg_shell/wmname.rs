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

/// Implementation of https://git.suckless.org/wmname/file/wmname.c.html to
/// avoid depending on external packages, and the X resources that give X11 programs the session's X11 scale.
use std::os::unix::net::SocketAddr;
use std::os::unix::net::UnixStream;

use x11rb::connection::Connection;
use x11rb::protocol::xproto::AtomEnum;
use x11rb::protocol::xproto::PropMode;
use x11rb::rust_connection::DefaultStream;
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt;

use crate::constants::x11_scale;
use crate::prelude::*;

x11rb::atom_manager! {
    pub Atoms: AtomsCookie {
        _NET_SUPPORTING_WM_CHECK,
        _NET_WM_NAME,
        UTF8_STRING,
    }
}

pub fn set_up_root(address: &SocketAddr, name: &str) -> Result<RustConnection> {
    let stream = DefaultStream::from_unix_stream(UnixStream::connect_addr(address).location(loc!())?)
        .location(loc!())?
        .0;
    let screen_num = 0;
    let conn = RustConnection::connect_to_stream(stream, screen_num).location(loc!())?;
    let atoms = Atoms::new(&conn).location(loc!())?.reply().location(loc!())?;
    let screen = &conn.setup().roots[screen_num];
    let root = screen.root;

    conn.change_property32(
        PropMode::REPLACE,
        root,
        atoms._NET_SUPPORTING_WM_CHECK,
        AtomEnum::WINDOW,
        &[root],
    )
    .location(loc!())?;

    conn.change_property8(
        PropMode::REPLACE,
        root,
        atoms._NET_WM_NAME,
        atoms.UTF8_STRING,
        name.as_bytes(),
    )?;

    // xterm's own default is a bitmap font, which ignores Xft.dpi.
    let resources = format!(
        "Xft.dpi:\t{}\nXcursor.size:\t{}\nXTerm*faceName:\tMonospace\n",
        96 * x11_scale(),
        24 * x11_scale()
    );
    conn.change_property8(
        PropMode::REPLACE,
        root,
        AtomEnum::RESOURCE_MANAGER,
        AtomEnum::STRING,
        resources.as_bytes(),
    )?;

    conn.sync().location(loc!())?;
    Ok(conn)
}
