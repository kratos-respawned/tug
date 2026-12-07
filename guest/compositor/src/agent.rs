//! The guest agent's end: it hands over host connections and stop requests, and hears the session's state.
//! One packet per message on a sequenced-packet socket, a host connection's descriptor riding along.

use std::io::IoSliceMut;
use std::mem::MaybeUninit;
use std::os::fd::AsFd;
use std::os::fd::OwnedFd;

use rustix::net::RecvAncillaryBuffer;
use rustix::net::RecvAncillaryMessage;
use rustix::net::RecvFlags;
use rustix::net::SendFlags;

pub struct Agent {
    socket: OwnedFd,
}

pub enum Message {
    /// A host connected; the text is its `hello` payload.
    Host(String, OwnedFd),
    /// The app's name for the Mac, once the agent has found it.
    Name(String),
    Stop(String),
}

impl Agent {
    pub fn new(socket: OwnedFd) -> Self {
        Self { socket }
    }

    pub fn socket(&self) -> &OwnedFd {
        &self.socket
    }

    pub fn send(&self, text: &str) {
        let _ = rustix::net::send(&self.socket, text.as_bytes(), SendFlags::NOSIGNAL);
    }

    /// The next message, `Ok(None)` when nothing is waiting, `Err` once the agent is gone.
    pub fn receive(&self) -> Result<Option<Message>, ()> {
        let mut bytes = vec![0u8; 64 << 10];
        let mut space = [MaybeUninit::uninit(); rustix::cmsg_space!(ScmRights(1))];
        let mut ancillary = RecvAncillaryBuffer::new(&mut space);
        let received = rustix::net::recvmsg(
            self.socket.as_fd(),
            &mut [IoSliceMut::new(&mut bytes)],
            &mut ancillary,
            RecvFlags::DONTWAIT | RecvFlags::CMSG_CLOEXEC,
        );
        let received = match received {
            Ok(received) if received.bytes == 0 => return Err(()),
            Ok(received) => received,
            Err(rustix::io::Errno::AGAIN) => return Ok(None),
            Err(rustix::io::Errno::INTR) => return Ok(None),
            Err(_) => return Err(()),
        };
        let mut fd = None;
        for message in ancillary.drain() {
            if let RecvAncillaryMessage::ScmRights(mut fds) = message {
                fd = fds.next();
            }
        }
        let text = String::from_utf8_lossy(&bytes[..received.bytes]).into_owned();
        let (word, rest) = text.split_once(' ').unwrap_or((&text, ""));
        Ok(match (word, fd) {
            ("host", Some(fd)) => Some(Message::Host(rest.to_string(), fd)),
            ("name", _) if !rest.is_empty() => Some(Message::Name(rest.into())),
            ("stop", _) => Some(Message::Stop(if rest.is_empty() {
                "stopped".into()
            } else {
                rest.into()
            })),
            _ => None,
        })
    }
}
