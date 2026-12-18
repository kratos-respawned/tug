//! tug-compositor: the headless Wayland compositor of one app session. The guest agent starts it with the session's
//! id, the app's name, the X11 display number and the cgroup of its container or machine, and hands it three
//! descriptors: 3, the agent's own socket; 4, the Wayland socket the session's programs connect to; 5, the X11
//! socket, served by the bridge once an X11 program connects. Windows and pixels go to the Mac window host that the
//! agent hands over through descriptor 3.

mod agent;
mod damage;
mod drag;
mod input;
mod session;
mod text_input;
mod transport;
mod windows;
mod wire;

use std::os::fd::AsRawFd;
use std::os::fd::FromRawFd;
use std::os::fd::OwnedFd;
use std::os::unix::net::UnixListener;
use std::os::unix::net::UnixStream;
use std::os::unix::process::CommandExt;
use std::process::Command;
use std::time::Duration;
use std::time::Instant;

use smithay::reexports::calloop::EventLoop;
use smithay::reexports::calloop::Interest;
use smithay::reexports::calloop::Mode;
use smithay::reexports::calloop::PostAction;
use smithay::reexports::calloop::generic::Generic;
use smithay::reexports::calloop::timer::TimeoutAction;
use smithay::reexports::calloop::timer::Timer;
use smithay::reexports::wayland_server::Display;

use crate::agent::Agent;
use crate::agent::Message;
use crate::session::ClientState;
use crate::session::Given;
use crate::session::REATTACH_WINDOW;
use crate::session::Session;
use crate::transport::Host;
use crate::wire::Incoming;

/// A host that was sent `bye` gets this long to hang up before the guest lets go of the connection.
const LEAVING_GRACE: Duration = Duration::from_secs(10);
/// Frame callbacks with nothing new to show are answered at about the display's rate.
const IDLE_CALLBACK: Duration = Duration::from_millis(16);
/// The bridge reads the X11 socket from this descriptor.
const BRIDGE_X11_FD: i32 = 3;

fn main() {
    let mut args = std::env::args().skip(1);
    let (Some(id), Some(name), Some(display_number), Some(owner)) = (
        args.next(),
        args.next(),
        args.next().and_then(|n| n.parse().ok()),
        args.next(),
    ) else {
        eprintln!(
            "usage: tug-compositor <session> <name> <display number> <cgroup>, with descriptors 3 to 5 from the agent"
        );
        std::process::exit(2);
    };
    // The agent passes these three as descriptors 3, 4 and 5, and nothing else in this process owns them.
    let (agent, wayland, x11) = unsafe {
        (
            OwnedFd::from_raw_fd(3),
            OwnedFd::from_raw_fd(4),
            OwnedFd::from_raw_fd(5),
        )
    };

    let mut event_loop: EventLoop<Session> = EventLoop::try_new().expect("an event loop");
    let mut display: Display<Session> = Display::new().expect("a Wayland display");
    let handle = event_loop.handle();
    let given = Given {
        id,
        name,
        display_number,
        agent: Agent::new(agent),
        x11_listener: x11,
    };
    let mut session = Session::new(given, display.handle(), handle.clone(), event_loop.get_signal());

    let listener = UnixListener::from(wayland);
    listener.set_nonblocking(true).expect("a nonblocking listener");
    handle
        .insert_source(
            Generic::new(listener, Interest::READ, Mode::Level),
            move |_, listener, session| {
                while let Ok((stream, _)) = listener.accept() {
                    if !runs_in(&stream, &owner) {
                        continue;
                    }
                    let client = ClientState::counted(&session.clients);
                    session.add_client(stream, client);
                }
                Ok(PostAction::Continue)
            },
        )
        .expect("the Wayland socket");

    let display_fd = display
        .backend()
        .poll_fd()
        .try_clone_to_owned()
        .expect("the display's descriptor");
    handle
        .insert_source(
            Generic::new(display_fd, Interest::READ, Mode::Level),
            move |_, _, session| {
                display.dispatch_clients(session).ok();
                Ok(PostAction::Continue)
            },
        )
        .expect("the display");

    let agent_fd = session.agent.socket().try_clone().expect("the agent's descriptor");
    handle
        .insert_source(Generic::new(agent_fd, Interest::READ, Mode::Level), |_, _, session| {
            loop {
                match session.agent.receive() {
                    Ok(Some(Message::Host(hello, fd))) => attach(session, &hello, fd),
                    Ok(Some(Message::Name(name))) => session.name = name,
                    Ok(Some(Message::Stop(reason))) => stop(session, &reason),
                    Ok(None) => break,
                    Err(()) => {
                        session.signal.stop();
                        break;
                    },
                }
            }
            Ok(PostAction::Continue)
        })
        .expect("the agent's socket");

    arm_x11(&mut session);

    handle
        .insert_source(Timer::from_duration(Duration::from_secs(1)), |_, _, session| {
            housekeeping(session);
            TimeoutAction::ToDuration(Duration::from_secs(1))
        })
        .expect("a timer");

    event_loop
        .run(None, &mut session, after_events)
        .expect("the event loop");
}

/// A host connected. It replaces the one attached before with the same claim, which is told so and let go once it
/// hangs up.
fn attach(session: &mut Session, hello: &str, fd: OwnedFd) {
    session.connections += 1;
    let serial = session.connections;
    let hello: wire::HostHello = serde_json::from_str(hello).unwrap_or_default();
    let Ok(mut host) = Host::new(fd, serial, hello.claim.clone()) else {
        return;
    };
    let Ok(source) = host.stream().try_clone() else { return };
    let token = session.handle.insert_source(
        Generic::new(source, Interest::BOTH, Mode::Edge),
        move |_, _, session| Ok(host_ready(session, serial)),
    );
    host.token = token.ok();
    if let Some(index) = session.hosts.iter().position(|old| old.claim == hello.claim) {
        let old = session.hosts.remove(index);
        leave(session, old, "another host attached");
    }
    if hello.version < wire::VERSION {
        leave(session, host, "version");
        return;
    }
    session.greet(&hello);
    let app_id = session.app_id();
    let ours = wire::GuestHello {
        app_id: &app_id,
        name: &session.name,
        session: &session.id,
        shared_frames: session.frames.is_some(),
        version: wire::VERSION,
    };
    wire::json(host.out(), wire::kind::HELLO, 0, &ours);
    session.hosts.push(host);
    session.detached_at = None;
    session.ending = None;
    session.send_everything();
}

/// Says `bye` and keeps reading until the host hangs up: the host always closes first.
fn leave(session: &mut Session, mut host: Host, reason: &str) {
    wire::json(host.out(), wire::kind::BYE, 0, &wire::Reason { reason });
    host.flush();
    host.left_at = Some(Instant::now());
    session.leaving.push(host);
}

fn stop(session: &mut Session, reason: &str) {
    session.ending = Some((reason.to_string(), Instant::now()));
    if session.hosts.is_empty() {
        session.signal.stop();
    }
    for host in &mut session.hosts {
        wire::json(host.out(), wire::kind::BYE, 0, &wire::Reason { reason });
        host.flush();
    }
}

/// The connection with this serial can be read or written.
fn host_ready(session: &mut Session, serial: u64) -> PostAction {
    if let Some(index) = session.leaving.iter().position(|host| host.serial == serial) {
        let host = &mut session.leaving[index];
        let _ = host.receive();
        host.flush();
        if host.closed {
            session.leaving.remove(index);
            return PostAction::Remove;
        }
        return PostAction::Continue;
    }
    let Some(index) = session.hosts.iter().position(|host| host.serial == serial) else {
        return PostAction::Remove;
    };
    let host = &mut session.hosts[index];
    let received = host.receive();
    host.flush();
    let closed = host.closed;
    match received {
        Ok(messages) => {
            for message in messages {
                handle(session, serial, message);
            }
        },
        Err(error) => {
            eprintln!("tug-compositor: {}", error.0);
            let host = session.hosts.remove(index);
            leave(session, host, "protocol error");
            return PostAction::Continue;
        },
    }
    if closed {
        session.hosts.retain(|host| host.serial != serial);
        if !session.hosts.is_empty() {
            return PostAction::Remove;
        }
        if session.ending.is_some() {
            session.signal.stop();
        } else {
            session.detached_at = Some(Instant::now());
        }
        return PostAction::Remove;
    }
    PostAction::Continue
}

fn handle(session: &mut Session, serial: u64, message: Incoming) {
    match message {
        Incoming::ClipboardOffer(offer) => session.clipboard_offer(offer),
        Incoming::ClipboardRequest(request) => session.clipboard_request(serial, request),
        Incoming::ClipboardData(data) => session.clipboard_data(data),
        Incoming::Configure(id, configure) => session.configure(id, configure),
        Incoming::Close(id) => session.close(id),
        Incoming::Focus(id, focus) => session.focus(id, focus.focused),
        Incoming::PointerMotion(id, motion) => session.pointer_motion(id, motion),
        Incoming::PointerButton(button) => session.pointer_button(button),
        Incoming::PointerAxis(axis) => session.pointer_axis(axis),
        Incoming::Pinch(pinch) => session.pinch(pinch),
        Incoming::PointerLeave => session.pointer_leave(),
        Incoming::Key(id, key) => session.key(id, key.key, key.pressed),
        Incoming::Modifiers(modifiers) => session.modifiers(modifiers),
        Incoming::FrameDone(id) => session.frame_done(id),
        Incoming::Output(id, output) => session.output_changed(id, output),
        Incoming::PopupDismiss(id) => session.dismiss(id),
        Incoming::TextCommit(commit) => session.text_commit(commit),
        Incoming::TextPreedit(preedit) => session.text_preedit(preedit),
        Incoming::DragEnter(id, enter) => session.drag_enter(id, enter),
        Incoming::DragMotion(id, motion) => session.pointer_motion(id, motion),
        Incoming::DragLeave => session.drag_leave(),
        Incoming::Drop => session.drop_dragged(),
    }
}

/// Whether the program at the other end runs in the session's own container or machine, in case another one reached
/// the socket through a path the mount rules missed.
fn runs_in(stream: &UnixStream, owner: &str) -> bool {
    let Ok(peer) = nix::sys::socket::getsockopt(stream, nix::sys::socket::sockopt::PeerCredentials) else {
        return false;
    };
    let Ok(cgroups) = std::fs::read_to_string(format!("/proc/{}/cgroup", peer.pid())) else {
        return false;
    };
    cgroups
        .lines()
        .filter_map(|line| line.strip_prefix("0::"))
        .any(|path| path == owner || path.strip_prefix(owner).is_some_and(|rest| rest.starts_with('/')))
}

/// Waits for the first X11 program, then starts the bridge and Xwayland on the socket it connected to.
fn arm_x11(session: &mut Session) {
    if let Some(token) = session.x11 {
        session.handle.enable(&token).ok();
        return;
    }
    let Ok(listener) = session.x11_listener.try_clone() else {
        return;
    };
    let token = session
        .handle
        .insert_source(Generic::new(listener, Interest::READ, Mode::Level), |_, _, session| {
            start_bridge(session);
            Ok(PostAction::Disable)
        });
    session.x11 = token.ok();
}

fn start_bridge(session: &mut Session) {
    let Ok((ours, theirs)) = UnixStream::pair() else { return };
    let x11 = session.x11_listener.as_raw_fd();
    let wayland = theirs.as_raw_fd();
    let mut command = Command::new("xwayland-xdg-shell");
    command
        .arg(session.display_number.to_string())
        .env("WAYLAND_SOCKET", wayland.to_string());
    // Runs between fork and exec: only async-signal-safe calls on descriptors this process owns.
    unsafe {
        command.pre_exec(move || {
            if libc::dup2(x11, BRIDGE_X11_FD) < 0 || libc::fcntl(wayland, libc::F_SETFD, 0) < 0 {
                return Err(std::io::Error::last_os_error());
            }
            Ok(())
        });
    }
    let Ok(child) = command.spawn() else {
        eprintln!("tug-compositor: the X11 bridge did not start");
        return;
    };
    drop(theirs);
    match session.add_client(ours, ClientState::default()) {
        Some(client) => session.bridge = Some((child, client.id())),
        None => drop(child),
    }
}

fn after_events(session: &mut Session) {
    session.send_windows();
    session.dh.flush_clients().ok();
    if !session.waiting_callbacks.is_empty() && !session.callbacks_armed {
        session.callbacks_armed = true;
        session
            .handle
            .insert_source(Timer::from_duration(IDLE_CALLBACK), |_, _, session| {
                session.callbacks_armed = false;
                session.answer_waiting_callbacks();
                TimeoutAction::Drop
            })
            .ok();
    }
    session.report();
    let bridge_gone = session
        .bridge
        .as_ref()
        .is_some_and(|(_, client)| session.dh.backend_handle().get_client_data(client.clone()).is_err());
    if bridge_gone {
        if let Some((mut child, _)) = session.bridge.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
        arm_x11(session);
    }
}

fn housekeeping(session: &mut Session) {
    let now = Instant::now();
    let handle = session.handle.clone();
    session.leaving.retain(|host| {
        let keep = !host.closed && host.left_at.is_none_or(|at| now - at < LEAVING_GRACE);
        if !keep {
            if let Some(token) = host.token {
                handle.remove(token);
            }
        }
        keep
    });
    if let Some((_, since)) = &session.ending {
        if session.hosts.iter().all(|host| host.closed) || now - *since > LEAVING_GRACE {
            session.signal.stop();
        }
    }
    if session.detached_at.is_some_and(|at| now - at > REATTACH_WINDOW) {
        session.close_all();
        session.dh.flush_clients().ok();
        session.agent.send("ended");
        session.signal.stop();
    }
}
