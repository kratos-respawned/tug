//! The host's connection: the vsock stream the agent hands over, framed as `wire` messages.

use std::io;
use std::io::Read;
use std::io::Write;
use std::os::fd::OwnedFd;
use std::os::unix::net::UnixStream;
use std::time::Instant;

use smithay::reexports::calloop::RegistrationToken;

use crate::wire;
use crate::wire::Incoming;
use crate::wire::ProtocolError;

/// Frames wait while this much is still unsent, so a slow link gets fewer, larger updates instead of a queue.
pub const BACKLOG_LIMIT: usize = 4 << 20;

pub struct Host {
    /// Tells this connection's event source apart from the next host's.
    pub serial: u64,
    pub token: Option<RegistrationToken>,
    /// When it was sent `bye`.
    pub left_at: Option<Instant>,
    stream: UnixStream,
    received: Vec<u8>,
    unsent: Vec<u8>,
    sent: usize,
    pub closed: bool,
}

impl Host {
    pub fn new(fd: OwnedFd, serial: u64) -> io::Result<Self> {
        let stream = UnixStream::from(fd);
        stream.set_nonblocking(true)?;
        Ok(Self {
            serial,
            token: None,
            left_at: None,
            stream,
            received: Vec::new(),
            unsent: Vec::new(),
            sent: 0,
            closed: false,
        })
    }

    pub fn stream(&self) -> &UnixStream {
        &self.stream
    }

    pub fn out(&mut self) -> &mut Vec<u8> {
        &mut self.unsent
    }

    pub fn backlog(&self) -> usize {
        self.unsent.len() - self.sent
    }

    /// Everything that has arrived, as whole messages. `closed` is set once the host hung up.
    pub fn receive(&mut self) -> Result<Vec<Incoming>, ProtocolError> {
        let mut chunk = [0u8; 64 << 10];
        loop {
            match self.stream.read(&mut chunk) {
                Ok(0) => {
                    self.closed = true;
                    break;
                },
                Ok(count) => self.received.extend_from_slice(&chunk[..count]),
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => break,
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(_) => {
                    self.closed = true;
                    break;
                },
            }
        }
        let mut messages = Vec::new();
        let mut start = 0;
        while let Some((length, kind, surface)) = wire::header(&self.received[start..])? {
            let end = start + wire::HEADER + length;
            if self.received.len() < end {
                break;
            }
            if let Some(message) = wire::decode(kind, surface, &self.received[start + wire::HEADER..end])? {
                messages.push(message);
            }
            start = end;
        }
        self.received.drain(..start);
        Ok(messages)
    }

    /// Writes what the socket takes now; the rest waits for the next writable moment.
    pub fn flush(&mut self) {
        while self.sent < self.unsent.len() {
            match self.stream.write(&self.unsent[self.sent..]) {
                Ok(count) => self.sent += count,
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => break,
                Err(_) => {
                    self.closed = true;
                    break;
                },
            }
        }
        if self.sent == self.unsent.len() {
            self.unsent.clear();
            self.sent = 0;
        } else if self.sent > BACKLOG_LIMIT {
            self.unsent.drain(..self.sent);
            self.sent = 0;
        }
    }
}
