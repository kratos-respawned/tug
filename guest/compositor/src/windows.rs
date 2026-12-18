//! The session's toplevels and popups as the host sees them: ids, what the host was last told, and where popups go.

use smithay::reexports::wayland_server::protocol::wl_surface::WlSurface;
use smithay::utils::Logical;
use smithay::utils::Point;
use smithay::utils::Rectangle;
use smithay::wayland::shell::xdg::PopupSurface;
use smithay::wayland::shell::xdg::PositionerState;
use smithay::wayland::shell::xdg::ToplevelSurface;

use crate::damage::Damage;
use crate::transport::Canvas;
use crate::wire;

pub enum Role {
    Toplevel(ToplevelSurface),
    /// `placed` is the popup's window geometry relative to its parent's, as the positioner put it.
    Popup {
        surface: PopupSurface,
        parent: u32,
        grab: bool,
        placed: Rectangle<i32, Logical>,
    },
}

pub struct Window {
    pub id: u32,
    pub role: Role,
    /// The host has been told about this window (`toplevel` or `popup`), and this is what it knows.
    pub shown: Option<Shown>,
    pub damage: Damage,
    /// A surface of the window committed since its last frame was built.
    pub committed: bool,
    /// The host's latest `output` for this toplevel.
    pub output: Option<wire::Output>,
    /// A popup's buffer relative to its parent's buffer, in points.
    pub position: Point<i32, Logical>,
    /// Frames to send without trying LZ4, after one that did not compress (video, noise).
    pub raw_frames: u32,
    /// The window's pixels in the frames share, when the host maps it.
    pub canvas: Option<Canvas>,
    /// The host has not yet answered the last shared frame with `frame_done`, so it may still be copying from
    /// the canvas, which must not change until then.
    pub waiting_for_host: bool,
    /// The serial of the host that shows the window, 0 for none.
    pub owner: u64,
}

pub struct Shown {
    pub toplevel: wire::Toplevel,
    pub popup: Option<wire::Popup>,
    pub buffer: Option<wire::Buffer>,
}

impl Window {
    pub fn new(id: u32, role: Role) -> Self {
        Self {
            id,
            role,
            shown: None,
            damage: Damage::default(),
            committed: false,
            output: None,
            position: Point::default(),
            raw_frames: 0,
            canvas: None,
            waiting_for_host: false,
            owner: 0,
        }
    }

    pub fn surface(&self) -> &WlSurface {
        match &self.role {
            Role::Toplevel(toplevel) => toplevel.wl_surface(),
            Role::Popup { surface, .. } => surface.wl_surface(),
        }
    }

    pub fn parent(&self) -> Option<u32> {
        match self.role {
            Role::Popup { parent, .. } => Some(parent),
            Role::Toplevel(_) => None,
        }
    }
}

/// A popup's window geometry relative to its parent's window geometry, moved by the positioner's rules to stay
/// inside the host's usable screen area. `usable` is in the toplevel's surface-local points, `parent_buffer` is
/// where the parent's buffer sits in the toplevel's, and `parent_geometry` is the parent's window geometry
/// offset inside its own buffer.
pub fn place_popup(
    positioner: PositionerState,
    usable: Option<wire::Rect>,
    parent_buffer: Point<i32, Logical>,
    parent_geometry: Point<i32, Logical>,
) -> Rectangle<i32, Logical> {
    match usable {
        Some(usable) => {
            let target = Rectangle::new(
                Point::from((usable.x, usable.y)) - parent_buffer - parent_geometry,
                (usable.width, usable.height).into(),
            );
            positioner.get_unconstrained_geometry(target)
        },
        None => positioner.get_geometry(),
    }
}

/// Where the popup's buffer goes relative to its parent's buffer, once the popup's own window geometry is known.
pub fn popup_buffer_position(
    placed: Rectangle<i32, Logical>,
    parent_geometry: Point<i32, Logical>,
    own_geometry: Point<i32, Logical>,
) -> Point<i32, Logical> {
    parent_geometry + placed.loc - own_geometry
}

#[cfg(test)]
mod tests {
    use smithay::reexports::wayland_protocols::xdg::shell::server::xdg_positioner::Anchor;
    use smithay::reexports::wayland_protocols::xdg::shell::server::xdg_positioner::ConstraintAdjustment;
    use smithay::reexports::wayland_protocols::xdg::shell::server::xdg_positioner::Gravity;

    use super::*;

    fn menu(anchor: Rectangle<i32, Logical>, size: (i32, i32), adjust: ConstraintAdjustment) -> PositionerState {
        PositionerState {
            rect_size: size.into(),
            anchor_rect: anchor,
            anchor_edges: Anchor::BottomLeft,
            gravity: Gravity::BottomRight,
            constraint_adjustment: adjust,
            ..Default::default()
        }
    }

    fn inside(rect: Rectangle<i32, Logical>, area: Rectangle<i32, Logical>) -> bool {
        rect.loc.x >= area.loc.x
            && rect.loc.y >= area.loc.y
            && rect.loc.x + rect.size.w <= area.loc.x + area.size.w
            && rect.loc.y + rect.size.h <= area.loc.y + area.size.h
    }

    #[test]
    fn a_menu_near_the_screen_corner_flips_and_slides_onto_the_usable_area() {
        // A GTK window: its buffer has a 24 point shadow around an 800 by 600 window. The Mac screen's usable
        // area ends 40 points right of and 30 points below the window, as the host's `output` says.
        let toplevel_geometry = Point::from((24, 24));
        let usable = wire::Rect::new(-300, -100, 300 + 24 + 800 + 40, 100 + 24 + 600 + 30);
        let usable_in_toplevel = Rectangle::new((usable.x, usable.y).into(), (usable.width, usable.height).into());

        // A combo box at the bottom-right corner opens a 200 by 300 list below it.
        let button = Rectangle::new((700, 560).into(), (90, 30).into());
        let adjust = ConstraintAdjustment::FlipY | ConstraintAdjustment::SlideX;
        let placed = place_popup(
            menu(button, (200, 300), adjust),
            Some(usable),
            Point::default(),
            toplevel_geometry,
        );
        assert_eq!(
            placed,
            Rectangle::new((640, 260).into(), (200, 300).into()),
            "flipped above, slid left"
        );

        // The list's own buffer has a 10 point shadow. The popup message gives the buffer's place in the parent's.
        let shadow = Point::from((10, 10));
        let buffer = popup_buffer_position(placed, toplevel_geometry, shadow);
        assert_eq!(buffer, Point::from((654, 274)));
        let list = Rectangle::new(buffer + shadow, placed.size);
        assert!(inside(list, usable_in_toplevel), "{list:?} on screen");

        // A submenu of that list, anchored to its last row, must also stay on screen, measured from the list.
        let row = Rectangle::new((0, 270).into(), (200, 30).into());
        let submenu = PositionerState {
            anchor_edges: Anchor::TopRight,
            gravity: Gravity::BottomRight,
            ..menu(
                row,
                (160, 120),
                ConstraintAdjustment::FlipX | ConstraintAdjustment::SlideY,
            )
        };
        let nested = place_popup(submenu, Some(usable), buffer, shadow);
        assert_eq!(
            nested,
            Rectangle::new((-160, 250).into(), (160, 120).into()),
            "flipped left, slid up"
        );
        let on_screen = Rectangle::new(nested.loc + buffer + shadow, nested.size);
        assert!(inside(on_screen, usable_in_toplevel), "{on_screen:?} on screen");
    }

    #[test]
    fn without_a_usable_area_a_popup_goes_where_the_positioner_says() {
        let button = Rectangle::new((10, 10).into(), (50, 20).into());
        let placed = place_popup(
            menu(button, (100, 2000), ConstraintAdjustment::all()),
            None,
            Point::default(),
            Point::default(),
        );
        assert_eq!(placed, Rectangle::new((10, 30).into(), (100, 2000).into()));
    }
}
