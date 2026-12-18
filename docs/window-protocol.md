# Tug window protocol, version 1

The protocol between the guest compositor (`tug-compositor`, one per app session in the VM) and the Mac window host (`tugapp`, one process per session). It makes section 3.3 of `research/linux-gui-plan.md` exact. The last section lists the agent requests `tugd` sends to the guest agent about GUI sessions.

This document only grows. Every change after the first version is an addition, listed with its date and reason under "Changes" at the bottom.

## Transport

- The guest agent listens on vsock port 1025. libkrun maps that port to the Unix socket `~/.tug/run/gui.sock` on the Mac (`$TUG_HOME/run/gui.sock` when `TUG_HOME` is set). The host connects; the guest never connects out.
- One connection per session. Several sessions share the port; the host's `hello` names the session, and the agent hands the connection to that session's compositor.
- **The host always closes first.** libkrun spins a host core for about 5 s on a connection the guest closed first. The guest never closes or shuts down a connection. When the guest wants the connection gone it sends `bye` and keeps reading until the host closes.
- Messages on one connection are handled strictly in order, in each direction.

## Message header

Every message is a 12 byte header followed by `length` bytes of payload. All integers in the protocol are little-endian.

| Offset | Size | Field | Meaning |
|---|---|---|---|
| 0 | u32 | `length` | payload length in bytes, not counting the header |
| 4 | u16 | `type` | message type, table below |
| 6 | u16 | `flags` | reserved: senders write 0, receivers ignore it |
| 8 | u32 | `surface` | the surface the message is about, 0 for session messages |

- `length` is at most 128 MiB (134217728). A larger length is a protocol error.
- A payload is either JSON (UTF-8, one object, no trailing newline) or binary, fixed by the type. A JSON message with no fields has the payload `{}`; `frame_done` and `pointer_leave` have an empty payload (`length` 0).
- **Unknown message types are skipped** by both sides: read `length` bytes and go on. **Unknown JSON fields are ignored.** Missing optional fields take the default given below.
- A protocol error (bad length, JSON that does not parse, a binary payload shorter than its own fields say) ends the session: the host closes the connection; the guest sends `bye` and waits for the host to close.

## Coordinates, sizes and pixels

- **Points.** All positions and sizes in JSON are in points, which are Wayland logical coordinates. At scale 2, one point is 2 by 2 buffer pixels. Numbers may be fractional where noted (pointer positions); sizes are whole numbers.
- **Origin.** Top-left, with y growing downwards, everywhere. The host converts to AppKit's bottom-left origin itself.
- **Surface-local.** A position "relative to a surface" is relative to the top-left of that surface's buffer, as in Wayland. For a toplevel that draws its own decorations the buffer includes its shadow, and `geometry` says where the window itself sits in it.
- **Scale.** JSON scale values are numbers (`2`, `1`, later possibly `1.5`). In binary payloads scale is a u32 in 120ths, as in `wp_fractional_scale_v1`: 240 is scale 2, 120 is scale 1.
- **Pixels.** 4 bytes per pixel, in memory order B, G, R, A. That is `WL_SHM_FORMAT_ARGB8888` on a little-endian machine and `kCVPixelFormatType_32BGRA` on the Mac. Colours are sRGB, **alpha is premultiplied**. A frame marked opaque has an undefined alpha byte, which the host treats as 255 (the guest uses this for `XRGB8888` buffers).
- **Surface ids** are u32, chosen by the guest, never 0, and never reused within a session.

## Message types

| Type | Name | Direction | Payload |
|---|---|---|---|
| 1 | `hello` | both | JSON |
| 2 | `clipboard_offer` | both | JSON |
| 3 | `clipboard_request` | both | JSON |
| 4 | `clipboard_data` | both | binary |
| 16 | `toplevel` | guest to host | JSON |
| 17 | `popup` | guest to host | JSON |
| 18 | `update` | guest to host | JSON |
| 19 | `remove` | guest to host | JSON |
| 20 | `frame` | guest to host | binary |
| 21 | `cursor` | guest to host | JSON |
| 22 | `cursor_image` | guest to host | binary |
| 23 | `move_request` | guest to host | JSON |
| 24 | `resize_request` | guest to host | JSON |
| 25 | `state_request` | guest to host | JSON |
| 26 | `bye` | guest to host | JSON |
| 27 | `text_input` | guest to host | JSON |
| 28 | `drag_status` | guest to host | JSON |
| 48 | `configure` | host to guest | JSON |
| 49 | `close` | host to guest | JSON |
| 50 | `focus` | host to guest | JSON |
| 51 | `pointer_motion` | host to guest | JSON |
| 52 | `pointer_button` | host to guest | JSON |
| 53 | `pointer_axis` | host to guest | JSON |
| 54 | `pointer_leave` | host to guest | empty |
| 55 | `key` | host to guest | JSON |
| 56 | `modifiers` | host to guest | JSON |
| 57 | `frame_done` | host to guest | empty |
| 58 | `output` | host to guest | JSON |
| 59 | `popup_dismiss` | host to guest | JSON |
| 60 | `text_commit` | host to guest | JSON |
| 61 | `text_preedit` | host to guest | JSON |
| 62 | `drag_enter` | host to guest | JSON |
| 63 | `drag_motion` | host to guest | JSON |
| 64 | `drag_leave` | host to guest | empty |
| 65 | `drop` | host to guest | empty |
| 66 | `pinch` | host to guest | JSON |

Types 1 to 15 mean the same in both directions. 16 to 47 are reserved for guest to host, 48 to 79 for host to guest. A message received in the wrong direction is skipped like an unknown type.

## Hello and versions

1. The host connects and at once sends `hello` (surface 0):

   ```json
   {"version":1,"session":"s1","scale":2,"screen":{"width":1512,"height":982},
    "keyboard":{"layout":"us","variant":"","repeatDelay":500,"repeatRate":30}}
   ```

   | Field | Type | Meaning |
   |---|---|---|
   | `version` | int | the highest protocol version the host speaks |
   | `session` | string | the session to attach to |
   | `scale` | number | backing scale of the Mac's main screen, the default for new windows |
   | `screen` | object | `width`, `height`: the main screen's usable area in points (menu bar and Dock taken off) |
   | `keyboard.layout` | string | xkb layout name, `us` when the Mac's input source has no match |
   | `keyboard.variant` | string | xkb variant, `""` for none |
   | `keyboard.repeatDelay` | int | milliseconds before a held key repeats, from the Mac's settings |
   | `keyboard.repeatRate` | int | repeats per second |

2. The guest answers with its `hello` (surface 0) before anything else:

   ```json
   {"version":1,"session":"s1","name":"foot","appId":"foot"}
   ```

   | Field | Type | Meaning |
   |---|---|---|
   | `version` | int | the highest version the guest speaks |
   | `session` | string | echoes the session |
   | `name` | string | the app's name for the Mac menu bar and Dock: the `.desktop` name if known, otherwise the command's file name |
   | `appId` | string | Wayland app id of the session's first toplevel, or `""` |

3. Both sides then speak `min(host version, guest version)`. A side that cannot speak that version sends nothing more; the guest sends `bye` with the reason, and the host closes.
4. If the session does not exist, the guest answers `bye` with `"reason":"no such session"` instead of `hello`.
5. If another host is attached to the session, the guest sends `bye` with `"reason":"another host attached"` to the old connection and serves the new one.
6. After its `hello` the guest sends the whole session state: `toplevel` for every toplevel, `popup` for every open popup (parents first), a `frame` of every surface that damages the whole buffer, and the current `cursor`. The host keeps no state across connections, so this happens on every attach.
7. Neither side sends anything before the `hello` it must send first. The host waits 5 s for the guest's `hello`, then closes and tries again (see "Reconnect").

Versioning: within version 1, changes are only new message types and new optional JSON fields, which old receivers skip. Anything else needs version 2.

## Reconnect

- When the host's connection ends without a `bye` (the host process died, or the VM restarted), the guest keeps the session and its programs for **30 s**. A host that sends `hello` for the same session within 30 s gets the full state again, as in step 6.
- After 30 s with no host the guest ends the session: it asks each toplevel to close, and stops the programs.
- A host that loses its connection without a `bye` tries to connect again every 0.5 s for 30 s, then quits.
- A host started again with `--session <id>` within 30 s of a crash gets its windows back.

## Ending a session

- The guest sends `bye` when the session is over: the last program exited, `tug app stop`, the 30 s reconnect window passed, or another host attached. The host closes the connection and quits.
- Quit on the Mac (Cmd+Q, the app menu, logout) sends `close` for every toplevel. The host keeps the connection while the app answers (it may ask to save) and quits on `bye` or when its last toplevel is removed. A host that quits sends nothing more and closes the connection.

## Guest to host messages

### `toplevel` (16), surface = the new toplevel

A new window. The host creates the Mac window but shows it only when the surface's first `frame` arrives.

```json
{"parent":0,"title":"foot","appId":"foot","geometry":{"x":24,"y":24,"width":800,"height":600},
 "minWidth":200,"minHeight":100,"maxWidth":0,"maxHeight":0,"decoration":"client","states":[]}
```

| Field | Type | Default | Meaning |
|---|---|---|---|
| `parent` | int | 0 | surface id of the toplevel this one is a dialog of (`xdg_toplevel.set_parent`), 0 for none |
| `title` | string | `""` | window title |
| `appId` | string | `""` | Wayland app id |
| `geometry` | rect | whole buffer | where the window sits inside its buffer, surface-local points: `{"x","y","width","height"}` (`xdg_surface.set_window_geometry`) |
| `minWidth`, `minHeight` | int | 0 | smallest size of the window geometry in points, 0 for no limit |
| `maxWidth`, `maxHeight` | int | 0 | largest size, 0 for no limit |
| `decoration` | string | `"client"` | `"server"`: the app accepted server-side decorations, the host draws a Mac title bar. `"client"`: the app draws its own, the host shows a borderless window cropped to `geometry` |
| `states` | [string] | `[]` | states the app asked for before it was mapped: `"maximized"`, `"fullscreen"` |

### `update` (18), surface = a toplevel

Any subset of the `toplevel` fields; only the fields present change. A title change is `{"title":"~/src — foot"}`. Geometry changes come with the frame they belong to: the guest sends `update` with `geometry` immediately before that `frame`.

### `popup` (17), surface = the new popup

A menu, combo box list or tooltip, placed by the guest. The host shows it as a borderless child window of the parent's Mac window when its first `frame` arrives.

```json
{"parent":7,"x":40,"y":60,"width":180,"height":120,"grab":true}
```

| Field | Type | Meaning |
|---|---|---|
| `parent` | int | the parent surface: a toplevel or another popup |
| `x`, `y` | int | position of the popup's buffer, relative to the parent surface (surface-local points of the parent) |
| `width`, `height` | int | size of the popup's buffer in points; the host shows the whole buffer, it does not crop popups |
| `grab` | bool | the popup took an explicit grab (menus do, tooltips do not) |

- The guest places popups with the positioner rules and the latest `output` of the toplevel the chain belongs to, so popups land on screen.
- A popup moved by `xdg_popup.reposition` is sent again as `popup` with the same surface id; the host moves the existing window.

### `remove` (19), surface = a toplevel or popup

The surface is gone (unmapped or destroyed). Payload `{}`. The host closes the window. After `remove` the guest sends no more messages about that surface, and the host ignores any that cross on the wire.

### `frame` (20), surface = a toplevel or popup

Changed pixels of one surface. Binary payload:

| Offset | Size | Field | Meaning |
|---|---|---|---|
| 0 | u32 | `width` | buffer width in pixels |
| 4 | u32 | `height` | buffer height in pixels |
| 8 | u32 | `scale` | buffer scale in 120ths (240 = 2) |
| 12 | u16 | `encoding` | 0 raw, 1 LZ4 block |
| 14 | u16 | `options` | bit 0: opaque, every pixel's alpha byte is 255. Other bits 0 |
| 16 | u32 | `count` | number of damage rectangles, at least 1 |
| 20 | u32 | `pixelBytes` | byte length of the pixel data before compression: the sum of `w * h * 4` over the rectangles |
| 24 | 16 × `count` | rectangles | each `u32 x, u32 y, u32 w, u32 h` in buffer pixels, top-left origin, inside the buffer, `w` and `h` at least 1 |
| 24 + 16 × `count` | rest | pixel data | see below |

- Pixel data, before compression: the rectangles' pixels in list order; within a rectangle, rows from top to bottom, each row `w * 4` bytes, no padding between rows or rectangles.
- `encoding` 0: the rest of the payload is exactly `pixelBytes` bytes.
- `encoding` 1: the rest of the payload is one LZ4 block (the LZ4 block format: no frame header, no size prefix, no checksum) that decodes to exactly `pixelBytes` bytes. `lz4_flex::block::compress` writes this; the Mac decodes it with `COMPRESSION_LZ4_RAW`.
- The guest may pick either encoding per frame, for example raw when compression would not save at least an eighth.
- Rectangles may overlap; a later one wins where they do.
- A frame is one complete update: the host shows all of its rectangles at once, never part of a frame.
- **The first frame of a surface, and any frame whose `width`, `height` or `scale` differs from the previous one, has exactly one rectangle covering the whole buffer.** The host drops a frame that breaks this rule and keeps showing the previous one.
- After resizing the Mac window the host keeps showing the old frame pinned to the window's top-left corner until a frame of the new size arrives.

### `cursor` (21), surface = the surface the pointer is over

`{"shape":"text"}`. The host shows this cursor while the pointer is over any window of the session. Shapes are the CSS names of `wp_cursor_shape_v1`: `default`, `context-menu`, `help`, `pointer`, `progress`, `wait`, `cell`, `crosshair`, `text`, `vertical-text`, `alias`, `copy`, `move`, `no-drop`, `not-allowed`, `grab`, `grabbing`, `e-resize`, `n-resize`, `ne-resize`, `nw-resize`, `s-resize`, `se-resize`, `sw-resize`, `w-resize`, `ew-resize`, `ns-resize`, `nesw-resize`, `nwse-resize`, `col-resize`, `row-resize`, `all-scroll`, `zoom-in`, `zoom-out`; and `none`, which hides the pointer. An unknown name shows `default`. The guest maps X11 and Xcursor theme names to these names.

### `cursor_image` (22), surface = the surface the pointer is over

A cursor the app drew itself. Binary payload, never compressed:

| Offset | Size | Field |
|---|---|---|
| 0 | u32 | `width` in pixels |
| 4 | u32 | `height` in pixels |
| 8 | i32 | `hotX` in pixels from the left |
| 12 | i32 | `hotY` in pixels from the top |
| 16 | u32 | `scale` in 120ths |
| 20 | `width * height * 4` | pixels, rows top to bottom, B G R A premultiplied |

### `move_request` (23), surface = a toplevel

`{}`. The app asked to move its window, from a press on its own header bar (`xdg_toplevel.move`). The host starts a Mac window drag from the pointer press that is still held. A request with no button held is ignored.

### `resize_request` (24), surface = a toplevel

`{"edges":"bottom-right"}`. The app asked to resize from an edge it draws (`xdg_toplevel.resize`). `edges` is one of `top`, `bottom`, `left`, `right`, `top-left`, `top-right`, `bottom-left`, `bottom-right`. The host resizes the Mac window with the pointer until the button is released, sending `configure` as for any resize.

### `state_request` (25), surface = a toplevel

`{"state":"maximized"}`. One of `maximized`, `unmaximized`, `fullscreen`, `unfullscreen`, `minimized`. The host applies it the Mac way (zoom, full screen space, miniaturise) and answers with `configure` carrying the resulting states. `unmaximized` and `unfullscreen` on a window that is not in that state are ignored.

### `bye` (26), surface 0

`{"reason":"exited"}`. The session is over, or this connection is no longer wanted. Reasons the guest uses: `exited`, `stopped`, `no such session`, `another host attached`, `version`, `protocol error`. The host closes the connection after reading it.

### `text_input` (27), surface = the window with keyboard focus, 0 for none

`{"cursor":{"x":120,"y":64,"width":2,"height":20},"enabled":true}`. Whether the focused client has a `zwp_text_input_v3` enabled, and its cursor rectangle in surface-local points of that window (zero until the client sets one). The guest sends it after `hello` and whenever the focused window, `enabled` or the rectangle changes. While `enabled` is true the host passes key presses through the Mac's input method: the text it gives goes as `text_commit` and `text_preedit`, and only the keys it does not turn into text (arrows, Return, Delete, shortcuts with Command or Control) go as `key`. The candidate window is placed at the cursor rectangle. Without an enabled text input the host sends keys only, as before.

### `drag_status` (28), surface 0

`{"accepted":true}`. During a drag from the Mac (`drag_enter`), whether the window under the pointer accepts what is dragged: it accepted one of the offered types and chose an action. Sent when it changes. The host shows the Mac's copy cursor while it is true or not yet known, and refuses the drop when it is false.

## Host to guest messages

### `configure` (48), surface = a toplevel

`{"width":1200,"height":800,"states":["activated"]}`

| Field | Type | Meaning |
|---|---|---|
| `width`, `height` | int | the size the window geometry should have, in points. 0 means the app picks |
| `states` | [string] | any of `maximized`, `fullscreen`, `resizing` (a live resize is under way), `activated` (the Mac window is key) |

- The host sends it when the Mac window's size or state changes, never for the initial size (the guest's own first configure leaves the size to the app).
- During a live resize the host sends at most one `configure` per display refresh, and none while it waits for a frame answering the previous one, so a slow app never gets a queue of sizes. The final size is always sent.

### `close` (49), surface = a toplevel

`{}`. The user clicked the close button or chose Close Window (`xdg_toplevel.close`). The app decides; the window goes when the guest sends `remove`.

### `focus` (50), surface = a toplevel

`{"focused":true}`. Keyboard focus entered (`true`) or left (`false`) this toplevel. Before `focus` false the host sends the release of every key it reported pressed, so no key is left held in the guest. With focus `true` it follows with `modifiers`.

### `pointer_motion` (51), surface = the surface under the pointer

`{"x":120.5,"y":44.25}`, surface-local points, fractions allowed. Moving onto a different surface is pointer enter for that surface; the guest leaves the previous one.

### `pointer_leave` (54), surface = the surface the pointer left

Empty payload. The pointer left all of the session's surfaces.

### `pointer_button` (52), surface = the surface under the pointer

`{"button":272,"pressed":true}`. `button` is a Linux evdev code: 272 `BTN_LEFT`, 273 `BTN_RIGHT`, 274 `BTN_MIDDLE`, 275 `BTN_SIDE` (back), 276 `BTN_EXTRA` (forward). A Control-click on the Mac is sent as is (Control held, then `BTN_LEFT`), never as a right click. While a button is held the host keeps sending events to the surface it was pressed on, as Wayland's implicit grab does.

### `pointer_axis` (53), surface = the surface under the pointer

`{"dx":0,"dy":-12.5,"stepsX":0,"stepsY":0,"source":"finger","momentum":false,"stop":false}`

| Field | Type | Meaning |
|---|---|---|
| `dx`, `dy` | number | scroll distance in points. Positive `dy` scrolls down (content moves up), as `wl_pointer.axis`. The Mac's natural scrolling setting is already applied |
| `stepsX`, `stepsY` | int | wheel clicks in 120ths (one click is 120), 0 for trackpads (`axis_value120`) |
| `source` | string | `"wheel"` for a mouse wheel, `"finger"` for a trackpad or Magic Mouse |
| `momentum` | bool | the scroll comes from momentum after the fingers lifted; the guest passes it on as `continuous` |
| `stop` | bool | the fingers lifted with no momentum to follow, or the momentum ended. Sent with `dx` and `dy` 0; the guest sends `axis_stop` |

### `key` (55), surface = the focused toplevel

`{"key":46,"pressed":true}`. `key` is a Linux evdev code (`KEY_*` in `linux/input-event-codes.h`) for the physical key, as the US ANSI position names it. The host never sends text: the guest turns codes into characters with the xkb layout from `hello`, so dead keys and Option combinations follow the guest layout. The host sends no repeats; the guest repeats with the rate from `hello`.

How the host maps Mac keys:
- `"appKeys": "mac"` (the default in `~/.tug/config.json`): both Command keys are sent as Control (`KEY_LEFTCTRL` 29 and `KEY_RIGHTCTRL` 97), so Cmd+C reaches the app as Ctrl+C. Control is sent as Control. Cmd+Q, Cmd+H, Cmd+M and Cmd+Tab stay with the Mac.
- `"appKeys": "linux"`: Command is sent as Super (`KEY_LEFTMETA` 125, `KEY_RIGHTMETA` 126).
- Option is Alt (`KEY_LEFTALT` 56, `KEY_RIGHTALT` 100). Fn is never sent.
- On ISO keyboards the key left of 1 is `KEY_GRAVE` (41) and the key right of left Shift is `KEY_102ND` (86), whatever the Mac reports for them.

### `modifiers` (56), surface = the focused toplevel

`{"shift":false,"control":true,"alt":false,"super":false,"capsLock":false}`. The modifiers held as the guest should see them (after the `appKeys` mapping), and Caps Lock. Sent with keyboard focus and when Caps Lock changes. The guest sets its xkb state from it; it is not a key press.

### `frame_done` (57), surface = a toplevel or popup

Empty payload. The surface's last frame is on screen and the display wants the next one: the guest fires the surface's `wl_surface.frame` callbacks. The host sends one per display refresh, only for surfaces that are visible and committed a frame since the last `frame_done`. Hidden, minimised and fully covered windows get none, so their apps stop drawing.

### `output` (58), surface = a toplevel

`{"scale":2,"usable":{"x":-310,"y":-120,"width":1512,"height":945}}`. Sent with the first frame shown and when the window moves, changes screen or the screen changes.

| Field | Type | Meaning |
|---|---|---|
| `scale` | number | the backing scale of the screen the window is on; the guest uses it as the preferred buffer scale |
| `usable` | rect | the screen's usable area (menu bar and Dock taken off) in the toplevel's surface-local points. The guest constrains popups of this toplevel to it |

### `popup_dismiss` (59), surface = the outermost popup of a grab

`{}`. The user clicked outside the session's popups or the app went to the background. The host hides the popup and every popup above it at once. The guest sends `xdg_popup.popup_done` for each, topmost first, and `remove` for each.

### `text_commit` (60), surface = the window of the latest `text_input`

`{"replace":"e","text":"é"}`. Text the Mac's input method finished: a typed character, a dead key's result, the choice from the press-and-hold menu, or composed Japanese or Chinese. `replace` (default `""`) is the text just before the cursor that `text` takes the place of, as the press-and-hold menu replaces the letter typed before it. The guest ends any preedit. A client that reports its surrounding text gets `delete_surrounding_text` for `replace` (its length in UTF-8 bytes) in the same `done`; any other gets one BackSpace key for each of its characters first. Then `commit_string` and `done`.

### `text_preedit` (61), surface = the window of the latest `text_input`

`{"cursorBegin":6,"cursorEnd":6,"text":"かな"}`. Text being composed, shown in the app at the cursor and underlined by it, replacing the previous preedit. `cursorBegin` and `cursorEnd` are UTF-8 byte offsets into `text`, as in `zwp_text_input_v3.preedit_string`. An empty `text` ends composing with nothing committed.

### `drag_enter` (62), surface = the surface under the pointer

`{"data":{"text/uri-list":"file:///Users/me/notes.txt\r\n"},"x":200.5,"y":150}`. Something is dragged from a Mac app onto a window. `x`, `y` are surface-local points; `data` maps each offered MIME type to its data, sent whole because it is small: files as `text/uri-list` (one `file://` URL a line, each ending in CR LF), text as the five text types of the clipboard. The host only sends files under `/Users`, the folder the VM shares; a drag with any file elsewhere is refused on the Mac and the guest never hears of it. The guest starts a drag of its own on the seat with these types and the copy action, so the app sees an ordinary Wayland drag.

### `drag_motion` (63), surface = the surface under the pointer

`{"x":210,"y":160.5}`. The drag moved, like `pointer_motion`.

### `drag_leave` (64), surface = the surface the drag left

Empty payload. The drag left the session's windows or was cancelled; the guest ends its drag with nothing dropped.

### `drop` (65), surface = the surface under the pointer

Empty payload. The user let go. The guest drops; the app then reads the data it chose from `drag_enter`.

### `pinch` (66), surface = the surface under the pointer

`{"magnification":0.04,"end":false}`. A trackpad pinch, as AppKit reports it: each message scales the gap between two
fingers by `1 + magnification`; `end` true closes it. Only an Android session uses it: it puts two touches down around
the pointer and moves them apart or together. Other sessions skip it.

## Clipboard

Text only in the first version of version 1; the types now carried are listed below. MIME type names follow Wayland. Each side offers what it has; the other side asks for one type; requests are answered in the order they were asked, so they carry no serial.

### `clipboard_offer` (2), surface 0, both directions

`{"types":["text/plain;charset=utf-8","text/plain","UTF8_STRING","TEXT","STRING"]}`. The sender's clipboard now holds data of these types. An empty list means the clipboard was cleared. A new offer replaces the previous one.

### `clipboard_request` (3), surface 0, both directions

`{"type":"text/plain;charset=utf-8"}`. Asks for the current clipboard in one of the offered types.

### `clipboard_data` (4), surface 0, both directions

The answer to one `clipboard_request`. Binary payload: the MIME type in UTF-8, one 0 byte, then the data. Text is UTF-8 with no terminating 0. When the clipboard changed and the type is no longer there, the data is empty.

Types, from version 1 on 2026-12-08 (see "Changes"): text (the five text types above), `text/html`, `image/png` and `text/uri-list`. Neither side sends data before the other asks for it:
- **Linux app copies.** The host puts a promise of each type it can carry on the Mac pasteboard (plain text, HTML, PNG). When a Mac app pastes, the host sends `clipboard_request` for that type and fills the promise with the answer; the main thread keeps running meanwhile. Only `text/uri-list` is asked for at once, as the Mac needs one pasteboard item per file: `file://` URLs become file URLs on the pasteboard, any other list falls back to the promises.
- **Mac copies.** The host offers the types it has: text, `text/html`, `image/png` for a PNG or TIFF image (TIFF is turned into PNG when asked for), and `text/uri-list` for files under `/Users`. It reads the pasteboard off the main thread when the guest asks.

Flows in the first version, text only:
- **Linux app copies.** The guest sends `clipboard_offer`. The host asks at once with `clipboard_request` for `text/plain;charset=utf-8` (or the first `text/plain` type offered), and puts the answer on the Mac pasteboard as plain text.
- **Mac copies.** When a window of the session becomes key, or before it passes on a key press, the host checks the pasteboard's change count. If the pasteboard changed and holds text, it sends `clipboard_offer` with `text/plain;charset=utf-8`, `text/plain`, `UTF8_STRING`, `TEXT` and `STRING`. The guest sets the Wayland and X11 selections to that offer. When an app pastes, the guest sends `clipboard_request` and writes the `clipboard_data` to the app's file descriptor.
- The host never offers back text it just took from the guest.

## Agent requests

`tugd` asks the guest agent about GUI sessions on the agent's vsock port 1024, as for machines: one line out, one line back, `error: <reason>` on failure, and `tugd` closes the connection first. JSON in requests and replies is one line.

A session, as the agent reports it:

```json
{"id":"s1","name":"foot","appId":"foot","machine":"dev","command":["foot"],"host":"waiting",
 "startedAt":"2026-12-07T10:00:00Z","windows":[{"id":3,"title":"foot","width":800,"height":600,"scale":2}]}
```

| Field | Type | Meaning |
|---|---|---|
| `id` | string | session id, `[a-z0-9-]`, unique while the VM runs |
| `name` | string | as in the guest `hello` |
| `appId` | string | as in the guest `hello` |
| `machine` | string | present when the programs run in a machine |
| `container` | string | present when they run in a Docker container (also for `--image`, which names the container it made) |
| `command` | [string] | the command that started the session |
| `host` | string | `waiting`: no host has attached yet. `attached`: a host is connected. `detached`: the host went away, within the 30 s reconnect window |
| `startedAt` | string | ISO 8601 UTC |
| `windows` | array | the session's toplevels: `id` (surface id), `title`, `width` and `height` of the window geometry in points, `scale` |

Requests:

- `gui run <json>`: start a session and run a command in it with the GUI environment. The JSON:

  ```json
  {"machine":"dev","command":["foot"],"directory":"/Users/me/src","clock":"-30d","user":"me"}
  ```

  Exactly one of `machine` (a machine's name, started if stopped), `container` (a running container's name or id) or `image` (an image to run as a new container, removed when the session ends) is present. `command` is required. `directory` (default: the user's home in the machine or container) and `clock` (default none; a `tug.clock` value, for `image` only) are optional. `user` is the machine user to run as (machines only). `x11Scale` is `mac` (the default) or `native`, machines only: `mac` draws the session's X11 programs at 1x for the Mac to scale up, `native` lets them draw at 2x themselves. Reply: the session object, with `host` `waiting`.
- `gui list`: reply, a JSON array of sessions.
- `gui stop <id>`: closes the session's windows, stops its programs and ends the session (`bye` with reason `stopped`). Reply `ok`.
- `gui watch`: no single reply; the connection stays open and the agent writes `gui <json array of sessions>` once at once and again after every change of a session's existence, `host` or window list. `tugd` uses it to open a host for each session whose `host` is `waiting`, and to count sessions for idle stop.

A container labelled `tug.gui=true`, or a program in a machine that connects to the default session socket, creates a session in state `waiting` that `gui watch` reports, and `tugd` opens a host for it. A session started by a connection is reported once it has a window, so a program that draws nothing opens no Mac app. Such a container also gets a 1 GiB `/dev/shm` in place of Docker's 64 MiB, which Firefox and Electron apps outgrow; a size given with `--shm-size` is kept, except exactly 64 MiB, which looks the same as Docker's default.

## Fixtures

`Tests/tugappTests/Fixtures/` holds one file per message (`<name>.bin`, the name with `-` for `_`), each a whole message with its header, written by the Mac encoder (`swift run fake-guest fixtures Tests/tugappTests/Fixtures`). Surfaces: 7 for the toplevel, 9 for the popup (`popup`, `remove`, `popup-dismiss`), 0 for session messages. `clipboard-request` is written in the host direction, the other clipboard files in the guest direction; the bytes are the same either way. JSON payloads are written with sorted keys and no spaces; readers must not depend on key order. The binary ones hold:

- `frame-raw.bin`: surface 7, a 4 by 2 pixel buffer at scale 240, raw, not opaque, one rectangle `(0,0,4,2)`. Pixel `(x,y)` is B=`x*16`, G=`y*16`, R=0x80, A=0xFF.
- `frame-lz4.bin`: surface 7, a 64 by 64 buffer at scale 240, LZ4, opaque, two rectangles `(0,0,64,32)` and `(8,40,16,8)`. Every pixel of the first is B=0x20 G=0x40 R=0x60 A=0xFF, every pixel of the second B=0xFF G=0x00 R=0x00 A=0xFF.
- `cursor-image.bin`: surface 7, 2 by 2 pixels, hot spot `(1,1)`, scale 120, pixels all B=0 G=0 R=0 A=0xFF.
- `clipboard-data.bin`: type `text/plain;charset=utf-8`, text `Grüße, 東京 ✓`.
- `frame-done.bin` and `pointer-leave.bin` have an empty payload; `remove`, `move-request`, `close` and `popup-dismiss` have `{}`.
- Every other file holds the JSON example shown for its message above, `hello` as `host-hello.bin` and `guest-hello.bin`.
- `text-input.bin`, `text-commit.bin`, `text-preedit.bin`, `drag-enter.bin`, `drag-motion.bin`, `drag-leave.bin` and `drop.bin` are on surface 7, `drag-status.bin` on 0. `drag-enter.bin` also offers `text/plain;charset=utf-8` with the data `/Users/me/notes.txt`.

## Changes

- 2026-12-08, added to `configure`: the host counts a frame as the answer to a `configure` only when the toplevel's window geometry (from the latest `update`, or the buffer size in points without one) has exactly the size asked for. Frames of other sizes that arrive before the answer are shown pinned top-left and do not resize the Mac window. An app that keeps a size of its own (a minimum size, fixed steps) is followed 0.5 s after the `configure`. Reason: frames drawn for an older size arrived after the Mac window had moved on (leaving full screen), and resizing the window to them undid the user's size.
- 2026-12-08, added to `hello`: xkb has no `mac` variant for some layouts the host may name. When the layout and variant do not compile, the guest uses the layout without the variant, then `us`. Reason: the host maps Mac input sources to xkb names from a table and cannot check them against the guest's xkeyboard-config.
- 2026-12-08, added to `move_request`: the Mac starts a window drag only from a press it still holds, so the guest sends `move_request` as soon as the app asks, before any other message about that press.
- 2026-12-08, added to `frame`: the guest sets the alpha byte of every pixel to 255 in an opaque frame. Reason: an X11 window's buffer has an undefined alpha byte, and Core Animation blends with it even in an opaque layer, so xterm's text drew hollow.
- 2026-12-08, added to `key`: a key that arrives while no surface of the session has keyboard focus gives the toplevel it names focus first. Reason: the host sends keys only to its key window, and a `focus` false from a window that lost key status could otherwise swallow the keys that follow it.
- 2026-12-08, added to "Agent requests": a session started by a program connecting to a machine's default socket is reported once it has a window, with the `.desktop` name of its app id. Reason: tools that only query the display would otherwise open an empty Mac app.
- 2026-12-08, added to "Fixtures": two LZ4 encoders need not write the same block for the same pixels, so a test compares what `frame-lz4.bin` decodes to and every byte around the block, not the block itself.
- 2026-12-08, shared frames, added to `hello` and `frame`: pixels can travel through memory both sides map instead of through the connection. tugd shares a folder with the VM as the virtio-fs device `frames` with a DAX window, which the guest mounts at `/run/tug/frames` with `dax=always`; on the Mac it is `tug-frames` in the user's temporary folder (`tug-frames-<TUG_HOME's name>` for a `TUG_HOME` tugd), outside `/Users` so no container or machine can mount it. The host's `hello` adds `"sharedFrames":true` when that folder exists. The guest answers with `"sharedFrames":true` in its `hello` when the host offered and the folder is mounted; otherwise both leave the field out and frames carry their pixels as before. With shared frames on, each window's whole picture lives in a canvas file `<session>-<surface>-<width>x<height>` in that folder: `width * height * 4` bytes, rows top to bottom, no padding, pixels as in a frame. The guest makes a new file for every size and never shrinks one, and removes it when the window goes. A `frame` with `encoding` 2, shared, carries the header fields and rectangles but no pixel data (`pixelBytes` is still the sum over the rectangles); the host copies those rectangles from the canvas file. After a shared frame the guest leaves that surface's canvas alone until the host's next `frame_done` for the surface or a new `hello`, so the host never copies a half-painted frame; the host copies a frame's rectangles before it counts the frame as shown. A guest that cannot write a canvas file sends that frame with its pixels, encoding 0 or 1, which hosts always accept. Fixtures: `host-hello-shared.bin`, `guest-hello-shared.bin`, and `frame-shared.bin`, the rectangles and buffer of `frame-lz4.bin` with encoding 2. Reason: full-window video crossed the connection at 15 MB a frame and cost both sides most of a core.
- 2026-12-08, added to "Agent requests": `gui apps` keeps the connection open like `gui watch` and writes `apps <json array>` once every machine has been read and again after each change. An app is `{"machine","id","name","command","icon","wmClass"}`: `id` is the desktop file id without `.desktop`, `command` the `Exec` line split with its field codes dropped, `icon` the icon file's path inside the machine (absent when none is found), `wmClass` its `StartupWMClass` (absent when not set). `gui icon <machine> <id>` replies `<png|svg> <base64 of the file>`. `gui run` takes `desktop` (an app id) in place of `command`, for machines only; the session's `name` is then the app's. Reason: Mac launchers for machine apps (plan, phase 4).
- 2026-12-08, added to "Agent requests": `gui run` takes `x11Scale`, `mac` or `native`. With `mac`, the default, Xwayland's screen is the Mac's in points, `Xft.dpi` is 96, X11 buffers have scale 1, and the session sets neither `GDK_SCALE` nor an `XCURSOR_SIZE` above 24; `native` is the 2x of before. tugd's `launch` request carries it from a launcher's `TugX11Scale`. Reason: X11 toolkits scale differently from `Xft.dpi` (GTK 2 and Tk only scale text, GTK 3 doubled twice), so they came out at different sizes.
- 2026-12-08, sound: the agent listens on vsock port 1026, which libkrun maps to `~/.tug/run/sound.sock`. `tugd` connects once the VM is up and keeps the connection. The guest writes raw PCM, 48 kHz, 16 bit little-endian, 2 channels interleaved, with no header, while its sound server plays something and nothing while it is idle. Nothing flows from the host. The guest never closes the connection; a newer host connection replaces an older one. Reason: Linux apps' sound on the Mac (plan, 2.3.1).
- 2026-12-08, new messages `text_input` (27), `text_commit` (60) and `text_preedit` (61), and an exception to `key`: while the focused client has a text input enabled, the host sends the text the Mac's input method gives instead of the keys that typed it. Reason: Japanese and Chinese input, dead keys and the press-and-hold accent menu are made by the Mac's input methods, which xkb cannot do. Text goes as commits only, never as keys, because GTK applies commits at once but queues keys, which put a replaced letter's BackSpace after its replacement.
- 2026-12-08, new messages `drag_enter` (62), `drag_motion` (63), `drag_leave` (64), `drop` (65) and `drag_status` (28): files dragged from Finder, under `/Users` only, and text dragged from Mac apps. Reason: the VM sees `/Users` at the same path, so a dropped file opens where it is.
- 2026-12-08, the clipboard carries `text/html`, `image/png` and `text/uri-list` besides text, and the host no longer asks for the guest's clipboard when it is offered, only when a Mac app pastes (except `text/uri-list`). Reason: an image can be tens of megabytes, which should cross only when someone pastes it.
- 2026-12-18, Android apps as Mac apps: the host's `hello` takes `claim`, an app id. Several hosts may attach to one session: at most one without a claim and one per claimed app id, and a new host replaces only the one with the same claim (`bye` with `another host attached`). A toplevel goes to the host that claimed its app id, else to the host without a claim, else to none; its popups go with it. When a host comes or goes, or a toplevel's app id changes, the windows that change host get `remove` on the old one and `toplevel` with a full frame on the new one. The session ends 30 s after its last host left. Session messages follow the window they are about (`cursor`, `text_input`, `move_request`, `resize_request`, `state_request`); `clipboard_offer` and `drag_status` go to every host, a paste asks the first host, and `clipboard_data` answers the host that asked. In "Agent requests", a session has `android` (the instance whose apps draw in it) and `claims` (the app ids its hosts claimed), and each window has `appId`. An Android app is in `gui apps` with `android: true`, `machine` the instance, `id` the activity's `package/class`, `wmClass` its Waydroid app id `waydroid.<package>` and `icon` a hash of its PNG; `gui icon` answers `png`. `android open <instance> <package/class>` boots the instance if needed, replies with its session and runs `am start` once a host claims the app id, or after 5 s. tugd opens a host with a claim for each Waydroid app id that has a window and no host. Reason: each Android app gets its own Dock icon and menu bar name while the instance keeps one Wayland connection (research/android.md, phase 2).
- 2026-12-18, new message `pinch` (66), and in an Android session (the agent starts its compositor with `TUG_ANDROID=1`) the seat has a touch device: a `pointer_axis` that is not from a wheel moves one touch, put down at the pointer at the first event and lifted at `stop`, at the first momentum event, or after 250 ms without one, and `pinch` moves two. On an Android window the pointer stays out of Waydroid while another app holds the keyboard, and a `key` to an Android window gives it the keyboard first. Linux sessions are as before. Reason: Android scrolls, flings and zooms from touches, and its wheel steps are 64 dp jumps (research/android.md, phase 4).
- 2026-12-18, for an Android session the agent reads `keyboard` from each host's `hello` and sets Android's layout for its keyboard to the matching one of Android's own (`guest/agent/android/keyboard.go`). Reason: Android maps evdev keys with its own key character map and ignores the xkb keymap.
