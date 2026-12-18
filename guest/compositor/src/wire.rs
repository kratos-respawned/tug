//! The window protocol between this compositor and the Mac window host, as `docs/window-protocol.md` defines it.

use std::collections::BTreeMap;

use serde::Deserialize;
use serde::Serialize;

pub const HEADER: usize = 12;
pub const MAX_LENGTH: usize = 128 << 20;
pub const VERSION: u32 = 1;

pub mod kind {
    pub const HELLO: u16 = 1;
    pub const CLIPBOARD_OFFER: u16 = 2;
    pub const CLIPBOARD_REQUEST: u16 = 3;
    pub const CLIPBOARD_DATA: u16 = 4;
    pub const TOPLEVEL: u16 = 16;
    pub const POPUP: u16 = 17;
    pub const UPDATE: u16 = 18;
    pub const REMOVE: u16 = 19;
    pub const FRAME: u16 = 20;
    pub const CURSOR: u16 = 21;
    pub const CURSOR_IMAGE: u16 = 22;
    pub const MOVE_REQUEST: u16 = 23;
    pub const RESIZE_REQUEST: u16 = 24;
    pub const STATE_REQUEST: u16 = 25;
    pub const BYE: u16 = 26;
    pub const TEXT_INPUT: u16 = 27;
    pub const DRAG_STATUS: u16 = 28;
    pub const CONFIGURE: u16 = 48;
    pub const CLOSE: u16 = 49;
    pub const FOCUS: u16 = 50;
    pub const POINTER_MOTION: u16 = 51;
    pub const POINTER_BUTTON: u16 = 52;
    pub const POINTER_AXIS: u16 = 53;
    pub const POINTER_LEAVE: u16 = 54;
    pub const KEY: u16 = 55;
    pub const MODIFIERS: u16 = 56;
    pub const FRAME_DONE: u16 = 57;
    pub const OUTPUT: u16 = 58;
    pub const POPUP_DISMISS: u16 = 59;
    pub const TEXT_COMMIT: u16 = 60;
    pub const TEXT_PREEDIT: u16 = 61;
    pub const DRAG_ENTER: u16 = 62;
    pub const DRAG_MOTION: u16 = 63;
    pub const DRAG_LEAVE: u16 = 64;
    pub const DROP: u16 = 65;
    pub const PINCH: u16 = 66;
}

pub const SCALE_UNIT: f64 = 120.0;
const ENCODING_RAW: u16 = 0;
const ENCODING_LZ4: u16 = 1;
const ENCODING_SHARED: u16 = 2;
const OPTION_OPAQUE: u16 = 1;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Rect {
    pub height: i32,
    pub width: i32,
    pub x: i32,
    pub y: i32,
}

impl Rect {
    pub fn new(x: i32, y: i32, width: i32, height: i32) -> Self {
        Self { height, width, x, y }
    }
}

#[derive(Debug, Default, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Keyboard {
    pub layout: String,
    pub variant: String,
    pub repeat_delay: i32,
    pub repeat_rate: i32,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Screen {
    pub width: i32,
    pub height: i32,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct HostHello {
    pub version: u32,
    pub session: String,
    pub scale: f64,
    pub screen: Screen,
    pub keyboard: Keyboard,
    #[serde(rename = "sharedFrames")]
    pub shared_frames: bool,
    pub claim: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GuestHello<'a> {
    pub app_id: &'a str,
    pub name: &'a str,
    pub session: &'a str,
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub shared_frames: bool,
    pub version: u32,
}

/// The fields of `toplevel` and `update`: a `toplevel` carries all of them, an `update` only the changed ones.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Toplevel {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub app_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub decoration: Option<&'static str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub geometry: Option<Rect>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub max_height: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub max_width: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub min_height: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub min_width: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub parent: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub states: Option<Vec<&'static str>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
}

impl Toplevel {
    /// The fields of `self` that differ from `before`.
    pub fn changes_from(&self, before: &Toplevel) -> Toplevel {
        fn changed<T: Clone + PartialEq>(now: &Option<T>, before: &Option<T>) -> Option<T> {
            if now != before { now.clone() } else { None }
        }
        Toplevel {
            app_id: changed(&self.app_id, &before.app_id),
            decoration: changed(&self.decoration, &before.decoration),
            geometry: changed(&self.geometry, &before.geometry),
            max_height: changed(&self.max_height, &before.max_height),
            max_width: changed(&self.max_width, &before.max_width),
            min_height: changed(&self.min_height, &before.min_height),
            min_width: changed(&self.min_width, &before.min_width),
            parent: changed(&self.parent, &before.parent),
            states: changed(&self.states, &before.states),
            title: changed(&self.title, &before.title),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub struct Popup {
    pub grab: bool,
    pub height: i32,
    pub parent: u32,
    pub width: i32,
    pub x: i32,
    pub y: i32,
}

#[derive(Serialize)]
pub struct Reason<'a> {
    pub reason: &'a str,
}

#[derive(Serialize)]
pub struct Shape<'a> {
    pub shape: &'a str,
}

#[derive(Serialize)]
pub struct Edges<'a> {
    pub edges: &'a str,
}

#[derive(Serialize)]
pub struct StateRequest<'a> {
    pub state: &'a str,
}

#[derive(Serialize)]
pub struct Empty {}

#[derive(Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Offer {
    pub types: Vec<String>,
}

#[derive(Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Request {
    #[serde(rename = "type")]
    pub mime: String,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Configure {
    pub width: i32,
    pub height: i32,
    pub states: Vec<String>,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Focus {
    pub focused: bool,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Motion {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Button {
    pub button: u32,
    pub pressed: bool,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Axis {
    pub dx: f64,
    pub dy: f64,
    pub steps_x: i32,
    pub steps_y: i32,
    pub source: String,
    pub momentum: bool,
    pub stop: bool,
}

/// A trackpad pinch: each event scales the gap between the fingers by `1 + magnification`.
#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Pinch {
    pub magnification: f64,
    pub end: bool,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Key {
    pub key: u32,
    pub pressed: bool,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Modifiers {
    pub shift: bool,
    pub control: bool,
    pub alt: bool,
    #[serde(rename = "super")]
    pub logo: bool,
    pub caps_lock: bool,
}

/// Where the focused client edits text, so the host can place its input method's candidate window there.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize)]
pub struct TextInput {
    pub cursor: Rect,
    pub enabled: bool,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct TextCommit {
    pub text: String,
    /// Text just before the cursor that the commit replaces.
    pub replace: String,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct TextPreedit {
    pub text: String,
    pub cursor_begin: i32,
    pub cursor_end: i32,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct DragEnter {
    pub x: f64,
    pub y: f64,
    /// Each offered MIME type with its data.
    pub data: BTreeMap<String, String>,
}

#[derive(Serialize)]
pub struct DragStatus {
    pub accepted: bool,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Output {
    pub scale: f64,
    pub usable: Rect,
}

/// A message from the host.
#[derive(Debug)]
pub enum Incoming {
    ClipboardOffer(Offer),
    ClipboardRequest(Request),
    ClipboardData(Vec<u8>),
    Configure(u32, Configure),
    Close(u32),
    Focus(u32, Focus),
    PointerMotion(u32, Motion),
    PointerButton(Button),
    PointerAxis(Axis),
    Pinch(Pinch),
    PointerLeave,
    Key(u32, Key),
    Modifiers(Modifiers),
    FrameDone(u32),
    Output(u32, Output),
    PopupDismiss(u32),
    TextCommit(TextCommit),
    TextPreedit(TextPreedit),
    DragEnter(u32, DragEnter),
    DragMotion(u32, Motion),
    DragLeave,
    Drop,
}

#[derive(Debug)]
pub struct ProtocolError(pub String);

/// The length, type and surface of the message at the start of `bytes`, once its header has arrived.
pub fn header(bytes: &[u8]) -> Result<Option<(usize, u16, u32)>, ProtocolError> {
    if bytes.len() < HEADER {
        return Ok(None);
    }
    let length = u32::from_le_bytes(bytes[0..4].try_into().unwrap()) as usize;
    if length > MAX_LENGTH {
        return Err(ProtocolError(format!("message of {length} bytes")));
    }
    let kind = u16::from_le_bytes(bytes[4..6].try_into().unwrap());
    let surface = u32::from_le_bytes(bytes[8..12].try_into().unwrap());
    Ok(Some((length, kind, surface)))
}

/// One host message, or `None` for a type this side skips.
pub fn decode(kind: u16, surface: u32, payload: &[u8]) -> Result<Option<Incoming>, ProtocolError> {
    fn json<'a, T: Deserialize<'a>>(payload: &'a [u8]) -> Result<T, ProtocolError> {
        serde_json::from_slice(payload).map_err(|error| ProtocolError(error.to_string()))
    }
    Ok(Some(match kind {
        kind::CLIPBOARD_OFFER => Incoming::ClipboardOffer(json(payload)?),
        kind::CLIPBOARD_REQUEST => Incoming::ClipboardRequest(json(payload)?),
        kind::CLIPBOARD_DATA => {
            let end = payload
                .iter()
                .position(|&byte| byte == 0)
                .ok_or_else(|| ProtocolError("clipboard data without a type".into()))?;
            Incoming::ClipboardData(payload[end + 1..].to_vec())
        },
        kind::CONFIGURE => Incoming::Configure(surface, json(payload)?),
        kind::CLOSE => Incoming::Close(surface),
        kind::FOCUS => Incoming::Focus(surface, json(payload)?),
        kind::POINTER_MOTION => Incoming::PointerMotion(surface, json(payload)?),
        kind::POINTER_BUTTON => Incoming::PointerButton(json(payload)?),
        kind::POINTER_AXIS => Incoming::PointerAxis(json(payload)?),
        kind::POINTER_LEAVE => Incoming::PointerLeave,
        kind::KEY => Incoming::Key(surface, json(payload)?),
        kind::MODIFIERS => Incoming::Modifiers(json(payload)?),
        kind::FRAME_DONE => Incoming::FrameDone(surface),
        kind::OUTPUT => Incoming::Output(surface, json(payload)?),
        kind::POPUP_DISMISS => Incoming::PopupDismiss(surface),
        kind::TEXT_COMMIT => Incoming::TextCommit(json(payload)?),
        kind::TEXT_PREEDIT => Incoming::TextPreedit(json(payload)?),
        kind::DRAG_ENTER => Incoming::DragEnter(surface, json(payload)?),
        kind::DRAG_MOTION => Incoming::DragMotion(surface, json(payload)?),
        kind::DRAG_LEAVE => Incoming::DragLeave,
        kind::DROP => Incoming::Drop,
        kind::PINCH => Incoming::Pinch(json(payload)?),
        _ => return Ok(None),
    }))
}

fn put_header(out: &mut Vec<u8>, length: usize, kind: u16, surface: u32) {
    out.extend_from_slice(&(length as u32).to_le_bytes());
    out.extend_from_slice(&kind.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes());
    out.extend_from_slice(&surface.to_le_bytes());
}

pub fn json(out: &mut Vec<u8>, kind: u16, surface: u32, message: &impl Serialize) {
    let payload = serde_json::to_vec(message).expect("protocol messages always serialize");
    put_header(out, payload.len(), kind, surface);
    out.extend_from_slice(&payload);
}

pub fn empty(out: &mut Vec<u8>, kind: u16, surface: u32) {
    json(out, kind, surface, &Empty {});
}

pub fn clipboard_data(out: &mut Vec<u8>, mime: &str, data: &[u8]) {
    put_header(out, mime.len() + 1 + data.len(), kind::CLIPBOARD_DATA, 0);
    out.extend_from_slice(mime.as_bytes());
    out.push(0);
    out.extend_from_slice(data);
}

/// Pixel rows of one buffer: size in pixels, scale in 120ths.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Buffer {
    pub width: u32,
    pub height: u32,
    pub scale: u32,
    pub opaque: bool,
}

/// A `frame` of the damage rectangles `rects`, whose pixels are `pixels` in rectangle order. LZ4 is tried when
/// `packed` is given, as room to compress into, and used when it saves at least an eighth; the answer is whether
/// it was.
pub fn frame(
    out: &mut Vec<u8>,
    surface: u32,
    buffer: Buffer,
    rects: &[Rect],
    pixels: &[u8],
    packed: Option<&mut Vec<u8>>,
) -> bool {
    let start = out.len();
    let encoding_at = frame_fields(out, surface, buffer, rects, ENCODING_RAW);
    let compressed = packed.and_then(|packed| {
        let room = lz4_flex::block::get_maximum_output_size(pixels.len());
        if packed.len() < room {
            packed.resize(room, 0);
        }
        let size = lz4_flex::block::compress_into(pixels, packed).ok()?;
        (size <= pixels.len() - pixels.len() / 8).then(|| &packed[..size])
    });
    match compressed {
        Some(block) => {
            out.extend_from_slice(block);
            out[encoding_at..encoding_at + 2].copy_from_slice(&ENCODING_LZ4.to_le_bytes());
        },
        None => out.extend_from_slice(pixels),
    }
    let length = (out.len() - start - HEADER) as u32;
    out[start..start + 4].copy_from_slice(&length.to_le_bytes());
    compressed.is_some()
}

/// A `frame` whose pixels are already in the window's canvas file: only the damage rectangles cross.
pub fn shared_frame(out: &mut Vec<u8>, surface: u32, buffer: Buffer, rects: &[Rect]) {
    let start = out.len();
    frame_fields(out, surface, buffer, rects, ENCODING_SHARED);
    let length = (out.len() - start - HEADER) as u32;
    out[start..start + 4].copy_from_slice(&length.to_le_bytes());
}

/// The header and fixed fields of a `frame`, its length still 0; the answer is where the encoding is.
fn frame_fields(out: &mut Vec<u8>, surface: u32, buffer: Buffer, rects: &[Rect], encoding: u16) -> usize {
    put_header(out, 0, kind::FRAME, surface);
    out.extend_from_slice(&buffer.width.to_le_bytes());
    out.extend_from_slice(&buffer.height.to_le_bytes());
    out.extend_from_slice(&buffer.scale.to_le_bytes());
    let encoding_at = out.len();
    out.extend_from_slice(&encoding.to_le_bytes());
    let options = if buffer.opaque { OPTION_OPAQUE } else { 0 };
    out.extend_from_slice(&options.to_le_bytes());
    out.extend_from_slice(&(rects.len() as u32).to_le_bytes());
    let pixel_bytes: i32 = rects.iter().map(|rect| rect.width * rect.height * 4).sum();
    out.extend_from_slice(&(pixel_bytes as u32).to_le_bytes());
    for rect in rects {
        for value in [rect.x, rect.y, rect.width, rect.height] {
            out.extend_from_slice(&(value as u32).to_le_bytes());
        }
    }
    encoding_at
}

pub fn cursor_image(out: &mut Vec<u8>, surface: u32, buffer: Buffer, hot: (i32, i32), pixels: &[u8]) {
    put_header(out, 20 + pixels.len(), kind::CURSOR_IMAGE, surface);
    for value in [buffer.width, buffer.height, hot.0 as u32, hot.1 as u32, buffer.scale] {
        out.extend_from_slice(&value.to_le_bytes());
    }
    out.extend_from_slice(pixels);
}

#[cfg(test)]
mod tests {
    use super::*;

    const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../Tests/tugappTests/Fixtures");

    fn fixture(name: &str) -> Vec<u8> {
        std::fs::read(format!("{FIXTURES}/{name}.bin")).unwrap_or_else(|error| panic!("{name}: {error}"))
    }

    fn encoded(write: impl FnOnce(&mut Vec<u8>)) -> Vec<u8> {
        let mut out = Vec::new();
        write(&mut out);
        out
    }

    #[test]
    fn guest_messages_match_the_host_fixtures_byte_for_byte() {
        let toplevel = Toplevel {
            app_id: Some("foot".into()),
            decoration: Some("client"),
            geometry: Some(Rect::new(24, 24, 800, 600)),
            max_height: Some(0),
            max_width: Some(0),
            min_height: Some(100),
            min_width: Some(200),
            parent: Some(0),
            states: Some(vec![]),
            title: Some("foot".into()),
        };
        let update = Toplevel {
            title: Some("~/src — foot".into()),
            ..Default::default()
        };
        let popup = Popup {
            grab: true,
            height: 120,
            parent: 7,
            width: 180,
            x: 40,
            y: 60,
        };
        let hello = GuestHello {
            app_id: "foot",
            name: "foot",
            session: "s1",
            shared_frames: false,
            version: 1,
        };
        let shared_hello = GuestHello {
            shared_frames: true,
            ..hello
        };
        let types = [
            "text/plain;charset=utf-8",
            "text/plain",
            "UTF8_STRING",
            "TEXT",
            "STRING",
        ];
        let offer = Offer {
            types: types.iter().map(|name| name.to_string()).collect(),
        };
        let request = Request { mime: types[0].into() };
        let cases: Vec<(&str, Vec<u8>)> = vec![
            ("guest-hello", encoded(|out| json(out, kind::HELLO, 0, &hello))),
            (
                "guest-hello-shared",
                encoded(|out| json(out, kind::HELLO, 0, &shared_hello)),
            ),
            ("toplevel", encoded(|out| json(out, kind::TOPLEVEL, 7, &toplevel))),
            ("update", encoded(|out| json(out, kind::UPDATE, 7, &update))),
            ("popup", encoded(|out| json(out, kind::POPUP, 9, &popup))),
            ("remove", encoded(|out| empty(out, kind::REMOVE, 9))),
            (
                "cursor",
                encoded(|out| json(out, kind::CURSOR, 7, &Shape { shape: "text" })),
            ),
            ("move-request", encoded(|out| empty(out, kind::MOVE_REQUEST, 7))),
            (
                "resize-request",
                encoded(|out| json(out, kind::RESIZE_REQUEST, 7, &Edges { edges: "bottom-right" })),
            ),
            (
                "state-request",
                encoded(|out| json(out, kind::STATE_REQUEST, 7, &StateRequest { state: "maximized" })),
            ),
            (
                "bye",
                encoded(|out| json(out, kind::BYE, 0, &Reason { reason: "exited" })),
            ),
            (
                "clipboard-offer",
                encoded(|out| json(out, kind::CLIPBOARD_OFFER, 0, &offer)),
            ),
            (
                "clipboard-request",
                encoded(|out| json(out, kind::CLIPBOARD_REQUEST, 0, &request)),
            ),
            (
                "clipboard-data",
                encoded(|out| clipboard_data(out, types[0], "Grüße, 東京 ✓".as_bytes())),
            ),
            (
                "text-input",
                encoded(|out| {
                    let text_input = TextInput {
                        cursor: Rect::new(120, 64, 2, 20),
                        enabled: true,
                    };
                    json(out, kind::TEXT_INPUT, 7, &text_input)
                }),
            ),
            (
                "drag-status",
                encoded(|out| json(out, kind::DRAG_STATUS, 0, &DragStatus { accepted: true })),
            ),
        ];
        for (name, bytes) in cases {
            assert_eq!(bytes, fixture(name), "{name}");
        }
    }

    #[test]
    fn frames_match_the_host_fixtures() {
        let mut pixels = Vec::new();
        for y in 0..2u8 {
            for x in 0..4u8 {
                pixels.extend_from_slice(&[x * 16, y * 16, 0x80, 0xff]);
            }
        }
        let small = Buffer {
            width: 4,
            height: 2,
            scale: 240,
            opaque: false,
        };
        let raw = encoded(|out| {
            frame(out, 7, small, &[Rect::new(0, 0, 4, 2)], &pixels, Some(&mut Vec::new()));
        });
        assert_eq!(raw, fixture("frame-raw"));

        let rects = [Rect::new(0, 0, 64, 32), Rect::new(8, 40, 16, 8)];
        let mut pixels = [0x20, 0x40, 0x60, 0xff].repeat(64 * 32);
        pixels.extend([0xff, 0x00, 0x00, 0xff].repeat(16 * 8));
        let large = Buffer {
            width: 64,
            height: 64,
            scale: 240,
            opaque: true,
        };
        let ours = encoded(|out| {
            frame(out, 7, large, &rects, &pixels, Some(&mut Vec::new()));
        });
        let theirs = fixture("frame-lz4");
        // Two LZ4 encoders need not write the same block for the same input, so the block is checked by what it
        // decodes to, and everything around it byte for byte.
        let data_at = HEADER + 24 + 16 * rects.len();
        assert_eq!(
            ours[4..data_at],
            theirs[4..data_at],
            "type, surface, buffer and rectangles"
        );
        for (who, message) in [("ours", &ours), ("theirs", &theirs)] {
            let length = u32::from_le_bytes(message[0..4].try_into().unwrap()) as usize;
            assert_eq!(length, message.len() - HEADER, "{who}: length");
            let decoded = lz4_flex::block::decompress(&message[data_at..], pixels.len()).unwrap();
            assert_eq!(decoded, pixels, "{who}: the LZ4 block decodes to the pixels");
        }

        let cursor = Buffer {
            width: 2,
            height: 2,
            scale: 120,
            opaque: false,
        };
        let image = encoded(|out| cursor_image(out, 7, cursor, (1, 1), &[0, 0, 0, 0xff].repeat(4)));
        assert_eq!(image, fixture("cursor-image"));

        let shared = encoded(|out| shared_frame(out, 7, large, &rects));
        assert_eq!(shared, fixture("frame-shared"));
    }

    #[test]
    fn host_messages_decode_from_the_host_fixtures() {
        let read = |name: &str| {
            let bytes = fixture(name);
            let (length, kind, surface) = header(&bytes).unwrap().unwrap();
            assert_eq!(length, bytes.len() - HEADER, "{name}");
            decode(kind, surface, &bytes[HEADER..]).unwrap().unwrap()
        };
        let bytes = fixture("host-hello");
        let hello: HostHello = serde_json::from_slice(&bytes[HEADER..]).unwrap();
        assert_eq!((hello.version, hello.session.as_str(), hello.scale), (1, "s1", 2.0));
        assert_eq!((hello.screen.width, hello.screen.height), (1512, 982));
        assert_eq!(
            (
                hello.keyboard.layout.as_str(),
                hello.keyboard.repeat_delay,
                hello.keyboard.repeat_rate
            ),
            ("us", 500, 30)
        );
        assert!(!hello.shared_frames);
        let bytes = fixture("host-hello-shared");
        let hello: HostHello = serde_json::from_slice(&bytes[HEADER..]).unwrap();
        assert!(hello.shared_frames);
        let Incoming::Configure(_, configure) = read("configure") else {
            panic!()
        };
        assert_eq!(
            (configure.width, configure.height, configure.states),
            (1200, 800, vec!["activated".to_string()])
        );
        let Incoming::PointerAxis(axis) = read("pointer-axis") else {
            panic!()
        };
        assert_eq!((axis.dy, axis.source.as_str()), (-12.5, "finger"));
        let Incoming::Modifiers(modifiers) = read("modifiers") else {
            panic!()
        };
        assert!(modifiers.control && !modifiers.logo);
        let Incoming::Output(_, output) = read("output") else {
            panic!()
        };
        assert_eq!((output.scale, output.usable), (2.0, Rect::new(-310, -120, 1512, 945)));
        let Incoming::ClipboardData(data) = read("clipboard-data") else {
            panic!()
        };
        assert_eq!(data, "Grüße, 東京 ✓".as_bytes());
        let Incoming::TextCommit(commit) = read("text-commit") else {
            panic!()
        };
        assert_eq!((commit.text.as_str(), commit.replace.as_str()), ("é", "e"));
        let Incoming::TextPreedit(preedit) = read("text-preedit") else {
            panic!()
        };
        assert_eq!(
            (preedit.text.as_str(), preedit.cursor_begin, preedit.cursor_end),
            ("かな", 6, 6)
        );
        let Incoming::DragEnter(7, enter) = read("drag-enter") else {
            panic!()
        };
        assert_eq!((enter.x, enter.y), (200.5, 150.0));
        assert_eq!(enter.data["text/uri-list"], "file:///Users/me/notes.txt\r\n");
        let Incoming::DragMotion(7, motion) = read("drag-motion") else {
            panic!()
        };
        assert_eq!((motion.x, motion.y), (210.0, 160.5));
        for name in [
            "drag-leave",
            "drop",
            "close",
            "focus",
            "pointer-motion",
            "pointer-button",
            "pointer-leave",
            "key",
            "frame-done",
            "popup-dismiss",
        ] {
            read(name);
        }
    }
}
