//! The host's connection: the vsock stream the agent hands over, framed as `wire` messages. When the frames share
//! is mounted and the host maps it too, each window's pixels go into a canvas file there instead, and frames carry
//! only their damage.

use std::fs;
use std::fs::OpenOptions;
use std::io;
use std::io::Read;
use std::io::Write;
use std::os::fd::AsRawFd;
use std::os::fd::OwnedFd;
use std::os::unix::fs::OpenOptionsExt;
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::path::PathBuf;
use std::ptr::NonNull;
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
    /// The app id whose windows this host shows, or none for every window no other host claimed.
    pub claim: Option<String>,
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
    pub fn new(fd: OwnedFd, serial: u64, claim: Option<String>) -> io::Result<Self> {
        let stream = UnixStream::from(fd);
        stream.set_nonblocking(true)?;
        Ok(Self {
            serial,
            claim,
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

/// Where tugd's frames share is mounted, with DAX, so a file there is the Mac's memory as well.
pub const FRAMES: &str = "/run/tug/frames";

/// The folder for canvas files, when the host offered to map them and the share is there; otherwise frames carry
/// their pixels.
pub fn frames_folder(offered: bool, folder: &Path) -> Option<PathBuf> {
    (offered && folder.is_dir()).then(|| folder.to_path_buf())
}

/// A window's whole picture, rows of `size.0` pixels, in a file the host maps by the same name.
pub struct Canvas {
    path: PathBuf,
    pixels: NonNull<u8>,
    length: usize,
    pub size: (i32, i32),
}

impl Canvas {
    pub fn create(folder: &Path, session: &str, id: u32, size: (i32, i32)) -> io::Result<Self> {
        let path = folder.join(format!("{session}-{id}-{}x{}", size.0, size.1));
        let length = size.0 as usize * size.1 as usize * 4;
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&path)?;
        file.set_len(length as u64)?;
        let mapped = unsafe {
            libc::mmap(
                std::ptr::null_mut(),
                length,
                libc::PROT_READ | libc::PROT_WRITE,
                libc::MAP_SHARED,
                file.as_raw_fd(),
                0,
            )
        };
        let Some(pixels) = NonNull::new(mapped.cast::<u8>()).filter(|_| mapped != libc::MAP_FAILED) else {
            let error = io::Error::last_os_error();
            let _ = fs::remove_file(&path);
            return Err(error);
        };
        Ok(Self {
            path,
            pixels,
            length,
            size,
        })
    }

    pub fn pixels(&mut self) -> &mut [u8] {
        // The mapping lives as long as self, and only self hands out the slice.
        unsafe { std::slice::from_raw_parts_mut(self.pixels.as_ptr(), self.length) }
    }
}

impl Drop for Canvas {
    fn drop(&mut self) {
        unsafe { libc::munmap(self.pixels.as_ptr().cast(), self.length) };
        let _ = fs::remove_file(&self.path);
    }
}
