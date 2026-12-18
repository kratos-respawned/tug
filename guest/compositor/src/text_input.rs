//! `zwp_text_input_v3` with the Mac as the input method: what the host composes goes to the focused client, and the
//! client's cursor rectangle goes to the host, which shows its candidate window there.

use std::sync::Mutex;

use smithay::reexports::wayland_protocols::wp::text_input::zv3::server::zwp_text_input_manager_v3;
use smithay::reexports::wayland_protocols::wp::text_input::zv3::server::zwp_text_input_manager_v3::ZwpTextInputManagerV3;
use smithay::reexports::wayland_protocols::wp::text_input::zv3::server::zwp_text_input_v3;
use smithay::reexports::wayland_protocols::wp::text_input::zv3::server::zwp_text_input_v3::ZwpTextInputV3;
use smithay::reexports::wayland_server::Client;
use smithay::reexports::wayland_server::DataInit;
use smithay::reexports::wayland_server::Dispatch;
use smithay::reexports::wayland_server::DisplayHandle;
use smithay::reexports::wayland_server::GlobalDispatch;
use smithay::reexports::wayland_server::New;
use smithay::reexports::wayland_server::Resource;
use smithay::reexports::wayland_server::backend::ClientId;
use smithay::reexports::wayland_server::protocol::wl_surface::WlSurface;

use crate::session::Session;
use crate::wire;

const KEY_BACKSPACE: u32 = 14;

#[derive(Default)]
pub struct TextInputData(Mutex<TextInputState>);

#[derive(Default)]
struct TextInputState {
    enabled: bool,
    cursor: wire::Rect,
    /// The client says what surrounds its cursor, so replaced text can be deleted inside the protocol, in order with
    /// the commit. Others get BackSpace keys, which such clients (foot) handle in order.
    surrounding: bool,
    commits: u32,
    pending: Pending,
}

#[derive(Default)]
struct Pending {
    enable: Option<bool>,
    cursor: Option<wire::Rect>,
    surrounding: bool,
}

impl Session {
    pub fn create_text_input_global(dh: &DisplayHandle) {
        dh.create_global::<Session, ZwpTextInputManagerV3, _>(1, ());
    }

    /// Keyboard focus moved: the text inputs leave the old surface and enter the new one.
    pub fn move_text_focus(&mut self, focused: Option<&WlSurface>) {
        if self.text_focus.as_ref() == focused {
            return;
        }
        if let Some(old) = self.text_focus.take() {
            for input in self
                .text_inputs
                .iter()
                .filter(|input| input.id().same_client_as(&old.id()))
            {
                state(input).enabled = false;
                input.leave(&old);
            }
        }
        if let Some(new) = focused {
            for input in self
                .text_inputs
                .iter()
                .filter(|input| input.id().same_client_as(&new.id()))
            {
                input.enter(new);
            }
        }
        self.text_focus = focused.cloned();
        self.tell_host_text_input();
    }

    fn active_text_input(&self) -> Option<ZwpTextInputV3> {
        let focus = self.text_focus.as_ref()?;
        self.text_inputs
            .iter()
            .find(|input| input.id().same_client_as(&focus.id()) && state(input).enabled)
            .cloned()
    }

    /// Sends `text_input` when the focused window or its text input changed since the host last heard.
    pub fn tell_host_text_input(&mut self) {
        let id = self
            .text_focus
            .as_ref()
            .and_then(|focus| self.window_of(focus))
            .unwrap_or(0);
        let now = self
            .active_text_input()
            .map(|input| wire::TextInput {
                cursor: state(&input).cursor,
                enabled: true,
            })
            .unwrap_or_default();
        if self.text_shown == Some((id, now)) {
            return;
        }
        let owner = self.windows.get(&id).map_or(0, |window| window.owner);
        if let Some(host) = crate::session::find(&mut self.hosts, owner) {
            wire::json(host.out(), wire::kind::TEXT_INPUT, id, &now);
            self.text_shown = Some((id, now));
        }
    }

    pub fn text_commit(&mut self, commit: wire::TextCommit) {
        let Some(input) = self.active_text_input() else { return };
        let (surrounding, commits) = {
            let state = state(&input);
            (state.surrounding, state.commits)
        };
        if surrounding {
            if !commit.replace.is_empty() {
                input.delete_surrounding_text(commit.replace.len() as u32, 0);
            }
        } else {
            for _ in commit.replace.chars() {
                self.press(KEY_BACKSPACE, true);
                self.press(KEY_BACKSPACE, false);
            }
        }
        if !commit.text.is_empty() {
            input.commit_string(Some(commit.text));
        }
        input.done(commits);
    }

    pub fn text_preedit(&mut self, preedit: wire::TextPreedit) {
        let Some(input) = self.active_text_input() else { return };
        let commits = state(&input).commits;
        let text = (!preedit.text.is_empty()).then_some(preedit.text);
        input.preedit_string(text, preedit.cursor_begin, preedit.cursor_end);
        input.done(commits);
    }
}

fn state(input: &ZwpTextInputV3) -> std::sync::MutexGuard<'_, TextInputState> {
    input.data::<TextInputData>().unwrap().0.lock().unwrap()
}

impl GlobalDispatch<ZwpTextInputManagerV3, ()> for Session {
    fn bind(
        _: &mut Self,
        _: &DisplayHandle,
        _: &Client,
        resource: New<ZwpTextInputManagerV3>,
        _: &(),
        data_init: &mut DataInit<'_, Self>,
    ) {
        data_init.init(resource, ());
    }
}

impl Dispatch<ZwpTextInputManagerV3, ()> for Session {
    fn request(
        session: &mut Self,
        _: &Client,
        _: &ZwpTextInputManagerV3,
        request: zwp_text_input_manager_v3::Request,
        _: &(),
        _: &DisplayHandle,
        data_init: &mut DataInit<'_, Self>,
    ) {
        if let zwp_text_input_manager_v3::Request::GetTextInput { id, .. } = request {
            let input = data_init.init(id, TextInputData::default());
            if let Some(focus) = session
                .text_focus
                .as_ref()
                .filter(|focus| focus.id().same_client_as(&input.id()))
            {
                input.enter(focus);
            }
            session.text_inputs.push(input);
        }
    }
}

impl Dispatch<ZwpTextInputV3, TextInputData> for Session {
    fn request(
        session: &mut Self,
        _: &Client,
        _: &ZwpTextInputV3,
        request: zwp_text_input_v3::Request,
        data: &TextInputData,
        _: &DisplayHandle,
        _: &mut DataInit<'_, Self>,
    ) {
        let mut state = data.0.lock().unwrap();
        match request {
            zwp_text_input_v3::Request::Enable => state.pending.enable = Some(true),
            zwp_text_input_v3::Request::Disable => state.pending.enable = Some(false),
            zwp_text_input_v3::Request::SetCursorRectangle { x, y, width, height } => {
                state.pending.cursor = Some(wire::Rect::new(x, y, width, height))
            },
            zwp_text_input_v3::Request::SetSurroundingText { .. } => state.pending.surrounding = true,
            zwp_text_input_v3::Request::Commit => {
                state.commits = state.commits.wrapping_add(1);
                let pending = std::mem::take(&mut state.pending);
                if let Some(enable) = pending.enable {
                    state.enabled = enable;
                    state.cursor = wire::Rect::default();
                    state.surrounding = false;
                }
                state.cursor = pending.cursor.unwrap_or(state.cursor);
                state.surrounding |= pending.surrounding;
                drop(state);
                session.tell_host_text_input();
            },
            _ => {},
        }
    }

    fn destroyed(session: &mut Self, _: ClientId, input: &ZwpTextInputV3, _: &TextInputData) {
        session.text_inputs.retain(|kept| kept != input);
        session.tell_host_text_input();
    }
}
