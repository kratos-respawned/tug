//! One app session: the Wayland side (smithay's protocol state and handlers), its windows, and what goes to the host.
//!
//! The handlers started from wprs's `src/server/smithay_handlers.rs` (Copyright 2024 Google LLC, Apache-2.0); see
//! NOTICE. They now feed the window registry instead of wprs's serializer.

use std::collections::BTreeMap;
use std::collections::HashMap;
use std::collections::VecDeque;
use std::os::fd::OwnedFd;
use std::path::Path;
use std::path::PathBuf;
use std::process::Child;
use std::sync::Arc;
use std::sync::Mutex;
use std::sync::atomic::AtomicUsize;
use std::sync::atomic::Ordering;
use std::time::Duration;
use std::time::Instant;

use smithay::backend::allocator::Buffer as _;
use smithay::backend::allocator::Format as DmabufFormat;
use smithay::backend::allocator::Fourcc;
use smithay::backend::allocator::Modifier;
use smithay::backend::allocator::dmabuf::Dmabuf;
use smithay::backend::allocator::dmabuf::DmabufMapping;
use smithay::backend::allocator::dmabuf::DmabufMappingMode;
use smithay::backend::allocator::dmabuf::WeakDmabuf;
use smithay::backend::renderer::utils::CommitCounter;
use smithay::backend::renderer::utils::RendererSurfaceStateUserData;
use smithay::backend::renderer::utils::SurfaceView;
use smithay::backend::renderer::utils::on_commit_buffer_handler;
use smithay::desktop::PopupKeyboardGrab;
use smithay::desktop::PopupKind;
use smithay::desktop::PopupManager;
use smithay::desktop::PopupPointerGrab;
use smithay::desktop::find_popup_root_surface;
use smithay::input::Seat;
use smithay::input::SeatHandler;
use smithay::input::SeatState;
use smithay::input::pointer::CursorImageStatus;
use smithay::input::pointer::CursorImageSurfaceData;
use smithay::input::pointer::Focus;
use smithay::output::Mode;
use smithay::output::Output;
use smithay::output::PhysicalProperties;
use smithay::output::Scale;
use smithay::output::Subpixel;
use smithay::reexports::calloop::LoopHandle;
use smithay::reexports::calloop::LoopSignal;
use smithay::reexports::calloop::RegistrationToken;
use smithay::reexports::wayland_protocols::wp::text_input::zv3::server::zwp_text_input_v3::ZwpTextInputV3;
use smithay::reexports::wayland_protocols::xdg::decoration::zv1::server::zxdg_toplevel_decoration_v1::Mode as DecorationMode;
use smithay::reexports::wayland_protocols::xdg::shell::server::xdg_toplevel;
use smithay::reexports::wayland_server::Client;
use smithay::reexports::wayland_server::DisplayHandle;
use smithay::reexports::wayland_server::Resource;
use smithay::reexports::wayland_server::backend::ClientData;
use smithay::reexports::wayland_server::backend::ClientId;
use smithay::reexports::wayland_server::backend::DisconnectReason;
use smithay::reexports::wayland_server::protocol::wl_buffer::WlBuffer;
use smithay::reexports::wayland_server::protocol::wl_output::WlOutput;
use smithay::reexports::wayland_server::protocol::wl_seat::WlSeat;
use smithay::reexports::wayland_server::protocol::wl_shm::Format;
use smithay::reexports::wayland_server::protocol::wl_surface::WlSurface;
use smithay::utils::Logical;
use smithay::utils::Point;
use smithay::utils::Rectangle;
use smithay::utils::Serial;
use smithay::utils::Transform;
use smithay::wayland::buffer::BufferHandler;
use smithay::wayland::compositor;
use smithay::wayland::compositor::CompositorClientState;
use smithay::wayland::compositor::CompositorHandler;
use smithay::wayland::compositor::CompositorState;
use smithay::wayland::compositor::SurfaceAttributes;
use smithay::wayland::compositor::TraversalAction;
use smithay::wayland::cursor_shape::CursorShapeManagerState;
use smithay::wayland::fractional_scale::FractionalScaleHandler;
use smithay::wayland::fractional_scale::FractionalScaleManagerState;
use smithay::wayland::fractional_scale::with_fractional_scale;
use smithay::wayland::output::OutputHandler;
use smithay::wayland::output::OutputManagerState;
use smithay::wayland::selection::SelectionHandler;
use smithay::wayland::selection::SelectionSource;
use smithay::wayland::selection::SelectionTarget;
use smithay::wayland::selection::data_device::ClientDndGrabHandler;
use smithay::wayland::selection::data_device::DataDeviceHandler;
use smithay::wayland::selection::data_device::DataDeviceState;
use smithay::wayland::selection::data_device::clear_data_device_selection;
use smithay::wayland::selection::data_device::request_data_device_client_selection;
use smithay::wayland::selection::data_device::set_data_device_selection;
use smithay::wayland::shell::xdg::PopupSurface;
use smithay::wayland::shell::xdg::PositionerState;
use smithay::wayland::shell::xdg::SurfaceCachedState;
use smithay::wayland::shell::xdg::ToplevelSurface;
use smithay::wayland::shell::xdg::XdgShellHandler;
use smithay::wayland::shell::xdg::XdgShellState;
use smithay::wayland::shell::xdg::XdgToplevelSurfaceData;
use smithay::wayland::shell::xdg::decoration::XdgDecorationHandler;
use smithay::wayland::shell::xdg::decoration::XdgDecorationState;
use smithay::wayland::dmabuf::DmabufGlobal;
use smithay::wayland::dmabuf::DmabufHandler;
use smithay::wayland::dmabuf::DmabufState;
use smithay::wayland::dmabuf::ImportNotifier;
use smithay::wayland::dmabuf::get_dmabuf;
use smithay::wayland::shm;
use smithay::wayland::shm::ShmHandler;
use smithay::wayland::shm::ShmState;
use smithay::wayland::viewporter::ViewporterState;
use smithay::wayland::xdg_activation::XdgActivationHandler;
use smithay::wayland::xdg_activation::XdgActivationState;
use smithay::wayland::xdg_activation::XdgActivationToken;
use smithay::wayland::xdg_activation::XdgActivationTokenData;

use crate::agent::Agent;
use crate::damage::Area;
use crate::damage::Layer;
use crate::damage::paint;
use crate::damage::paint_canvas;
use crate::drag::Drag;
use crate::transport;
use crate::transport::BACKLOG_LIMIT;
use crate::transport::Canvas;
use crate::transport::Host;
use crate::windows;
use crate::windows::Role;
use crate::windows::Shown;
use crate::windows::Window;
use crate::wire;

/// How long the session waits for a host that went away without `bye`.
pub const REATTACH_WINDOW: Duration = Duration::from_secs(30);

/// A window whose frame did not compress sends this many raw before LZ4 is tried again: half a second at 60 Hz.
const RAW_FRAMES: u32 = 30;

pub struct Session {
    pub id: String,
    pub name: String,
    pub dh: DisplayHandle,
    pub handle: LoopHandle<'static, Session>,
    pub agent: Agent,
    compositor_state: CompositorState,
    xdg_shell_state: XdgShellState,
    _xdg_decoration_state: XdgDecorationState,
    shm_state: ShmState,
    dmabuf_state: DmabufState,
    /// Every LINEAR dmabuf a client sent, mapped once when it arrived, so frames read GPU buffers as they read shm.
    dmabuf_pixels: HashMap<WeakDmabuf, DmabufMapping>,
    seat_state: SeatState<Session>,
    data_device_state: DataDeviceState,
    activation_state: XdgActivationState,
    _viewporter_state: ViewporterState,
    _fractional_scale_state: FractionalScaleManagerState,
    _output_manager_state: OutputManagerState,
    _cursor_shape_state: CursorShapeManagerState,
    pub seat: Seat<Session>,
    output: Output,
    scale: f64,
    popups: PopupManager,
    pub windows: BTreeMap<u32, Window>,
    ids: HashMap<WlSurface, u32>,
    next_id: u32,
    /// Every attached host: at most one claims no app id, and at most one claims each app id.
    pub hosts: Vec<Host>,
    /// Host connections so far, numbering each.
    pub connections: u64,
    /// Hosts that were sent `bye`, read until they hang up.
    pub leaving: Vec<Host>,
    pub detached_at: Option<Instant>,
    pub ending: Option<(String, Instant)>,
    pub clients: Arc<AtomicUsize>,
    cursor: CursorImageStatus,
    pub pointer_window: u32,
    /// Where the pointer is in `pointer_window`, for a motion sent again after an Android app is raised.
    pub pointer_at: Point<f64, Logical>,
    pub touches: Option<crate::input::Touches>,
    pastes: VecDeque<OwnedFd>,
    /// Surfaces that asked for a frame callback with nothing new to show.
    pub waiting_callbacks: Vec<WlSurface>,
    pub callbacks_armed: bool,
    pixels: Vec<u8>,
    /// Where windows' canvas files go, while the host maps them.
    pub frames: Option<PathBuf>,
    /// Room to compress a frame into, kept between frames.
    packed: Vec<u8>,
    start: Instant,
    reported: String,
    pub signal: LoopSignal,
    pub bridge: Option<(Child, ClientId)>,
    pub x11: Option<RegistrationToken>,
    pub x11_listener: OwnedFd,
    pub display_number: u32,
    pub text_inputs: Vec<ZwpTextInputV3>,
    pub text_focus: Option<WlSurface>,
    /// The window and text input the host was last told about.
    pub text_shown: Option<(u32, wire::TextInput)>,
    pub drag: Drag,
}

#[derive(Default)]
pub struct ClientState {
    compositor_state: CompositorClientState,
    /// Counted among the session's programs; the X11 bridge is not.
    counted: Option<Arc<AtomicUsize>>,
}

impl ClientState {
    pub fn counted(clients: &Arc<AtomicUsize>) -> Self {
        clients.fetch_add(1, Ordering::SeqCst);
        Self {
            compositor_state: CompositorClientState::default(),
            counted: Some(clients.clone()),
        }
    }
}

impl ClientData for ClientState {
    fn disconnected(&self, _client: ClientId, _reason: DisconnectReason) {
        if let Some(clients) = &self.counted {
            clients.fetch_sub(1, Ordering::SeqCst);
        }
    }
}

/// What the agent starts a session with.
pub struct Given {
    pub id: String,
    pub name: String,
    pub display_number: u32,
    pub agent: Agent,
    pub x11_listener: OwnedFd,
}

/// The last commit and view of a surface that went into a frame, so the next frame sends only what changed.
#[derive(Default)]
struct Seen(Mutex<Option<(CommitCounter, SurfaceView)>>);

/// One surface of a window's tree at the moment a frame is built.
struct Piece {
    buffer: WlBuffer,
    view: SurfaceView,
    location: Point<i32, Logical>,
    buffer_scale: i32,
    damage: Vec<Rectangle<i32, smithay::utils::Buffer>>,
    changed: bool,
}

impl Session {
    pub fn new(given: Given, dh: DisplayHandle, handle: LoopHandle<'static, Session>, signal: LoopSignal) -> Self {
        let Given {
            id,
            name,
            display_number,
            agent,
            x11_listener,
        } = given;
        let mut seat_state = SeatState::new();
        let mut seat = seat_state.new_wl_seat(&dh, "tug");
        seat.add_keyboard(Default::default(), 500, 30)
            .expect("the default keymap compiles");
        seat.add_pointer();
        // Android scrolls, flings and zooms from touches; Linux sessions keep a seat without a touch device.
        if std::env::var_os("TUG_ANDROID").is_some() {
            seat.add_touch();
        }
        let output = Output::new(
            "tug".into(),
            PhysicalProperties {
                size: (0, 0).into(),
                subpixel: Subpixel::Unknown,
                make: "Tug".into(),
                model: "Mac".into(),
            },
        );
        output.create_global::<Session>(&dh);
        Session::create_text_input_global(&dh);
        let mut session = Self {
            id,
            name,
            compositor_state: CompositorState::new::<Session>(&dh),
            xdg_shell_state: XdgShellState::new::<Session>(&dh),
            _xdg_decoration_state: XdgDecorationState::new::<Session>(&dh),
            shm_state: ShmState::new::<Session>(&dh, Vec::new()),
            dmabuf_state: linear_dmabufs(&dh),
            dmabuf_pixels: HashMap::new(),
            data_device_state: DataDeviceState::new::<Session>(&dh),
            activation_state: XdgActivationState::new::<Session>(&dh),
            _viewporter_state: ViewporterState::new::<Session>(&dh),
            _fractional_scale_state: FractionalScaleManagerState::new::<Session>(&dh),
            _output_manager_state: OutputManagerState::new_with_xdg_output::<Session>(&dh),
            _cursor_shape_state: CursorShapeManagerState::new::<Session>(&dh),
            seat_state,
            seat,
            output,
            scale: 2.0,
            popups: PopupManager::default(),
            windows: BTreeMap::new(),
            ids: HashMap::new(),
            next_id: 1,
            hosts: Vec::new(),
            connections: 0,
            leaving: Vec::new(),
            detached_at: None,
            ending: None,
            clients: Arc::new(AtomicUsize::new(0)),
            cursor: CursorImageStatus::default_named(),
            pointer_window: 0,
            pointer_at: Point::default(),
            touches: None,
            pastes: VecDeque::new(),
            waiting_callbacks: Vec::new(),
            callbacks_armed: false,
            pixels: Vec::new(),
            frames: None,
            packed: Vec::new(),
            start: Instant::now(),
            reported: String::new(),
            signal,
            bridge: None,
            x11: None,
            x11_listener,
            display_number,
            text_inputs: Vec::new(),
            text_focus: None,
            text_shown: None,
            drag: Drag::default(),
            dh,
            handle,
            agent,
        };
        session.set_screen(2.0, (1440, 900));
        session
    }

    pub fn time(&self) -> u32 {
        self.start.elapsed().as_millis() as u32
    }

    fn set_screen(&mut self, scale: f64, size: (i32, i32)) {
        self.scale = if scale > 0.0 { scale } else { 2.0 };
        let pixels = (
            (f64::from(size.0) * self.scale) as i32,
            (f64::from(size.1) * self.scale) as i32,
        );
        let mode = Mode {
            size: pixels.into(),
            refresh: 60_000,
        };
        self.output.change_current_state(
            Some(mode),
            Some(Transform::Normal),
            Some(Scale::Fractional(self.scale)),
            Some((0, 0).into()),
        );
        self.output.set_preferred(mode);
    }

    /// Applies the host's `hello`: the screen, its scale and the keyboard.
    pub fn greet(&mut self, hello: &wire::HostHello) {
        self.set_screen(hello.scale, (hello.screen.width.max(1), hello.screen.height.max(1)));
        let keyboard = self.seat.get_keyboard().unwrap();
        let layout = if hello.keyboard.layout.is_empty() {
            "us"
        } else {
            &hello.keyboard.layout
        };
        let choices = [(layout, hello.keyboard.variant.as_str()), (layout, ""), ("us", "")];
        for (layout, variant) in choices {
            let config = smithay::input::keyboard::XkbConfig {
                layout,
                variant,
                ..Default::default()
            };
            if keyboard.set_xkb_config(self, config).is_ok() {
                break;
            }
        }
        if hello.keyboard.repeat_rate > 0 {
            keyboard.change_repeat_info(hello.keyboard.repeat_rate, hello.keyboard.repeat_delay);
        }
        let surfaces: Vec<WlSurface> = self.windows.values().map(|window| window.surface().clone()).collect();
        for surface in surfaces {
            self.prefer_scale(&surface, self.scale);
        }
        self.frames = transport::frames_folder(hello.shared_frames, Path::new(transport::FRAMES));
        for window in self.windows.values_mut() {
            window.waiting_for_host = false;
            if self.frames.is_none() {
                window.canvas = None;
            }
        }
    }

    pub fn prefer_scale(&self, surface: &WlSurface, scale: f64) {
        self.output.enter(surface);
        compositor::with_states(surface, |states| {
            with_fractional_scale(states, |fractional| fractional.set_preferred_scale(scale));
            compositor::send_surface_state(surface, states, scale.ceil() as i32, Transform::Normal);
        });
    }

    fn new_window(&mut self, role: Role) -> u32 {
        let id = self.next_id;
        self.next_id += 1;
        let window = Window::new(id, role);
        self.ids.insert(window.surface().clone(), id);
        self.prefer_scale(window.surface(), self.scale);
        self.windows.insert(id, window);
        id
    }

    /// The window a surface belongs to: its own, or that of the surface its subsurface tree hangs from.
    pub fn window_of(&self, surface: &WlSurface) -> Option<u32> {
        let mut root = surface.clone();
        while let Some(parent) = compositor::get_parent(&root) {
            root = parent;
        }
        self.ids.get(&root).copied()
    }

    /// Where a window's buffer sits in its toplevel's, and the toplevel's id.
    pub fn origin(&self, id: u32) -> (Point<i32, Logical>, u32) {
        let mut at = Point::default();
        let mut current = id;
        while let Some(window) = self.windows.get(&current) {
            match window.parent() {
                Some(parent) => {
                    at += window.position;
                    current = parent;
                },
                None => break,
            }
        }
        (at, current)
    }

    fn geometry_origin(surface: &WlSurface) -> Point<i32, Logical> {
        compositor::with_states(surface, |states| {
            states
                .cached_state
                .get::<SurfaceCachedState>()
                .current()
                .geometry
                .map(|geometry| geometry.loc)
                .unwrap_or_default()
        })
    }

    fn describe(&self, toplevel: &ToplevelSurface, requested: &[&'static str]) -> wire::Toplevel {
        let surface = toplevel.wl_surface();
        let (title, app_id, parent, server_side) = compositor::with_states(surface, |states| {
            let role = states.data_map.get::<XdgToplevelSurfaceData>().unwrap().lock().unwrap();
            let server_side = role.current.decoration_mode == Some(DecorationMode::ServerSide);
            (
                role.title.clone(),
                role.app_id.clone(),
                role.parent.clone(),
                server_side,
            )
        });
        let (geometry, min, max) = compositor::with_states(surface, |states| {
            let mut cached = states.cached_state.get::<SurfaceCachedState>();
            let current = cached.current();
            (current.geometry, current.min_size, current.max_size)
        });
        let geometry = geometry.or_else(|| {
            let size = compositor::with_states(surface, |states| {
                states
                    .data_map
                    .get::<RendererSurfaceStateUserData>()
                    .and_then(|data| data.lock().unwrap().surface_size())
            })?;
            Some(Rectangle::from_size(size))
        });
        let parent = parent
            .and_then(|parent| self.ids.get(&parent).copied())
            .filter(|id| self.windows.get(id).is_some_and(|window| window.shown.is_some()));
        wire::Toplevel {
            app_id: Some(app_id.unwrap_or_default()),
            decoration: Some(if server_side { "server" } else { "client" }),
            geometry: Some(
                geometry
                    .map(|g| wire::Rect::new(g.loc.x, g.loc.y, g.size.w, g.size.h))
                    .unwrap_or_default(),
            ),
            max_height: Some(max.h),
            max_width: Some(max.w),
            min_height: Some(min.h),
            min_width: Some(min.w),
            parent: Some(parent.unwrap_or(0)),
            states: Some(requested.to_vec()),
            title: Some(title.unwrap_or_default()),
        }
    }

    /// The app id of the toplevel a window belongs to.
    fn window_app_id(&self, id: u32) -> Option<String> {
        let mut window = self.windows.get(&id)?;
        while let Some(parent) = window.parent() {
            window = self.windows.get(&parent)?;
        }
        let Role::Toplevel(toplevel) = &window.role else {
            return None;
        };
        compositor::with_states(toplevel.wl_surface(), |states| {
            states
                .data_map
                .get::<XdgToplevelSurfaceData>()
                .unwrap()
                .lock()
                .unwrap()
                .app_id
                .clone()
        })
    }

    /// The host that shows a window: the one that claimed its app id, else the one that claimed none.
    fn owner(&self, id: u32) -> u64 {
        let app_id = self.window_app_id(id);
        let claimed = self
            .hosts
            .iter()
            .find(|host| host.claim.is_some() && host.claim == app_id);
        claimed
            .or_else(|| self.hosts.iter().find(|host| host.claim.is_none()))
            .map_or(0, |host| host.serial)
    }

    /// Gives each window to the host that should show it now, after a host came or went or an app id changed.
    fn rehome(&mut self) {
        let ids: Vec<u32> = self.windows.keys().copied().collect();
        for id in ids {
            let owner = self.owner(id);
            let window = self.windows.get_mut(&id).unwrap();
            if window.owner == owner {
                continue;
            }
            let before = std::mem::replace(&mut window.owner, owner);
            window.waiting_for_host = false;
            window.committed = true;
            if window.shown.take().is_some() {
                if let Some(host) = find(&mut self.hosts, before) {
                    wire::empty(host.out(), wire::kind::REMOVE, id);
                }
            }
        }
    }

    fn owner_of(&self, id: u32) -> u64 {
        self.windows.get(&id).map_or(0, |window| window.owner)
    }

    /// The first toplevel's app id, for `hello` and the agent.
    pub fn app_id(&self) -> String {
        self.windows
            .values()
            .find_map(|window| match &window.role {
                Role::Toplevel(toplevel) => compositor::with_states(toplevel.wl_surface(), |states| {
                    states
                        .data_map
                        .get::<XdgToplevelSurfaceData>()
                        .unwrap()
                        .lock()
                        .unwrap()
                        .app_id
                        .clone()
                }),
                Role::Popup { .. } => None,
            })
            .unwrap_or_default()
    }

    /// The surfaces of a window's tree, bottom first, with what changed since the last frame.
    fn pieces(root: &WlSurface, full: bool) -> Vec<Piece> {
        let mut pieces = Vec::new();
        compositor::with_surface_tree_upward(
            root,
            Point::<i32, Logical>::default(),
            |_, states, location| {
                let offset = states
                    .data_map
                    .get::<RendererSurfaceStateUserData>()
                    .and_then(|data| data.lock().unwrap().view())
                    .map(|view| view.offset)
                    .unwrap_or_default();
                TraversalAction::DoChildren(*location + offset)
            },
            |_, states, location| {
                let Some(data) = states.data_map.get::<RendererSurfaceStateUserData>() else {
                    return;
                };
                let data = data.lock().unwrap();
                let (Some(buffer), Some(view)) = (data.buffer(), data.view()) else {
                    return;
                };
                states.data_map.insert_if_missing_threadsafe(Seen::default);
                let mut seen = states.data_map.get::<Seen>().unwrap().0.lock().unwrap();
                let commit = data.current_commit();
                let changed = full || seen.is_none_or(|(_, last_view)| last_view != view);
                let damage = match *seen {
                    Some((last, _)) if !changed => data.damage_since(Some(last)).to_vec(),
                    _ => Vec::new(),
                };
                *seen = Some((commit, view));
                pieces.push(Piece {
                    buffer: (**buffer).clone(),
                    view,
                    location: *location + view.offset,
                    buffer_scale: data.buffer_scale().max(1),
                    damage,
                    changed,
                });
            },
            |_, _, _| true,
        );
        pieces
    }

    /// Sends the host what changed in each window, as far as the link has room.
    pub fn send_windows(&mut self) {
        self.rehome();
        let ids: Vec<u32> = self
            .windows
            .iter()
            .filter(|(_, window)| window.committed && !window.waiting_for_host)
            .map(|(id, _)| *id)
            .collect();
        for id in ids {
            let owner = self.owner_of(id);
            if find(&mut self.hosts, owner).is_none_or(|host| host.backlog() > BACKLOG_LIMIT) {
                continue;
            }
            self.send_window(id);
        }
        for host in &mut self.hosts {
            host.flush();
        }
    }

    fn send_window(&mut self, id: u32) {
        let Some(window) = self.windows.get_mut(&id) else {
            return;
        };
        window.committed = false;
        let root = window.surface().clone();
        let full = window.shown.as_ref().is_none_or(|shown| shown.buffer.is_none());
        let pieces = Self::pieces(&root, full);
        let Some(main) = pieces
            .iter()
            .find(|piece| piece.buffer_scale > 0 && piece.location == Point::default())
        else {
            return;
        };
        let Some(main_pixels) = pixels(&main.buffer, &self.dmabuf_pixels) else {
            return;
        };
        let canvas_scale = main.view.src.size.w * f64::from(main.buffer_scale) / f64::from(main.view.dst.w.max(1));
        // Waydroid's root surface is a 1x1 buffer stretched to the window, with Android's layers as subsurfaces, so a
        // root drawn below 1x says nothing about the canvas: draw it at the session's scale.
        let canvas_scale = if canvas_scale.is_finite() && canvas_scale >= 1.0 {
            canvas_scale
        } else {
            self.scale
        };
        let canvas = (
            (f64::from(main.view.dst.w) * canvas_scale).round() as i32,
            (f64::from(main.view.dst.h) * canvas_scale).round() as i32,
        );
        let buffer = wire::Buffer {
            width: canvas.0 as u32,
            height: canvas.1 as u32,
            scale: (canvas_scale * wire::SCALE_UNIT).round() as u32,
            opaque: pieces.len() == 1 && main_pixels.opaque,
        };

        let mut layers = Vec::with_capacity(pieces.len());
        let window = self.windows.get_mut(&id).unwrap();
        let resized = window.shown.as_ref().and_then(|shown| shown.buffer) != Some(buffer);
        for piece in &pieces {
            // Smithay keeps the client's pool mapped while the buffer lives, a dmabuf stays mapped until its buffer is
            // destroyed, and no client request runs before the frame is built, so the memory stays valid.
            let Some(data) = pixels(&piece.buffer, &self.dmabuf_pixels) else {
                continue;
            };
            let size = data.stride * data.height;
            if data.offset + size > data.length {
                continue;
            }
            let pixels = unsafe { std::slice::from_raw_parts((data.pointer as *const u8).add(data.offset), size) };
            let scale = f64::from(piece.buffer_scale);
            let layer = Layer {
                pixels,
                stride: data.stride,
                source: Area::new(
                    piece.view.src.loc.x * scale,
                    piece.view.src.loc.y * scale,
                    piece.view.src.size.w * scale,
                    piece.view.src.size.h * scale,
                ),
                place: Area::new(
                    f64::from(piece.location.x) * canvas_scale,
                    f64::from(piece.location.y) * canvas_scale,
                    f64::from(piece.view.dst.w) * canvas_scale,
                    f64::from(piece.view.dst.h) * canvas_scale,
                ),
                opaque: data.opaque,
                rgba: data.rgba,
            };
            if resized || piece.changed {
                window.damage.add(layer.place_rect(), canvas);
            } else {
                for rect in &piece.damage {
                    let rect = wire::Rect::new(rect.loc.x, rect.loc.y, rect.size.w, rect.size.h);
                    window.damage.add(layer.canvas_damage(rect), canvas);
                }
            }
            layers.push(layer);
        }
        if resized {
            window.damage.whole(canvas);
        }
        let rects = window.damage.take();
        self.announce(id);
        if rects.is_empty() {
            self.waiting_callbacks.push(root);
            return;
        }
        let Some(window) = self.windows.get_mut(&id) else {
            return;
        };
        let Some(host) = find(&mut self.hosts, window.owner) else {
            return;
        };
        if let Some(folder) = &self.frames {
            if window.canvas.as_ref().is_none_or(|file| file.size != canvas) {
                window.canvas = None;
                window.canvas = Canvas::create(folder, &self.id, id, canvas).ok();
            }
            if let Some(file) = window.canvas.as_mut() {
                paint_canvas(&layers, &rects, file.pixels(), canvas.0);
                wire::shared_frame(host.out(), id, buffer, &rects);
                window.waiting_for_host = true;
                if let Some(shown) = window.shown.as_mut() {
                    shown.buffer = Some(buffer);
                }
                return;
            }
        }
        self.pixels.clear();
        paint(&layers, &rects, &mut self.pixels);
        drop(layers);
        let packed = (window.raw_frames == 0).then_some(&mut self.packed);
        let tried = packed.is_some();
        let compressed = wire::frame(host.out(), id, buffer, &rects, &self.pixels, packed);
        window.raw_frames = if tried && !compressed {
            RAW_FRAMES
        } else {
            window.raw_frames.saturating_sub(1)
        };
        if let Some(shown) = window.shown.as_mut() {
            shown.buffer = Some(buffer);
        }
    }

    /// Tells the host about a window, or what changed about it, before its next frame.
    fn announce(&mut self, id: u32) {
        let Some(window) = self.windows.get(&id) else { return };
        match &window.role {
            Role::Toplevel(toplevel) => {
                let requested: Vec<&'static str> = toplevel.with_pending_state(|state| {
                    [
                        (xdg_toplevel::State::Maximized, "maximized"),
                        (xdg_toplevel::State::Fullscreen, "fullscreen"),
                    ]
                    .into_iter()
                    .filter(|(state_kind, _)| state.states.contains(*state_kind))
                    .map(|(_, name)| name)
                    .collect()
                });
                let now = self.describe(toplevel, &requested);
                let window = self.windows.get_mut(&id).unwrap();
                let Some(host) = find(&mut self.hosts, window.owner) else {
                    return;
                };
                match &mut window.shown {
                    None => {
                        wire::json(host.out(), wire::kind::TOPLEVEL, id, &now);
                        window.shown = Some(Shown {
                            toplevel: now,
                            popup: None,
                            buffer: None,
                        });
                    },
                    Some(shown) => {
                        let changes = wire::Toplevel {
                            states: None,
                            ..now.changes_from(&shown.toplevel)
                        };
                        if changes != wire::Toplevel::default() {
                            wire::json(host.out(), wire::kind::UPDATE, id, &changes);
                            shown.toplevel = now;
                        }
                    },
                }
            },
            Role::Popup {
                surface,
                parent,
                grab,
                placed,
            } => {
                let parent_geometry = self
                    .windows
                    .get(parent)
                    .map(|window| Self::geometry_origin(window.surface()));
                let Some(parent_geometry) = parent_geometry else { return };
                let own = Self::geometry_origin(surface.wl_surface());
                let position = windows::popup_buffer_position(*placed, parent_geometry, own);
                let size = compositor::with_states(surface.wl_surface(), |states| {
                    states
                        .data_map
                        .get::<RendererSurfaceStateUserData>()
                        .and_then(|data| data.lock().unwrap().surface_size())
                })
                .unwrap_or_default();
                let popup = wire::Popup {
                    grab: *grab,
                    height: size.h,
                    parent: *parent,
                    width: size.w,
                    x: position.x,
                    y: position.y,
                };
                let window = self.windows.get_mut(&id).unwrap();
                window.position = position;
                if window.shown.as_ref().and_then(|shown| shown.popup) != Some(popup) {
                    let Some(host) = find(&mut self.hosts, window.owner) else {
                        return;
                    };
                    wire::json(host.out(), wire::kind::POPUP, id, &popup);
                    match &mut window.shown {
                        Some(shown) => shown.popup = Some(popup),
                        None => {
                            window.shown = Some(Shown {
                                toplevel: wire::Toplevel::default(),
                                popup: Some(popup),
                                buffer: None,
                            })
                        },
                    }
                }
            },
        }
    }

    /// The window stopped being shown: the host forgets it, and it comes back under a new id if mapped again.
    fn unmap(&mut self, id: u32) {
        let Some(mut window) = self.windows.remove(&id) else {
            return;
        };
        if window.shown.take().is_some() {
            if let Some(host) = find(&mut self.hosts, window.owner) {
                wire::empty(host.out(), wire::kind::REMOVE, id);
            }
        }
        if !window.surface().is_alive() {
            self.ids.remove(window.surface());
            return;
        }
        let new_id = self.next_id;
        self.next_id += 1;
        window.id = new_id;
        window.damage = Default::default();
        window.canvas = None;
        self.ids.insert(window.surface().clone(), new_id);
        self.windows.insert(new_id, window);
        for child in self.windows.values_mut() {
            if let Role::Popup { parent, .. } = &mut child.role {
                if *parent == id {
                    *parent = new_id;
                }
            }
        }
    }

    fn forget(&mut self, surface: &WlSurface) {
        if let Some(id) = self.ids.get(surface).copied() {
            if let Some(window) = self.windows.remove(&id) {
                if window.shown.is_some() {
                    if let Some(host) = find(&mut self.hosts, window.owner) {
                        wire::empty(host.out(), wire::kind::REMOVE, id);
                    }
                }
            }
            self.ids.remove(surface);
        }
    }

    /// After `hello`, everything the host needs to draw the session from nothing.
    pub fn send_everything(&mut self) {
        self.send_windows();
        let cursor = self.cursor.clone();
        self.send_cursor(&cursor);
        self.text_shown = None;
        self.tell_host_text_input();
        for host in &mut self.hosts {
            host.flush();
        }
    }

    pub fn frame_done(&mut self, id: u32) {
        let Some(window) = self.windows.get_mut(&id) else {
            return;
        };
        window.waiting_for_host = false;
        let root = window.surface().clone();
        let time = self.time();
        compositor::with_surface_tree_downward(
            &root,
            (),
            |_, _, _| TraversalAction::DoChildren(()),
            |_, states, _| {
                for callback in states
                    .cached_state
                    .get::<SurfaceAttributes>()
                    .current()
                    .frame_callbacks
                    .drain(..)
                {
                    callback.done(time);
                }
            },
            |_, _, _| true,
        );
    }

    pub fn answer_waiting_callbacks(&mut self) {
        let time = self.time();
        for surface in self.waiting_callbacks.drain(..) {
            compositor::with_surface_tree_downward(
                &surface,
                (),
                |_, _, _| TraversalAction::DoChildren(()),
                |_, states, _| {
                    for callback in states
                        .cached_state
                        .get::<SurfaceAttributes>()
                        .current()
                        .frame_callbacks
                        .drain(..)
                    {
                        callback.done(time);
                    }
                },
                |_, _, _| true,
            );
        }
    }

    fn send_cursor(&mut self, status: &CursorImageStatus) {
        let window = self.pointer_window;
        let owner = self.owner_of(window);
        let Some(host) = find(&mut self.hosts, owner) else {
            return;
        };
        match status {
            CursorImageStatus::Hidden => {
                wire::json(host.out(), wire::kind::CURSOR, window, &wire::Shape { shape: "none" })
            },
            CursorImageStatus::Named(icon) => wire::json(
                host.out(),
                wire::kind::CURSOR,
                window,
                &wire::Shape { shape: icon.name() },
            ),
            CursorImageStatus::Surface(surface) => {
                let hotspot = compositor::with_states(surface, |states| {
                    states
                        .data_map
                        .get::<CursorImageSurfaceData>()
                        .map(|data| data.lock().unwrap().hotspot)
                        .unwrap_or_default()
                });
                let Some((buffer, scale)) = compositor::with_states(surface, |states| {
                    let data = states.data_map.get::<RendererSurfaceStateUserData>()?.lock().unwrap();
                    Some(((**data.buffer()?).clone(), data.buffer_scale().max(1)))
                }) else {
                    return;
                };
                let image = shm::with_buffer_contents(&buffer, |pointer, length, data| {
                    let start = data.offset as usize;
                    let row = data.width as usize * 4;
                    if start + data.stride as usize * data.height as usize > length {
                        return None;
                    }
                    let mut pixels = Vec::with_capacity(row * data.height as usize);
                    for y in 0..data.height as usize {
                        let line =
                            unsafe { std::slice::from_raw_parts(pointer.add(start + y * data.stride as usize), row) };
                        pixels.extend_from_slice(line);
                    }
                    Some((data.width as u32, data.height as u32, pixels))
                });
                if let Ok(Some((width, height, pixels))) = image {
                    let size = wire::Buffer {
                        width,
                        height,
                        scale: scale as u32 * 120,
                        opaque: false,
                    };
                    wire::cursor_image(
                        host.out(),
                        window,
                        size,
                        (hotspot.x * scale, hotspot.y * scale),
                        &pixels,
                    );
                }
            },
        }
    }

    /// Sends the agent the session as `gui list` reports it, when it changed.
    pub fn report(&mut self) {
        let host = match (self.hosts.is_empty(), self.detached_at) {
            (false, _) => "attached",
            (true, Some(_)) => "detached",
            (true, None) => "waiting",
        };
        let claims: Vec<&String> = self.hosts.iter().filter_map(|host| host.claim.as_ref()).collect();
        let windows: Vec<serde_json::Value> = self
            .windows
            .values()
            .filter_map(|window| {
                let Role::Toplevel(toplevel) = &window.role else {
                    return None;
                };
                let now = self.describe(toplevel, &[]);
                let geometry = now
                    .geometry
                    .filter(|geometry| geometry.width > 0 && geometry.height > 0)?;
                let scale = window
                    .shown
                    .as_ref()
                    .and_then(|shown| shown.buffer)
                    .map(|buffer| f64::from(buffer.scale) / wire::SCALE_UNIT)
                    .unwrap_or(self.scale);
                Some(serde_json::json!({
                    "id": window.id,
                    "title": now.title.unwrap_or_default(),
                    "appId": now.app_id.unwrap_or_default(),
                    "width": geometry.width,
                    "height": geometry.height,
                    "scale": scale,
                }))
            })
            .collect();
        let state = serde_json::json!({
            "appId": self.app_id(),
            "host": host,
            "claims": claims,
            "clients": self.clients.load(Ordering::SeqCst),
            "windows": windows,
        })
        .to_string();
        if state != self.reported {
            self.agent.send(&format!("state {state}"));
            self.reported = state;
        }
    }

    pub fn configure(&mut self, id: u32, configure: wire::Configure) {
        let Some(Role::Toplevel(toplevel)) = self.windows.get(&id).map(|window| &window.role) else {
            return;
        };
        toplevel.with_pending_state(|state| {
            state.size =
                (configure.width > 0 && configure.height > 0).then(|| (configure.width, configure.height).into());
            for (name, kind) in [
                ("maximized", xdg_toplevel::State::Maximized),
                ("fullscreen", xdg_toplevel::State::Fullscreen),
                ("resizing", xdg_toplevel::State::Resizing),
                ("activated", xdg_toplevel::State::Activated),
            ] {
                if configure.states.iter().any(|state| state == name) {
                    state.states.set(kind);
                } else {
                    state.states.unset(kind);
                }
            }
        });
        toplevel.send_pending_configure();
    }

    pub fn close(&self, id: u32) {
        if let Some(Role::Toplevel(toplevel)) = self.windows.get(&id).map(|window| &window.role) {
            toplevel.send_close();
        }
    }

    pub fn close_all(&self) {
        for window in self.windows.values() {
            if let Role::Toplevel(toplevel) = &window.role {
                toplevel.send_close();
            }
        }
    }

    pub fn output_changed(&mut self, id: u32, output: wire::Output) {
        let Some(window) = self.windows.get_mut(&id) else {
            return;
        };
        let scale = if output.scale > 0.0 { output.scale } else { self.scale };
        window.output = Some(output);
        let surface = window.surface().clone();
        self.prefer_scale(&surface, scale);
    }

    /// The host hid a menu: the popup and every popup above it are done, topmost first.
    pub fn dismiss(&mut self, id: u32) {
        let mut chain = vec![id];
        let mut index = 0;
        while index < chain.len() {
            let parent = chain[index];
            chain.extend(
                self.windows
                    .values()
                    .filter(|window| window.parent() == Some(parent))
                    .map(|window| window.id),
            );
            index += 1;
        }
        for id in chain.into_iter().rev() {
            if let Some(Role::Popup { surface, .. }) = self.windows.get(&id).map(|window| &window.role) {
                surface.send_popup_done();
                let surface = surface.wl_surface().clone();
                self.forget(&surface);
            }
        }
    }

    pub fn clipboard_offer(&mut self, offer: wire::Offer) {
        if offer.types.is_empty() {
            clear_data_device_selection(&self.dh, &self.seat);
        } else {
            set_data_device_selection(&self.dh, &self.seat, offer.types, ());
        }
    }

    /// The host asks for the Linux clipboard: read it from the app that owns it, off the event loop.
    pub fn clipboard_request(&mut self, serial: u64, request: wire::Request) {
        let Ok((reader, writer)) = rustix::pipe::pipe() else {
            return;
        };
        if request_data_device_client_selection(&self.seat, request.mime.clone(), writer).is_err() {
            if let Some(host) = find(&mut self.hosts, serial) {
                wire::clipboard_data(host.out(), &request.mime, &[]);
            }
            return;
        }
        let (sender, channel) = smithay::reexports::calloop::channel::channel();
        std::thread::spawn(move || {
            let mut data = Vec::new();
            let mut file = std::fs::File::from(reader);
            let _ = std::io::Read::read_to_end(&mut file, &mut data);
            let _ = sender.send(data);
        });
        let mime = request.mime;
        let inserted = self.handle.insert_source(channel, move |event, _, session| {
            if let smithay::reexports::calloop::channel::Event::Msg(data) = event {
                if let Some(host) = find(&mut session.hosts, serial) {
                    wire::clipboard_data(host.out(), &mime, &data);
                    host.flush();
                }
            }
        });
        if inserted.is_err() {
            if let Some(host) = find(&mut self.hosts, serial) {
                wire::clipboard_data(host.out(), "", &[]);
            }
        }
    }

    /// The host's answer to the oldest paste waiting for it.
    pub fn clipboard_data(&mut self, data: Vec<u8>) {
        if let Some(fd) = self.pastes.pop_front() {
            std::thread::spawn(move || {
                let mut file = std::fs::File::from(fd);
                let _ = std::io::Write::write_all(&mut file, &data);
            });
        }
    }

    /// A client connected through the X11 bridge or the Wayland socket.
    pub fn add_client(&mut self, stream: std::os::unix::net::UnixStream, state: ClientState) -> Option<Client> {
        self.dh.insert_client(stream, Arc::new(state)).ok()
    }

    pub fn popup_grab(&mut self, surface: PopupSurface, serial: Serial) {
        let kind = PopupKind::Xdg(surface.clone());
        let Ok(root) = find_popup_root_surface(&kind) else {
            return;
        };
        let Ok(mut grab) = self.popups.grab_popup(root, kind, &self.seat, serial) else {
            return;
        };
        if let Some(id) = self.ids.get(surface.wl_surface()).copied() {
            if let Some(Role::Popup { grab, .. }) = self.windows.get_mut(&id).map(|window| &mut window.role) {
                *grab = true;
            }
        }
        let keyboard = self.seat.get_keyboard().unwrap();
        let pointer = self.seat.get_pointer().unwrap();
        if keyboard.is_grabbed()
            && !(keyboard.has_grab(serial) || keyboard.has_grab(grab.previous_serial().unwrap_or(serial)))
        {
            grab.ungrab(smithay::desktop::PopupUngrabStrategy::All);
            return;
        }
        keyboard.set_focus(self, grab.current_grab(), serial);
        keyboard.set_grab(self, PopupKeyboardGrab::new(&grab), serial);
        pointer.set_grab(self, PopupPointerGrab::new(&grab), serial, Focus::Keep);
    }

    fn state_request(&mut self, toplevel: &ToplevelSurface, state: &'static str) {
        let Some(id) = self.ids.get(toplevel.wl_surface()).copied() else {
            return;
        };
        let owner = self.owner_of(id);
        if let Some(host) = find(&mut self.hosts, owner) {
            wire::json(host.out(), wire::kind::STATE_REQUEST, id, &wire::StateRequest { state });
        }
    }
}

impl BufferHandler for Session {
    fn buffer_destroyed(&mut self, buffer: &WlBuffer) {
        if let Ok(dmabuf) = get_dmabuf(buffer) {
            self.dmabuf_pixels.remove(&dmabuf.weak());
        }
    }
}

impl DmabufHandler for Session {
    fn dmabuf_state(&mut self) -> &mut DmabufState {
        &mut self.dmabuf_state
    }

    fn dmabuf_imported(&mut self, _global: &DmabufGlobal, dmabuf: Dmabuf, notifier: ImportNotifier) {
        if dmabuf.num_planes() != 1 {
            notifier.failed();
            return;
        }
        match dmabuf.map_plane(0, DmabufMappingMode::READ) {
            Ok(mapping) => {
                self.dmabuf_pixels.insert(dmabuf.weak(), mapping);
            },
            // A buffer created with create_immed cannot fail without killing the client, so it is taken and drawn as
            // nothing.
            Err(error) => tracing::warn!("dmabuf {}x{} not mappable: {error:?}", dmabuf.width(), dmabuf.height()),
        }
        let _ = notifier.successful::<Session>();
    }
}

/// zwp_linux_dmabuf_v1 for 32-bit LINEAR buffers only: GPU clients allocate them host-visible, so the compositor maps
/// them and reads them like shm.
fn linear_dmabufs(dh: &DisplayHandle) -> DmabufState {
    let mut state = DmabufState::new();
    let formats = [Fourcc::Argb8888, Fourcc::Xrgb8888, Fourcc::Abgr8888, Fourcc::Xbgr8888]
        .map(|code| DmabufFormat { code, modifier: Modifier::Linear });
    state.create_global::<Session>(dh, formats);
    state
}

/// A buffer's memory and layout, shm or a mapped dmabuf.
struct Pixels {
    pointer: usize,
    length: usize,
    offset: usize,
    stride: usize,
    height: usize,
    opaque: bool,
    rgba: bool,
}

fn pixels(buffer: &WlBuffer, dmabufs: &HashMap<WeakDmabuf, DmabufMapping>) -> Option<Pixels> {
    if let Ok(dmabuf) = get_dmabuf(buffer) {
        let mapping = dmabufs.get(&dmabuf.weak())?;
        let code = dmabuf.format().code;
        return Some(Pixels {
            pointer: mapping.ptr() as usize,
            length: mapping.length(),
            offset: 0,
            stride: dmabuf.strides().next()? as usize,
            height: dmabuf.height() as usize,
            opaque: matches!(code, Fourcc::Xrgb8888 | Fourcc::Xbgr8888),
            rgba: matches!(code, Fourcc::Abgr8888 | Fourcc::Xbgr8888),
        });
    }
    shm::with_buffer_contents(buffer, |pointer, length, data| Pixels {
        pointer: pointer as usize,
        length,
        offset: data.offset as usize,
        stride: data.stride as usize,
        height: data.height as usize,
        opaque: data.format == Format::Xrgb8888,
        rgba: false,
    })
    .ok()
}

impl CompositorHandler for Session {
    fn compositor_state(&mut self) -> &mut CompositorState {
        &mut self.compositor_state
    }

    fn client_compositor_state<'a>(&self, client: &'a Client) -> &'a CompositorClientState {
        &client.get_data::<ClientState>().unwrap().compositor_state
    }

    fn commit(&mut self, surface: &WlSurface) {
        on_commit_buffer_handler::<Self>(surface);
        self.popups.commit(surface);
        if let CursorImageStatus::Surface(cursor) = &self.cursor {
            if cursor == surface {
                let cursor = self.cursor.clone();
                self.send_cursor(&cursor);
                return;
            }
        }
        let Some(id) = self.window_of(surface) else { return };
        let Some(window) = self.windows.get_mut(&id) else {
            return;
        };
        let initial = match &window.role {
            Role::Toplevel(toplevel) if !toplevel.is_initial_configure_sent() => {
                toplevel.send_configure();
                true
            },
            Role::Popup { surface, .. } if !surface.is_initial_configure_sent() => {
                surface.send_configure().ok();
                true
            },
            _ => false,
        };
        if initial {
            return;
        }
        let mapped = compositor::with_states(window.surface(), |states| {
            states
                .data_map
                .get::<RendererSurfaceStateUserData>()
                .is_some_and(|data| data.lock().unwrap().buffer().is_some())
        });
        if mapped {
            window.committed = true;
        } else if window.shown.is_some() {
            self.unmap(id);
        }
    }
}

impl XdgShellHandler for Session {
    fn xdg_shell_state(&mut self) -> &mut XdgShellState {
        &mut self.xdg_shell_state
    }

    fn new_toplevel(&mut self, toplevel: ToplevelSurface) {
        self.new_window(Role::Toplevel(toplevel));
    }

    fn new_popup(&mut self, surface: PopupSurface, positioner: PositionerState) {
        let parent = surface
            .get_parent_surface()
            .and_then(|parent| self.ids.get(&parent).copied());
        let Some(parent) = parent else {
            surface.send_popup_done();
            return;
        };
        let (parent_buffer, toplevel) = self.origin(parent);
        let usable = self
            .windows
            .get(&toplevel)
            .and_then(|window| window.output.as_ref())
            .map(|output| output.usable);
        let parent_geometry = Self::geometry_origin(self.windows[&parent].surface());
        let placed = windows::place_popup(positioner, usable, parent_buffer, parent_geometry);
        surface.with_pending_state(|state| {
            state.geometry = placed;
            state.positioner = positioner;
        });
        self.popups.track_popup(PopupKind::Xdg(surface.clone())).ok();
        self.new_window(Role::Popup {
            surface,
            parent,
            grab: false,
            placed,
        });
    }

    fn grab(&mut self, surface: PopupSurface, _seat: WlSeat, serial: Serial) {
        self.popup_grab(surface, serial);
    }

    fn reposition_request(&mut self, surface: PopupSurface, positioner: PositionerState, token: u32) {
        let Some(id) = self.ids.get(surface.wl_surface()).copied() else {
            return;
        };
        let Some(parent) = self.windows[&id].parent() else {
            return;
        };
        let (parent_buffer, toplevel) = self.origin(parent);
        let usable = self
            .windows
            .get(&toplevel)
            .and_then(|window| window.output.as_ref())
            .map(|output| output.usable);
        let parent_geometry = Self::geometry_origin(self.windows[&parent].surface());
        let placed = windows::place_popup(positioner, usable, parent_buffer, parent_geometry);
        surface.with_pending_state(|state| {
            state.geometry = placed;
            state.positioner = positioner;
        });
        surface.send_repositioned(token);
        surface.send_pending_configure().ok();
        if let Some(window) = self.windows.get_mut(&id) {
            if let Role::Popup { placed: kept, .. } = &mut window.role {
                *kept = placed;
            }
            window.committed = true;
        }
    }

    fn move_request(&mut self, surface: ToplevelSurface, _seat: WlSeat, _serial: Serial) {
        let Some(id) = self.ids.get(surface.wl_surface()).copied() else {
            return;
        };
        let owner = self.owner_of(id);
        if let Some(host) = find(&mut self.hosts, owner) {
            wire::empty(host.out(), wire::kind::MOVE_REQUEST, id);
            host.flush();
        }
    }

    fn resize_request(
        &mut self,
        surface: ToplevelSurface,
        _seat: WlSeat,
        _serial: Serial,
        edges: xdg_toplevel::ResizeEdge,
    ) {
        let Some(id) = self.ids.get(surface.wl_surface()).copied() else {
            return;
        };
        let edges = match edges {
            xdg_toplevel::ResizeEdge::Top => "top",
            xdg_toplevel::ResizeEdge::Bottom => "bottom",
            xdg_toplevel::ResizeEdge::Left => "left",
            xdg_toplevel::ResizeEdge::Right => "right",
            xdg_toplevel::ResizeEdge::TopLeft => "top-left",
            xdg_toplevel::ResizeEdge::TopRight => "top-right",
            xdg_toplevel::ResizeEdge::BottomLeft => "bottom-left",
            _ => "bottom-right",
        };
        let owner = self.owner_of(id);
        if let Some(host) = find(&mut self.hosts, owner) {
            wire::json(host.out(), wire::kind::RESIZE_REQUEST, id, &wire::Edges { edges });
        }
    }

    fn maximize_request(&mut self, surface: ToplevelSurface) {
        if !surface.is_initial_configure_sent() {
            surface.with_pending_state(|state| state.states.set(xdg_toplevel::State::Maximized));
        }
        self.state_request(&surface, "maximized");
    }

    fn unmaximize_request(&mut self, surface: ToplevelSurface) {
        self.state_request(&surface, "unmaximized");
    }

    fn fullscreen_request(&mut self, surface: ToplevelSurface, _output: Option<WlOutput>) {
        if !surface.is_initial_configure_sent() {
            surface.with_pending_state(|state| state.states.set(xdg_toplevel::State::Fullscreen));
        }
        self.state_request(&surface, "fullscreen");
    }

    fn unfullscreen_request(&mut self, surface: ToplevelSurface) {
        self.state_request(&surface, "unfullscreen");
    }

    fn minimize_request(&mut self, surface: ToplevelSurface) {
        self.state_request(&surface, "minimized");
    }

    fn toplevel_destroyed(&mut self, surface: ToplevelSurface) {
        self.forget(surface.wl_surface());
    }

    fn popup_destroyed(&mut self, surface: PopupSurface) {
        self.forget(surface.wl_surface());
    }

    fn title_changed(&mut self, surface: ToplevelSurface) {
        if let Some(window) = self
            .ids
            .get(surface.wl_surface())
            .and_then(|id| self.windows.get_mut(id))
        {
            window.committed = true;
        }
    }

    fn app_id_changed(&mut self, surface: ToplevelSurface) {
        self.title_changed(surface);
    }

    fn parent_changed(&mut self, surface: ToplevelSurface) {
        self.title_changed(surface);
    }
}

impl XdgDecorationHandler for Session {
    fn new_decoration(&mut self, toplevel: ToplevelSurface) {
        toplevel.with_pending_state(|state| state.decoration_mode = Some(DecorationMode::ServerSide));
        if toplevel.is_initial_configure_sent() {
            toplevel.send_pending_configure();
        }
    }

    fn request_mode(&mut self, toplevel: ToplevelSurface, mode: DecorationMode) {
        toplevel.with_pending_state(|state| state.decoration_mode = Some(mode));
        if toplevel.is_initial_configure_sent() {
            toplevel.send_pending_configure();
        }
    }

    fn unset_mode(&mut self, toplevel: ToplevelSurface) {
        self.new_decoration(toplevel);
    }
}

impl ShmHandler for Session {
    fn shm_state(&self) -> &ShmState {
        &self.shm_state
    }
}

impl SeatHandler for Session {
    type KeyboardFocus = WlSurface;
    type PointerFocus = WlSurface;
    type TouchFocus = WlSurface;

    fn seat_state(&mut self) -> &mut SeatState<Self> {
        &mut self.seat_state
    }

    fn cursor_image(&mut self, _seat: &Seat<Self>, image: CursorImageStatus) {
        self.cursor = image.clone();
        self.send_cursor(&image);
    }

    fn focus_changed(&mut self, _seat: &Seat<Self>, focused: Option<&WlSurface>) {
        let client = focused.and_then(|surface| self.dh.get_client(surface.id()).ok());
        smithay::wayland::selection::data_device::set_data_device_focus(&self.dh, &self.seat, client);
        self.move_text_focus(focused);
    }
}

impl SelectionHandler for Session {
    type SelectionUserData = ();

    fn new_selection(&mut self, target: SelectionTarget, source: Option<SelectionSource>, _seat: Seat<Self>) {
        if target != SelectionTarget::Clipboard {
            return;
        }
        let types = source.map(|source| source.mime_types()).unwrap_or_default();
        for host in &mut self.hosts {
            wire::json(
                host.out(),
                wire::kind::CLIPBOARD_OFFER,
                0,
                &wire::Offer { types: types.clone() },
            );
        }
    }

    fn send_selection(&mut self, target: SelectionTarget, mime: String, fd: OwnedFd, _seat: Seat<Self>, _data: &()) {
        if target != SelectionTarget::Clipboard {
            return;
        }
        let Some(host) = self.hosts.iter_mut().find(|host| !host.closed) else {
            return;
        };
        wire::json(host.out(), wire::kind::CLIPBOARD_REQUEST, 0, &wire::Request { mime });
        self.pastes.push_back(fd);
    }
}

impl DataDeviceHandler for Session {
    fn data_device_state(&self) -> &DataDeviceState {
        &self.data_device_state
    }
}

impl ClientDndGrabHandler for Session {}
impl OutputHandler for Session {}
impl smithay::wayland::tablet_manager::TabletSeatHandler for Session {}
impl FractionalScaleHandler for Session {
    fn new_fractional_scale(&mut self, surface: WlSurface) {
        let scale = self.scale;
        compositor::with_states(&surface, |states| {
            with_fractional_scale(states, |fractional| fractional.set_preferred_scale(scale));
        });
    }
}

impl XdgActivationHandler for Session {
    fn activation_state(&mut self) -> &mut XdgActivationState {
        &mut self.activation_state
    }

    fn request_activation(&mut self, _token: XdgActivationToken, _data: XdgActivationTokenData, _surface: WlSurface) {}
}

smithay::delegate_compositor!(Session);
smithay::delegate_xdg_shell!(Session);
smithay::delegate_xdg_decoration!(Session);
smithay::delegate_shm!(Session);
smithay::delegate_dmabuf!(Session);
smithay::delegate_seat!(Session);
smithay::delegate_data_device!(Session);
smithay::delegate_output!(Session);
smithay::delegate_viewporter!(Session);
smithay::delegate_fractional_scale!(Session);
smithay::delegate_cursor_shape!(Session);
smithay::delegate_xdg_activation!(Session);

pub fn find(hosts: &mut [Host], serial: u64) -> Option<&mut Host> {
    hosts.iter_mut().find(|host| host.serial == serial && !host.closed)
}
