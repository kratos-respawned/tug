// limit used to avoid overwhelming wayland connection
pub const SENT_DAMAGE_LIMIT: usize = 256;

/// X11 pixels per point. X11 programs draw at the Mac's 2x, and a 1x Mac screen scales the result down cleanly.
pub const X11_SCALE: i32 = 2;
