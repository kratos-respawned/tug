use std::sync::LazyLock;

// limit used to avoid overwhelming wayland connection
pub const SENT_DAMAGE_LIMIT: usize = 256;

static X11_SCALE: LazyLock<i32> = LazyLock::new(|| match std::env::var("TUG_X11_SCALE").as_deref() {
    Ok("2") => 2,
    _ => 1,
});

/// X11 pixels per point: 1 by default, so X11 programs draw at 1x and the Mac scales them up, or 2 when the
/// session asks X11 programs to draw at the Mac's 2x themselves.
pub fn x11_scale() -> i32 {
    *X11_SCALE
}
